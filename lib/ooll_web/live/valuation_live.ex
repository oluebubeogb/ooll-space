defmodule OollWeb.ValuationLive do
  @moduledoc """
  Profile -> Developer Valuation. Free users see a concise estimate, key
  public signals and a preview of locked Premium sections. Premium users see
  the full report tabs, scenarios, history, sharing and export. All access
  checks and refresh limits run on the server.
  """
  use OollWeb, :live_view

  alias Ooll.Accounts
  alias Ooll.DeveloperValuation
  alias Ooll.DeveloperValuation.{Entitlements, SalaryExpectation}
  alias OollWeb.{ValuationFullReport, ValuationReport}
  require Logger

  @default_form %{
    "role" => "auto",
    "seniority" => "auto",
    "region" => "worldwide",
    "currency" => "USD",
    "engagement_type" => "employee",
    "basis" => "gross",
    "years_experience" => "",
    "role_history" => "",
    "certifications" => "",
    "portfolio_notes" => "",
    "preferred_work_type" => ""
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Developer valuation", tab: "overview", share_url: nil, calculating: false, job_id: nil)
     |> load()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(tab: params["tab"] || "overview") |> load()}
  end

  defp load(socket) do
    user = Accounts.get_user!(socket.assigns.current_scope.user.id)
    profile = DeveloperValuation.claimed_profile(user)
    valuation = if profile, do: DeveloperValuation.latest(user, profile), else: nil
    plan = Entitlements.plan(user)

    report_row =
      if valuation do
        case DeveloperValuation.report_for(user, valuation) do
          {:ok, row} -> row
          _ -> nil
        end
      else
        nil
      end

    report = (report_row && report_row.structured_report) || %{}

    repos =
      if profile do
        profile.repositories
        |> Enum.sort_by(fn r -> -((r.pushed_at && DateTime.to_unix(r.pushed_at)) || 0) end)
      else
        []
      end

    excluded = if valuation, do: valuation.excluded_repository_ids || [], else: []

    tabs =
      if plan == :premium do
        [
          {"overview", "chart", "Overview"},
          {"evidence", "layers", "Technical evidence"},
          {"market", "chart", "Market comparison"},
          {"portfolio", "package", "Portfolio review"},
          {"growth", "rocket", "Growth plan"},
          {"history", "history", "History"},
          {"controls", "settings", "Controls"}
        ]
      else
        [{"overview", "chart", "Overview"}, {"controls", "settings", "Controls"}]
      end

    tab =
      if socket.assigns.tab in Enum.map(tabs, &elem(&1, 0)),
        do: socket.assigns.tab,
        else: "overview"

    assign(socket,
      user: user,
      profile: profile,
      valuation: valuation,
      plan: plan,
      premium: plan == :premium,
      paywall: Entitlements.paywall_enabled?(),
      report: report,
      report_row: report_row,
      repos: repos,
      excluded: excluded,
      form: form_values(valuation),
      expectation: DeveloperValuation.get_salary_expectation(user),
      exp_form:
        exp_form_values(
          DeveloperValuation.get_salary_expectation(user),
          form_values(valuation)
        ),
      options: DeveloperValuation.options(),
      tabs: tabs,
      tab: tab,
      share_url: socket.assigns.share_url || nil,
      share_active: report_row != nil && Ooll.DeveloperValuation.Report.share_active?(report_row),
      accepted_at: report_row && report_row.accepted_at,
      scenarios: load_scenarios(user, valuation, plan)
    )
  end

  defp load_scenarios(_user, nil, _plan), do: []

  defp load_scenarios(user, valuation, plan) do
    if plan == :premium do
      case DeveloperValuation.scenarios(user, valuation) do
        {:ok, rows} -> rows
        _ -> []
      end
    else
      []
    end
  end

  defp form_values(nil), do: @default_form

  defp form_values(valuation) do
    us = (valuation.summary || %{})["user_supplied"] || %{}
    auto = (valuation.summary || %{})["auto_detection"] || %{"role_auto" => true, "seniority_auto" => true}

    Map.merge(@default_form, %{
      "role" => if(auto["role_auto"] == false, do: valuation.selected_role, else: "auto"),
      "seniority" => if(auto["seniority_auto"] == false, do: valuation.seniority, else: "auto"),
      "region" => valuation.region,
      "currency" => valuation.currency,
      "engagement_type" => valuation.engagement_type,
      "basis" => valuation.basis,
      "years_experience" =>
        (us["years_experience"] != nil && to_string(us["years_experience"])) || "",
      "role_history" => us["role_history"] || "",
      "certifications" => us["certifications"] || "",
      "portfolio_notes" => us["portfolio_notes"] || "",
      "preferred_work_type" => us["preferred_work_type"] || ""
    })
  end

  # ---------------------------------------------------------------- events

  @impl true
  def handle_event("change", %{"valuation" => params}, socket) do
    {:noreply, assign(socket, form: Map.merge(socket.assigns.form, params))}
  end

  def handle_event("calculate", %{"valuation" => params}, socket) do
    form = Map.merge(socket.assigns.form, params)
    user = socket.assigns.user
    force? = socket.assigns.valuation != nil

    result =
      try do
        DeveloperValuation.generate(user, form, force: force?)
      rescue
        error ->
          Logger.error(
            "Valuation calculate failed: " <> Exception.format(:error, error, __STACKTRACE__)
          )

          {:error, :calculate_failed}
      catch
        kind, reason ->
          Logger.error("Valuation calculate failed: #{inspect({kind, reason})}")
          {:error, :calculate_failed}
      end

    case result do
      {:ok, _valuation} ->
        {:noreply,
         socket
         |> assign(form: form, share_url: nil, tab: "overview", calculating: false, job_id: nil)
         |> load()
         |> put_flash(:info, if(force?, do: "Estimate recalculated.", else: "Estimate ready."))}

      {:error, reason} ->
        {:noreply, socket |> assign(form: form, calculating: false) |> put_flash(:error, error_message(reason))}
    end
  end

  def handle_event("save_expectation", %{"expectation" => exp}, socket) do
    case DeveloperValuation.save_salary_expectation(socket.assigns.user, exp) do
      {:ok, _expectation} ->
        {:noreply,
         socket
         |> load()
         |> put_flash(:info, "Salary expectation saved. Recalculate to apply it.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event("delete_expectation", _params, socket) do
    DeveloperValuation.delete_salary_expectation(socket.assigns.user)
    {:noreply, socket |> load() |> put_flash(:info, "Salary expectation removed.")}
  end

  def handle_event("refresh", _params, socket) do
    result =
      try do
        DeveloperValuation.refresh(socket.assigns.user)
      rescue
        error ->
          Logger.error(
            "Valuation refresh failed: " <> Exception.format(:error, error, __STACKTRACE__)
          )

          {:error, :calculate_failed}
      catch
        _, _ -> {:error, :calculate_failed}
      end

    case result do
      {:ok, _valuation} ->
        {:noreply,
         socket
         |> assign(share_url: nil)
         |> load()
         |> put_flash(:info, "Estimate refreshed.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event("visibility", %{"visibility" => visibility}, socket) do
    case DeveloperValuation.update_controls(socket.assigns.user, %{
           "visibility" => visibility
         }) do
      {:ok, v} ->
        msg =
          if v.visibility == "public_summary",
            do: "Public-safe summary is on.",
            else: "Valuation is private."

        {:noreply, socket |> load() |> put_flash(:info, msg)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event("toggle_hidden", %{"hidden" => hidden}, socket) do
    case DeveloperValuation.update_controls(socket.assigns.user, %{
           "hidden" => hidden == "true"
         }) do
      {:ok, v} ->
        msg =
          if v.hidden_at,
            do: "Valuation hidden from your public profile.",
            else: "Valuation is no longer hidden."

        {:noreply, socket |> load() |> put_flash(:info, msg)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event("toggle_refresh", _params, socket) do
    current = socket.assigns.valuation && socket.assigns.valuation.refresh_enabled

    case DeveloperValuation.update_controls(socket.assigns.user, %{
           "refresh_enabled" => !current
         }) do
      {:ok, v} ->
        msg = if v.refresh_enabled, do: "Refresh is on.", else: "Refresh is off."
        {:noreply, socket |> load() |> put_flash(:info, msg)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event("toggle_repo", %{"repo_id" => repo_id, "excluded" => excluded}, socket) do
    case DeveloperValuation.exclude_repository(
           socket.assigns.user,
           repo_id,
           excluded == "true"
         ) do
      {:ok, _v} ->
        msg =
          if excluded == "true",
            do: "Repository excluded. Estimate recalculated.",
            else: "Repository included. Estimate recalculated."

        {:noreply, socket |> load() |> put_flash(:info, msg)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event("delete_history", _params, socket) do
    DeveloperValuation.delete_history(socket.assigns.user)

    {:noreply,
     socket
     |> assign(share_url: nil, tab: "overview")
     |> load()
     |> put_flash(:info, "Valuation history deleted.")}
  end

  def handle_event("feedback", %{"feedback" => feedback}, socket) do
    case socket.assigns.valuation do
      nil ->
        {:noreply, put_flash(socket, :error, "Generate an estimate first.")}

      valuation ->
        case DeveloperValuation.submit_feedback(socket.assigns.user, valuation, feedback) do
          {:ok, _feedback} ->
            {:noreply, put_flash(socket, :info, "Thanks. Your correction or appeal was recorded.")}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, error_message(reason))}
        end
    end
  end

  def handle_event("create_share", _params, socket) do
    case socket.assigns.valuation do
      nil ->
        {:noreply, put_flash(socket, :error, "Generate an estimate first.")}

      valuation ->
        case DeveloperValuation.create_share(socket.assigns.user, valuation) do
          {:ok, token, _report} ->
            {:noreply,
             socket
             |> assign(share_url: "/valuation/share/#{token}")
             |> load()
             |> put_flash(:info, "Share link created. Copy it now. It is shown once.")}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, error_message(reason))}
        end
    end
  end

  def handle_event("revoke_share", _params, socket) do
    case socket.assigns.valuation do
      nil ->
        {:noreply, put_flash(socket, :error, "Generate an estimate first.")}

      valuation ->
        case DeveloperValuation.revoke_share(socket.assigns.user, valuation) do
          {:ok, _report} ->
            {:noreply,
             socket |> assign(share_url: nil) |> load() |> put_flash(:info, "Share link revoked.")}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, error_message(reason))}
        end
    end
  end

  def handle_event("accept_report", _params, socket) do
    case socket.assigns.valuation do
      nil ->
        {:noreply, put_flash(socket, :error, "Generate an estimate first.")}

      valuation ->
        case DeveloperValuation.accept_report(socket.assigns.user, valuation) do
          {:ok, _report} ->
            {:noreply,
             socket
             |> load()
             |> put_flash(:info, "Report accepted. Shared links now show that you accepted it.")}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, error_message(reason))}
        end
    end
  end

  @impl true
  def handle_info(:valuation_job, socket) do
    job_id = socket.assigns[:job_id]

    cond do
      is_nil(job_id) ->
        {:noreply, assign(socket, calculating: false)}

      true ->
        case Ooll.Repo.get(Oban.Job, job_id) do
          %{state: "completed"} ->
            {:noreply,
             socket
             |> assign(calculating: false, job_id: nil, share_url: nil, tab: "overview")
             |> load()
             |> put_flash(:info, "Estimate ready.")}

          %{state: state} when state in ["cancelled", "discarded"] ->
            {:noreply,
             socket
             |> assign(calculating: false, job_id: nil)
             |> load()
             |> put_flash(:error, "Could not calculate. Check the values and try again.")}

          nil ->
            {:noreply, assign(socket, calculating: false, job_id: nil)}

          _ ->
            Process.send_after(self(), :valuation_job, 1500)
            {:noreply, socket}
        end
    end
  end

  defp error_message(:premium_required), do: "This feature is for Premium accounts."
  defp error_message(:forbidden), do: "You can only view and change your own valuation."
  defp error_message(:no_claimed_profile), do: "Claim your GitHub profile first."

  defp error_message(:invalid_scenario),
    do: "Choose a valid role, seniority, region, currency, engagement type and basis."

  defp error_message(:no_valuation), do: "Generate an estimate first."
  defp error_message(:refresh_disabled), do: "Refresh is turned off. Turn it on in Controls first."
  defp error_message(:disabled), do: "Developer valuation is turned off."
  defp error_message(:calculate_failed), do: "The calculation failed. Try again in a minute."
  defp error_message(:empty), do: "Write a short message first."

  defp error_message({:rate_limited, %DateTime{} = retry_at}),
    do: "Refresh limit reached. Try again after #{Calendar.strftime(retry_at, "%d %b %H:%M")} UTC."

  defp error_message(%Ecto.Changeset{}), do: "Enter a valid salary amount and currency."
  defp error_message(_), do: "That did not work. Try again."

  # ---------------------------------------------------------------- components

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: ""
  attr :options, :list, required: true

  defp val_select(assigns) do
    ~H"""
    <div class="field">
      <label for={@id}>{@label}</label>
      <select id={@id} name={"valuation[#{@name}]"}>
        <option :for={{label, value} <- @options} value={value} selected={@value == value}>
          {label}
        </option>
      </select>
    </div>
    """
  end

  defp exp_form_values(nil, form) do
    %{
      "amount" => "",
      "currency" => form["currency"] || "USD",
      "period" => "monthly",
      "employment_type" => "employee",
      "work_arrangement" => "any",
      "location_preference" => "",
      "negotiable" => false,
      "is_public" => false
    }
  end

  defp exp_form_values(%SalaryExpectation{} = e, _form) do
    %{
      "amount" => e.amount,
      "currency" => e.currency,
      "period" => e.period,
      "employment_type" => e.employment_type,
      "work_arrangement" => e.work_arrangement,
      "location_preference" => e.location_preference || "",
      "negotiable" => e.negotiable,
      "is_public" => e.is_public
    }
  end

  # ---------------------------------------------------------------- render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} shell={:page}>
      <div class="val-wrap">
        <div class="row between" style="flex-wrap:wrap;gap:10px">
          <div>
            <.link
              navigate={~p"/u/#{@current_scope.user.username}"}
              class="t-xs muted row gap6"
              style="align-items:center"
            >
              <.ico name="back" class="icon-12" /> Profile
            </.link>
            <.hlabel icon="chart" tag="h1" class="disc-title">Developer valuation</.hlabel>
            <p class="t-sm muted" style="margin-top:2px">
              Developer Market Estimate: an estimate from public portfolio evidence and dated market benchmarks. It is not a salary offer, a skill test or a measure of human worth.
            </p>
          </div>
          <div class="row gap6" style="flex-wrap:wrap;align-items:center">
            <span class={["tag", @premium && "tag-live"]}>
              {cond do
                not @paywall -> "Full access"
                @premium -> "Premium"
                true -> "Free"
              end}
            </span>
            <a
              :if={@premium && @valuation}
              href={~p"/developer-valuation/export"}
              target="_blank"
              rel="noopener noreferrer"
              class="btn btn-ghost"
              style="height:30px"
            >
              <.ico name="upload" class="icon-14" /> Export JSON
            </a>
            <a
              :if={@premium && @valuation}
              href={~p"/developer-valuation/export.pdf"}
              target="_blank"
              rel="noopener noreferrer"
              class="btn btn-ghost"
              style="height:30px"
            >
              <.ico name="upload" class="icon-14" /> Export PDF
            </a>
            <.link
              navigate={~p"/developer-valuation/compare"}
              class="btn btn-soft"
              style="height:30px"
            >
              <.ico name="layers" class="icon-14" /> Compare developers
            </.link>
          </div>
        </div>

        <%= if is_nil(@profile) do %>
          <section class="card disc-panel" style="margin-top:14px">
            <.hlabel icon="gh">Claim your GitHub profile first</.hlabel>
            <p class="t-sm fg2" style="margin-top:8px">
              Developer valuation runs only for a claimed profile that you opt in to. Open your unclaimed profile at <span class="mono">ooll.space/u/your-github-login</span> and select "Claim this profile". Then come back here.
            </p>
            <div class="row gap8" style="margin-top:10px;flex-wrap:wrap">
              <.link navigate={~p"/users/settings"} class="btn btn-soft">
                <.ico name="settings" class="icon-14" /> Settings
              </.link>
            </div>
          </section>
        <% else %>
          <section class="card disc-panel" style="margin-top:14px">
            <div class="rail-head">
              <.hlabel icon="filter">Your scenario</.hlabel>
              <span class="t-xs muted mono">@{@profile.login}</span>
            </div>
            <form id="valuation-form" phx-change="change" phx-submit="calculate" class="val-form">
              <p class="t-sm fg2">
                Pick your region and currency, then select "Get my valuation". Ooll reads your public repositories to suggest likely roles and seniority, then shows the market estimate.
              </p>
              <div class="val-grid val-grid-2">
                <.val_select
                  id="v-region"
                  name="region"
                  label="Region"
                  value={@form["region"]}
                  options={@options["regions"]}
                />
                <.val_select
                  id="v-currency"
                  name="currency"
                  label="Currency"
                  value={@form["currency"]}
                  options={@options["currencies"]}
                />
              </div>

              <details class="val-more">
                <summary>
                  Advanced options (optional)
                </summary>
                <p class="t-xs muted">
                  Roles and seniority are detected from your repository metadata by default. Override them here if you want another scenario. Profile README files are never used.
                </p>
                <div class="val-grid val-grid-2">
                  <.val_select
                    id="v-role"
                    name="role"
                    label="Role"
                    value={@form["role"]}
                    options={@options["role_options"]}
                  />
                  <.val_select
                    id="v-seniority"
                    name="seniority"
                    label="Seniority"
                    value={@form["seniority"]}
                    options={@options["seniority_options"]}
                  />
                  <.val_select
                    id="v-engagement"
                    name="engagement_type"
                    label="Engagement type"
                    value={@form["engagement_type"]}
                    options={@options["engagements"]}
                  />
                  <.val_select
                    id="v-basis"
                    name="basis"
                    label="Basis"
                    value={@form["basis"]}
                    options={@options["bases"]}
                  />
                </div>
                <div class="val-grid val-grid-2">
                  <div class="field">
                    <label for="v-years">Years of experience</label>
                    <input
                      id="v-years"
                      type="number"
                      min="0"
                      max="60"
                      name="valuation[years_experience]"
                      value={@form["years_experience"]}
                      placeholder="e.g. 4"
                    />
                  </div>
                  <div class="field">
                    <label for="v-work">Preferred work type</label>
                    <input
                      id="v-work"
                      type="text"
                      name="valuation[preferred_work_type]"
                      value={@form["preferred_work_type"]}
                      placeholder="Remote contract, full-time…"
                    />
                  </div>
                </div>
                <div class="field">
                  <label for="v-history">Role history</label>
                  <textarea
                    id="v-history"
                    name="valuation[role_history]"
                    rows="2"
                    placeholder="Backend engineer at…"
                  >{@form["role_history"]}</textarea>
                </div>
                <div class="val-grid val-grid-2">
                  <div class="field">
                    <label for="v-certs">Certifications</label>
                    <textarea id="v-certs" name="valuation[certifications]" rows="2">{@form[
                      "certifications"
                    ]}</textarea>
                  </div>
                  <div class="field">
                    <label for="v-notes">Portfolio notes or links</label>
                    <textarea
                      id="v-notes"
                      name="valuation[portfolio_notes]"
                      rows="2"
                      placeholder="Case studies, live demos, links"
                    >{@form["portfolio_notes"]}</textarea>
                  </div>
                </div>
                <p class="t-xs muted">
                  Professional context fields are user-supplied. They are labelled user-supplied evidence and are kept separate from GitHub evidence and benchmark data.
                </p>
              </details>

              <div class="row gap8" style="flex-wrap:wrap;margin-top:10px">
                <button type="submit" class="btn btn-primary" phx-disable-with="Calculating…" disabled={@calculating}>
                  <.ico name="sparkles" class="icon-14" />
                  {cond do
                    @calculating -> "Calculating…"
                    @valuation -> "Recalculate"
                    true -> "Get my valuation"
                  end}
                </button>
                <button
                  :if={@valuation}
                  type="button"
                  class="btn btn-ghost"
                  phx-click="refresh"
                >
                  <.ico name="history" class="icon-14" /> Refresh estimate
                </button>
                <span :if={@valuation} class="t-xs muted" style="align-self:center">
                  Refresh limits: Free every {Entitlements.free_refresh_hours()}h, Premium every {Entitlements.premium_refresh_hours()}h.
                </span>
              </div>
              <p class="t-xs muted" style="margin-top:8px">
                Nothing is generated until you ask for it. You can hide, correct, exclude repositories, disable refresh or delete the history at any time.
              </p>
            </form>
          </section>

          <%= if is_nil(@valuation) do %>
            <section class="card disc-panel" style="margin-top:12px">
              <.hlabel icon="info">Opt in to generate your estimate</.hlabel>
              <p class="t-sm fg2" style="margin-top:8px">
                Choose your region and currency and select "Get my valuation". Ooll suggests likely roles and seniority from your public repository metadata (languages, topics and descriptions; never your profile README). The first estimate is free. Free users see the summary and key signals. Premium adds the full report, comparisons, history, a 90-day plan and private sharing.
              </p>
              <ul class="val-list" style="margin-top:8px">
                <li :for={l <- DeveloperValuation.limitations()}>{l}</li>
              </ul>
            </section>
          <% else %>
            <div class="tabs disc-tabs" role="tablist">
              <.link
                :for={{t, icon, label} <- @tabs}
                patch={~p"/developer-valuation?tab=#{t}"}
                class={["tab", @tab == t && "active"]}
                role="tab"
              >
                <.ico name={icon} class="icon-14" /> {label}
              </.link>
            </div>

            <%= case @tab do %>
              <% "overview" -> %>
                <%= render_overview(assigns) %>
              <% "evidence" -> %>
                <%= render_evidence(assigns) %>
              <% "market" -> %>
                <%= render_market(assigns) %>
              <% "portfolio" -> %>
                <%= render_portfolio(assigns) %>
              <% "growth" -> %>
                <%= render_growth(assigns) %>
              <% "history" -> %>
                <%= render_history(assigns) %>
              <% "controls" -> %>
                <%= render_controls(assigns) %>
            <% end %>
          <% end %>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  defp render_overview(assigns) do
    ~H"""
    <ValuationReport.summary r={@report} />

    <%= if @premium do %>
      <ValuationFullReport.report r={@report} />

      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="info">Executive snapshot</.hlabel>
          <span class="tag">Premium report</span>
        </div>
        <div class="val-snap">
          <div>
            <div class="l">Role</div>
            <div class="semi">
              {DeveloperValuation.label("roles", @valuation.selected_role)} · {DeveloperValuation.label(
                "seniorities",
                @valuation.seniority
              )}
            </div>
          </div>
          <div>
            <div class="l">Market</div>
            <div class="semi">
              {DeveloperValuation.label("regions", @valuation.region)} · {@valuation.currency} · {@valuation.basis} · {@valuation.engagement_type}
            </div>
          </div>
          <div>
            <div class="l">Methodology</div>
            <div class="semi">
              v{@valuation.methodology_version} · generated {Calendar.strftime(
                @valuation.generated_at,
                "%d %b %Y"
              )}
            </div>
          </div>
          <div>
            <div class="l">Visibility</div>
            <div class="semi">
              {if @valuation.visibility == "public_summary", do: "public-safe summary", else: "private"}{if @valuation.hidden_at,
                do: " · hidden",
                else: ""}
            </div>
          </div>
        </div>
        <p class="t-xs muted" style="margin-top:8px">
          The full report is private by default. Use Controls to share or revoke a link, or
          <a href={~p"/developer-valuation/export"} target="_blank" rel="noopener noreferrer">export JSON</a>.
        </p>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="list">Limitations</.hlabel>
        </div>
        <ul class="val-list">
          <li :for={l <- @report["limitations"]}>{l}</li>
        </ul>
      </section>
    <% else %>
      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="layers">Key public signals</.hlabel>
          <span class="tag">Free preview</span>
        </div>
        <div class="val-cats">
          <div :for={{_key, c} <- @report["preview"]["categories"]} class="val-cat">
            <div class="row between">
              <span class="semi t-sm">{c["label"]}</span>
              <span class="mono t-sm">{c["score"]}/100</span>
            </div>
            <div class="val-bar"><span style={"width:#{c["score"]}%"}></span></div>
          </div>
        </div>
        <div :if={@report["preview"]["repositories"] != []} style="margin-top:12px">
          <.hlabel icon="package">Strongest repositories</.hlabel>
          <ul class="val-list">
            <li :for={repo <- @report["preview"]["repositories"]}>
              <a
                href={repo["url"]}
                target="_blank"
                rel="noopener noreferrer"
                class="semi"
              >{repo["full_name"] || repo["name"]}</a>
              <span :if={repo["description"]} class="muted"> — {repo["description"]}</span>
            </li>
          </ul>
        </div>
        <div :if={@report["preview"]["gaps"] != []} style="margin-top:12px">
          <.hlabel icon="target">Improvement suggestions</.hlabel>
          <ul class="val-list">
            <li :for={g <- @report["preview"]["gaps"]}>{g}</li>
          </ul>
        </div>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="lock">Premium report sections</.hlabel>
          <span class="tag tag-early">locked</span>
        </div>
        <p class="t-sm muted">
          Premium adds explanation, evidence depth, dated market comparisons, a 90-day plan, valuation history, scenarios and private sharing. It does not show a bigger number.
        </p>
        <div class="val-locked">
          <div :for={s <- @report["sections"]} class="val-lock-row">
            <.ico name="lock" class="icon-14" /> <span>{s["title"]}</span>
            <span class="tag tag-early">Premium</span>
          </div>
        </div>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="list">Limitations</.hlabel>
        </div>
        <ul class="val-list">
          <li :for={l <- @report["limitations"]}>{l}</li>
        </ul>
      </section>
    <% end %>
    """
  end

  defp render_evidence(assigns) do
    ~H"""
    <%= if @premium do %>
      <ValuationReport.technical_evidence r={@report} />
      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="user">User-supplied professional context</.hlabel>
          <span class="tag">self-reported</span>
        </div>
        <div class="val-snap">
          <div>
            <div class="l">Years of experience</div>
            <div class="semi">{@valuation.summary["user_supplied"]["years_experience"] || "—"}</div>
          </div>
          <div>
            <div class="l">Preferred work type</div>
            <div class="semi">{@valuation.summary["user_supplied"]["preferred_work_type"] || "—"}</div>
          </div>
          <div>
            <div class="l">Role history</div>
            <div class="semi">{@valuation.summary["user_supplied"]["role_history"] || "—"}</div>
          </div>
          <div>
            <div class="l">Certifications</div>
            <div class="semi">{@valuation.summary["user_supplied"]["certifications"] || "—"}</div>
          </div>
          <div>
            <div class="l">Portfolio notes</div>
            <div class="semi">{@valuation.summary["user_supplied"]["portfolio_notes"] || "—"}</div>
          </div>
        </div>
        <p class="t-xs muted" style="margin-top:8px">
          User-supplied fields are separate from GitHub-sourced evidence and third-party market benchmarks.
        </p>
      </section>
      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="list">Evidence rows</.hlabel>
          <span class="mono t-xs muted">{length(@valuation.evidence)}</span>
        </div>
        <div class="table-wrap">
          <table class="table disc-table">
            <thead>
              <tr><th>Category</th><th>Signal</th><th>Source</th><th>Observation</th></tr>
            </thead>
            <tbody>
              <tr :for={e <- @valuation.evidence}>
                <td class="t-xs mono">{e.category}</td>
                <td class="t-xs mono">{e.signal_key}</td>
                <td class="t-xs">
                  <span class={["tag", if(e.source_type == "user", do: "tag-feat", else: "tag-live")]}>
                    {if e.source_type == "user", do: "user-supplied", else: e.source_type}
                  </span>
                </td>
                <td class="t-sm">
                  {e.explanation}
                  <a
                    :if={e.source_url not in [nil, ""]}
                    href={e.source_url}
                    target="_blank"
                    rel="noopener noreferrer"
                    class="t-xs"
                    style="margin-left:6px"
                  >source ↗</a>
                </td>
              </tr>
            </tbody>
          </table>
          <p :if={@valuation.evidence == []} class="empty">No evidence rows stored.</p>
        </div>
      </section>
    <% else %>
      <%= locked_notice(assigns, "Technical evidence map", "Premium shows every category, the languages and tools found in public work, source links and missing evidence.") %>
    <% end %>
    """
  end

  defp render_market(assigns) do
    ~H"""
    <%= if @premium do %>
      <ValuationReport.market_comparison r={@report} />
      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="chart">Scenario comparison</.hlabel>
          <span class="tag">Premium</span>
        </div>
        <p class="t-sm muted">
          Same role, region, currency and basis. Market reference bands for other seniority and engagement combinations. Cohorts without reference data are not shown.
        </p>
        <div class="table-wrap">
          <table class="table disc-table">
            <thead>
              <tr><th>Scenario</th><th>Range</th><th>Benchmark date</th><th>Source</th></tr>
            </thead>
            <tbody>
              <tr :for={s <- @scenarios}>
                <td class="t-sm">{s["label"]}</td>
                <td class="mono t-xs">
                  {if s["available"], do: "#{num(s["min"])}–#{num(s["max"])}", else: "not available"}
                </td>
                <td class="mono t-xs">
                  {if s["available"] && s["benchmark_as_of"],
                    do: String.slice(s["benchmark_as_of"], 0, 10),
                    else: "—"}
                </td>
                <td class="t-xs">
                  {if s["available"], do: s["source_name"], else: "no reference data"}
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <p :if={@scenarios == []} class="t-sm muted">No other approved cohorts are available.</p>
      </section>
    <% else %>
      <%= locked_notice(assigns, "Market comparison", "Premium compares role, seniority, region and engagement bands where reliable dated data exists.") %>
    <% end %>
    """
  end

  defp render_portfolio(assigns) do
    ~H"""
    <%= if @premium do %>
      <ValuationReport.portfolio_review r={@report} />
    <% else %>
      <%= locked_notice(assigns, "Portfolio review", "Premium reviews your strongest repositories, project completeness, documentation, release cadence and evidence limitations.") %>
    <% end %>
    """
  end

  defp render_growth(assigns) do
    ~H"""
    <%= if @premium do %>
      <ValuationReport.growth_plan r={@report} />
    <% else %>
      <%= locked_notice(assigns, "90-day growth plan", "Premium turns evidence gaps into a prioritized 90-day plan with links to the evidence behind each observation.") %>
    <% end %>
    """
  end

  defp render_history(assigns) do
    ~H"""
    <%= if @premium do %>
      <ValuationReport.history rows={@report["valuation_history"] || []} />
    <% else %>
      <%= locked_notice(assigns, "Valuation history", "Premium keeps dated snapshots with the methodology version and explains what changed.") %>
    <% end %>
    """
  end

  defp locked_notice(assigns, title, text) do
    assigns = assign(assigns, title: title, text: text)

    ~H"""
    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="lock">{@title}</.hlabel>
        <span class="tag tag-early">Premium</span>
      </div>
      <p class="t-sm muted">{@text}</p>
    </section>
    """
  end

  defp render_controls(assigns) do
    ~H"""
    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="eye">Public profile and visibility</.hlabel>
        <span class={["tag", @valuation.visibility == "public_summary" && is_nil(@valuation.hidden_at) && "tag-live"]}>
          {if @valuation.visibility == "public_summary" && is_nil(@valuation.hidden_at),
            do: "public-safe summary on",
            else: "private"}
        </span>
      </div>
      <p class="t-sm fg2">
        Unclaimed profiles never get a personal valuation. On your own profile you can publish a public-safe summary: evidence index, confidence, scenario and dated benchmark range only. Detailed evidence, gaps, history and report text never become public unless you create a share link.
      </p>
      <div class="row gap8" style="flex-wrap:wrap;margin-top:10px">
        <button
          :if={@valuation.visibility == "public_summary"}
          type="button"
          class="btn btn-ghost"
          phx-click="visibility"
          phx-value-visibility="private"
        >
          <.ico name="lock" class="icon-14" /> Make private
        </button>
        <button
          :if={@valuation.visibility != "public_summary"}
          type="button"
          class="btn btn-soft"
          phx-click="visibility"
          phx-value-visibility="public_summary"
        >
          <.ico name="eye" class="icon-14" /> Show public-safe summary
        </button>
        <button
          type="button"
          class={if @valuation.hidden_at, do: "btn btn-soft", else: "btn btn-ghost"}
          phx-click="toggle_hidden"
          phx-value-hidden={if @valuation.hidden_at, do: "false", else: "true"}
        >
          <.ico name="eye-off" class="icon-14" />
          {if @valuation.hidden_at, do: "Unhide valuation", else: "Hide valuation from profile"}
        </button>
      </div>
    </section>

    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="package">Exclude repositories</.hlabel>
        <span class="mono t-xs muted">{length(@excluded)} excluded</span>
      </div>
      <p class="t-sm muted">
        Excluded repositories are removed from evidence and the estimate is recalculated. The exclusion is kept for future refreshes.
      </p>
      <div class="val-repos">
        <div :for={repo <- @repos} class="val-repo-row">
          <div class="grow" style="min-width:0">
            <div class="semi t-sm">{repo.full_name}</div>
            <div class="t-xs muted">
              {repo.language || "no language"}{if repo.description, do: " · " <> repo.description, else: ""}
            </div>
          </div>
          <button
            type="button"
            class={if Enum.member?(@excluded, repo.id), do: "btn btn-soft", else: "btn btn-ghost"}
            style="height:26px"
            phx-click="toggle_repo"
            phx-value-repo_id={repo.id}
            phx-value-excluded={if Enum.member?(@excluded, repo.id), do: "false", else: "true"}
          >
            {if Enum.member?(@excluded, repo.id), do: "Include again", else: "Exclude"}
          </button>
        </div>
        <p :if={@repos == []} class="t-sm muted">No public repositories stored yet.</p>
      </div>
    </section>

    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="wallet">Salary expectation (optional)</.hlabel>
        <span class="tag">{if @expectation, do: "saved", else: "not set"}</span>
      </div>
      <p class="t-sm muted">
        Your expectation is self-reported and private by default. It can move the evidence-based range by at most 10% of the benchmark band. It never replaces the benchmark. Recalculate after saving to apply it.
      </p>
      <form id="expectation-form" phx-submit="save_expectation" class="val-form" style="margin-top:8px">
        <div class="val-grid val-grid-2">
          <div class="field">
            <label for="exp-amount">Expected amount (per period)</label>
            <input
              id="exp-amount"
              type="number"
              min="1"
              name="expectation[amount]"
              value={@exp_form["amount"]}
              placeholder="e.g. 900000"
            />
          </div>
          <div class="field">
            <label for="exp-currency">Currency</label>
            <select id="exp-currency" name="expectation[currency]">
              <option
                :for={{_label, value} <- @options["currencies"]}
                value={value}
                selected={@exp_form["currency"] == value}
              >
                {value}
              </option>
            </select>
          </div>
          <div class="field">
            <label for="exp-period">Period</label>
            <select id="exp-period" name="expectation[period]">
              <option value="monthly" selected={@exp_form["period"] == "monthly"}>Monthly</option>
              <option value="annual" selected={@exp_form["period"] == "annual"}>Annual</option>
            </select>
          </div>
          <div class="field">
            <label for="exp-employment">Employment type</label>
            <select id="exp-employment" name="expectation[employment_type]">
              <option value="employee" selected={@exp_form["employment_type"] == "employee"}>Employee</option>
              <option value="contract" selected={@exp_form["employment_type"] == "contract"}>Contract</option>
              <option value="freelance" selected={@exp_form["employment_type"] == "freelance"}>Freelance</option>
            </select>
          </div>
          <div class="field">
            <label for="exp-arrangement">Work arrangement</label>
            <select id="exp-arrangement" name="expectation[work_arrangement]">
              <option value="any" selected={@exp_form["work_arrangement"] == "any"}>Any</option>
              <option value="remote" selected={@exp_form["work_arrangement"] == "remote"}>Remote</option>
              <option value="hybrid" selected={@exp_form["work_arrangement"] == "hybrid"}>Hybrid</option>
              <option value="onsite" selected={@exp_form["work_arrangement"] == "onsite"}>Onsite</option>
            </select>
          </div>
          <div class="field">
            <label for="exp-location">Location preference</label>
            <input
              id="exp-location"
              type="text"
              name="expectation[location_preference]"
              value={@exp_form["location_preference"]}
              placeholder="e.g. Lagos or remote"
            />
          </div>
        </div>
        <input type="hidden" name="expectation[negotiable]" value="false" />
        <input type="hidden" name="expectation[is_public]" value="false" />
        <div class="row gap8 wrap" style="margin-top:4px">
          <label class="row gap6 t-sm" style="align-items:center">
            <input
              type="checkbox"
              name="expectation[negotiable]"
              value="true"
              checked={@exp_form["negotiable"] == true}
            /> Negotiable
          </label>
          <label class="row gap6 t-sm" style="align-items:center">
            <input
              type="checkbox"
              name="expectation[is_public]"
              value="true"
              checked={@exp_form["is_public"] == true}
            /> Make expectation public
          </label>
        </div>
        <div class="row gap8" style="flex-wrap:wrap;margin-top:8px">
          <button type="submit" class="btn btn-soft" phx-disable-with="Saving…">
            <.ico name="check" class="icon-14" /> Save expectation
          </button>
          <button
            :if={@expectation}
            type="button"
            class="btn btn-ghost"
            phx-click="delete_expectation"
          >
            <.ico name="trash" class="icon-14" /> Remove expectation
          </button>
        </div>
        <p class="t-xs muted" style="margin-top:6px">
          A private expectation is never shown to other users. The report shows when an expectation moved the range.
        </p>
      </form>
    </section>

    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="history">Refresh controls</.hlabel>
        <span class={["tag", @valuation.refresh_enabled && "tag-live"]}>
          {if @valuation.refresh_enabled, do: "refresh on", else: "refresh off"}
        </span>
      </div>
      <p class="t-sm muted">
        The owner can turn automatic refresh off. Manual refresh is limited to Free every {Entitlements.free_refresh_hours()} hours and Premium every {Entitlements.premium_refresh_hours()} hour. Limits are enforced on the server.
      </p>
      <div class="row gap8" style="flex-wrap:wrap;margin-top:10px">
        <button type="button" class="btn btn-ghost" phx-click="toggle_refresh">
          <.ico name="history" class="icon-14" />
          {if @valuation.refresh_enabled, do: "Disable refresh", else: "Enable refresh"}
        </button>
        <button type="button" class="btn btn-soft" phx-click="refresh">
          <.ico name="sparkles" class="icon-14" /> Refresh now
        </button>
      </div>
    </section>

    <%= if @premium do %>
      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="share">Share and export</.hlabel>
          <span class={["tag", @share_active && "tag-live"]}>
            {if @share_active, do: "link active", else: "private"}
          </span>
        </div>
        <p class="t-sm muted">
          The detailed report is private by default. A share link is revocable and expires after 30 days. Other users and recruiters cannot query your report without it, and the link stops working if Premium ends.
        </p>
        <div :if={@share_url} class="disc-note" style="margin-top:10px">
          <b>Copy this link now. It is shown once.</b>
          <div class="mono t-xs" style="margin-top:4px;word-break:break-all">
            {OollWeb.Endpoint.url()}{@share_url}
          </div>
        </div>
        <div class="row gap8" style="flex-wrap:wrap;margin-top:10px">
          <button type="button" class="btn btn-primary" phx-click="create_share">
            <.ico name="share" class="icon-14" />
            {if @share_active, do: "Create new link", else: "Create share link"}
          </button>
          <button
            :if={@share_active}
            type="button"
            class="btn btn-danger"
            phx-click="revoke_share"
          >
            <.ico name="trash" class="icon-14" /> Revoke link
          </button>
          <button
            :if={!@accepted_at}
            type="button"
            class="btn btn-soft"
            phx-click="accept_report"
          >
            <.ico name="check" class="icon-14" /> Accept report
          </button>
          <span :if={@accepted_at} class="tag tag-live">
            accepted {Calendar.strftime(@accepted_at, "%d %b %Y")}
          </span>
          <a
            href={~p"/developer-valuation/export"}
            target="_blank"
            rel="noopener noreferrer"
            class="btn btn-ghost"
          >
            <.ico name="upload" class="icon-14" /> Export JSON
          </a>
        </div>
      </section>
    <% else %>
      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="share">Share and export</.hlabel>
          <span class="tag tag-early">Premium</span>
        </div>
        <p class="t-sm muted">
          Detailed share links and report export are Premium features. You can still enable the public-safe summary above.
        </p>
      </section>
    <% end %>

    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="flag">Corrections and appeals</.hlabel>
      </div>
      <p class="t-sm muted">
        Something wrong? Correct your data, add context or appeal the estimate. Each request stores the methodology version so old reports stay explainable.
      </p>
      <form id="valuation-feedback-form" phx-submit="feedback" class="val-form" style="margin-top:8px">
        <div class="val-grid val-grid-2">
          <div class="field">
            <label for="fb-type">Type</label>
            <select id="fb-type" name="feedback[feedback_type]">
              <option value="correction">Correction</option>
              <option value="dispute">Dispute</option>
              <option value="comment">Comment</option>
              <option value="appeal">Appeal</option>
            </select>
          </div>
        </div>
        <div class="field">
          <label for="fb-msg">Message</label>
          <textarea
            id="fb-msg"
            name="feedback[message]"
            rows="3"
            placeholder="Tell us what is wrong or what we should add"
          ></textarea>
        </div>
        <button type="submit" class="btn btn-soft" phx-disable-with="Sending…">
          <.ico name="send" class="icon-14" /> Send
        </button>
      </form>
    </section>

    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="trash">Delete valuation history</.hlabel>
      </div>
      <p class="t-sm muted">
        This deletes every valuation snapshot and report for your account, including share links. Feedback requests stay for audit.
      </p>
      <button
        type="button"
        class="btn btn-danger"
        style="margin-top:10px"
        phx-click="delete_history"
        data-confirm="Delete all valuation snapshots and reports?"
      >
        <.ico name="trash" class="icon-14" /> Delete history
      </button>
    </section>
    """
  end
end
