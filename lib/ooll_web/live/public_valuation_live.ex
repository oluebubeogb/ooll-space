defmodule OollWeb.PublicValuationLive do
  @moduledoc """
  Public read-only Developer Valuation for any Ooll user or GitHub-discovered
  profile. When the account owner already generated a valuation (Free or
  Premium), visitors see that valuation. Otherwise visitors pick a region and
  currency and press one button to generate a temporary estimate that is never
  saved. Roles and seniority are detected from public repository metadata.
  """
  use OollWeb, :live_view

  alias Ooll.Accounts
  alias Ooll.DeveloperValuation
  alias Ooll.DeveloperValuation.Entitlements
  alias Ooll.GitHub.Discovery
  alias OollWeb.{ValuationFullReport, ValuationReport}

  @default_form %{
    "region" => "worldwide",
    "currency" => "USD"
  }

  @impl true
  def mount(%{"username" => username}, _session, socket) do
    socket =
      socket
      |> assign(
        page_title: "Developer valuation",
        form: @default_form,
        not_found: false,
        mode: :missing,
        owner: nil,
        profile: nil,
        valuation: nil,
        report: %{},
        premium: false,
        subject_username: username,
        options: DeveloperValuation.options()
      )
      |> load_subject(username)

    {:ok, socket}
  end

  defp load_subject(socket, username) do
    case resolve(username) do
      nil ->
        case DeveloperValuation.live_profile(username) do
          {:ok, profile} ->
            assign(socket,
              not_found: false,
              owner: nil,
              profile: profile,
              subject_username: profile.login,
              mode: :prompt,
              valuation: nil,
              report: %{},
              premium: false
            )

          _ ->
            assign(socket, not_found: true, mode: :missing)
        end

      {owner, profile} ->
        socket =
          socket
          |> assign(
            not_found: false,
            owner: owner,
            profile: profile,
            subject_username:
              (owner && owner.username) || (profile && profile.login) || username
          )

        stored = if owner && profile, do: DeveloperValuation.latest(owner, profile), else: nil

        cond do
          stored != nil and is_nil(stored.hidden_at) ->
            plan = Entitlements.plan(owner)

            report =
              case DeveloperValuation.report_for(owner, stored) do
                {:ok, row} -> row.structured_report
                _ -> %{}
              end

            assign(socket,
              mode: :stored,
              valuation: stored,
              report: report || %{},
              premium: plan == :premium
            )

          profile == nil ->
            assign(socket, mode: :no_profile, valuation: nil, report: %{})

          true ->
            assign(socket, mode: :prompt, valuation: nil, report: %{}, premium: false)
        end
    end
  end

  defp resolve(username) do
    user = Accounts.get_user_by_username(username)
    gh = Discovery.get_public_profile(username)

    cond do
      user != nil ->
        profile = DeveloperValuation.claimed_profile(user) || gh
        {user, profile}

      gh != nil ->
        owner =
          if gh.claimed_by_user_id do
            try do
              Accounts.get_user!(gh.claimed_by_user_id)
            rescue
              Ecto.NoResultsError -> nil
            end
          end

        {owner, gh}

      true ->
        nil
    end
  end

  defp compute_preview(socket, form) do
    case socket.assigns.profile do
      nil ->
        assign(socket,
          mode: :no_profile,
          valuation: nil,
          report: %{},
          premium: false
        )

      profile ->
        case DeveloperValuation.preview(profile, form) do
          {:ok, %{valuation: v, report: r}} ->
            assign(socket,
              mode: :temporary,
              valuation: v,
              report: r,
              premium: Map.get(r, "tier") == "premium"
            )

          {:error, _} ->
            assign(socket,
              mode: :no_profile,
              valuation: nil,
              report: %{},
              premium: false
            )
        end
    end
  end

  # ---------------------------------------------------------------- events

  @impl true
  def handle_event("scenario", %{"valuation" => params}, socket) do
    {:noreply, assign(socket, form: Map.merge(socket.assigns.form, params))}
  end

  @impl true
  def handle_event("value", %{"valuation" => params}, socket) do
    form = Map.merge(socket.assigns.form, Map.take(params, ["region", "currency"]))
    {:noreply, socket |> assign(form: form) |> compute_preview(form)}
  end

  @impl true
  def handle_event("delete_history_row", %{"id" => id}, socket) do
    case socket.assigns[:current_scope] do
      %{user: user} when not is_nil(user) ->
        case DeveloperValuation.delete_snapshot(user, id) do
          :ok ->
            {:noreply,
             socket
             |> assign(page_title: "Developer valuation")
             |> load_subject(socket.assigns.subject_username)
             |> put_flash(:info, "Snapshot deleted.")}

          {:error, :forbidden} ->
            {:noreply, put_flash(socket, :error, "You can only delete your own valuation history.")}

          _ ->
            {:noreply, put_flash(socket, :error, "Snapshot not found.")}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Log in as the owner to delete history.")}
    end
  end

  @impl true
  def render(assigns) do
    preview =
      if is_map(assigns.report) and assigns.report != %{} do
        Map.get(assigns.report, "preview") || %{}
      else
        %{}
      end

    assigns =
      assign(assigns,
        preview: preview,
        categories:
          preview
          |> Map.get("categories", %{})
          |> then(&if(is_map(&1), do: &1, else: %{}))
          |> Enum.sort_by(fn {_k, c} -> -(c["score"] || 0) end),
        repos: Map.get(preview, "repositories", []) || [],
        gaps: Map.get(preview, "gaps", []) || []
      )

    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} shell={:page}>
      <div class="val-wrap">
        <div class="row between" style="flex-wrap:wrap;gap:10px">
          <div>
            <.link
              navigate={~p"/u/#{@subject_username}"}
              class="t-xs muted row gap6"
              style="align-items:center"
            >
              <.ico name="back" class="icon-12" /> Profile
            </.link>
            <.hlabel icon="chart" tag="h1" class="disc-title">Developer valuation</.hlabel>
          </div>
          <div class="row gap6" style="flex-wrap:wrap;align-items:center">
            <span :if={@mode == :stored} class="tag tag-live">
              Valuation by @{@owner.username}
            </span>
            <span :if={@mode == :temporary} class="tag tag-early">Temporary estimate</span>
            <span
              :if={@mode == :stored and Entitlements.paywall_enabled?()}
              class={["tag", @premium && "tag-live"]}
            >
              {if @premium, do: "Premium", else: "Free"}
            </span>
          </div>
        </div>

        <%= if @not_found do %>
          <section class="card disc-panel" style="margin-top:14px">
            <.hlabel icon="info">Profile not found</.hlabel>
            <p class="t-sm fg2" style="margin-top:8px">
              No Ooll account matches this username, and GitHub has no public account with this login.
            </p>
          </section>
        <% else %>
          <%= if @mode == :no_profile do %>
            <section class="card disc-panel" style="margin-top:12px">
              <.hlabel icon="gh">No GitHub profile linked</.hlabel>
              <p class="t-sm fg2" style="margin-top:8px">
                @{@subject_username} has no public GitHub profile stored yet, so there is no portfolio evidence to estimate.
              </p>
            </section>
          <% end %>

          <%= if @mode in [:prompt, :temporary] do %>
            <section class="card disc-panel" style="margin-top:14px">
              <div class="rail-head">
                <.hlabel icon="filter">
                  {if @mode == :temporary, do: "Temporary estimate", else: "Get a market estimate"}
                </.hlabel>
                <span class="t-xs muted mono">@{@profile.login}</span>
              </div>
              <p class="t-sm fg2">
                <%= if @mode == :temporary do %>
                  @{@subject_username} has not generated a valuation on their account yet. This temporary estimate is not saved. Change the region or currency and select "Get valuation" again to recalculate.
                <% else %>
                  @{@subject_username} has not generated a valuation on their account yet. Pick a region and currency, then select "Get valuation". Ooll suggests likely roles and seniority from public repository metadata. The temporary estimate is not saved.
                <% end %>
              </p>
              <form id="public-valuation-form" phx-change="scenario" phx-submit="value" class="val-form" style="margin-top:10px">
                <div class="val-grid val-grid-2">
                  <.val_select
                    id="pv-region"
                    name="region"
                    label="Region"
                    value={@form["region"]}
                    options={@options["regions"]}
                  />
                  <.val_select
                    id="pv-currency"
                    name="currency"
                    label="Currency"
                    value={@form["currency"]}
                    options={@options["currencies"]}
                  />
                </div>
                <div class="row gap8" style="flex-wrap:wrap;margin-top:4px">
                  <button type="submit" class="btn btn-primary" phx-disable-with="Valuing…">
                    <.ico name="sparkles" class="icon-14" />
                    Get valuation
                  </button>
                </div>
                <p class="t-xs muted">
                  Ooll fetches fresh public GitHub data for this account when you ask: repositories, languages, topics, file names (tests, CI, database and infrastructure signals) and merged pull requests. The profile README repository and README text are never used. If GitHub is not reachable, stored public metadata is used and the report says so.
                </p>
              </form>
            </section>
          <% end %>

          <%= if @mode in [:stored, :temporary] and @report != %{} do %>
            <ValuationReport.summary r={@report} />

            <%= if @premium do %>
              <ValuationFullReport.report r={@report} />
              <ValuationReport.technical_evidence r={@report} />
              <ValuationReport.portfolio_review r={@report} />
              <ValuationReport.market_comparison r={@report} />
              <ValuationReport.growth_plan r={@report} />
            <% else %>
              <section class="card disc-panel val-section">
                <div class="rail-head">
                  <.hlabel icon="layers">Key public signals</.hlabel>
                  <span class="tag">
                    {if @mode == :temporary, do: "Temporary estimate", else: "Free preview"}
                  </span>
                </div>
                <div class="val-cats">
                  <div :for={{_key, c} <- @categories} class="val-cat">
                    <div class="row between">
                      <span class="semi t-sm">{c["label"]}</span>
                      <span class="mono t-sm">{c["score"]}/100</span>
                    </div>
                    <div class="val-bar"><span style={"width:#{c["score"]}%"}></span></div>
                  </div>
                </div>
                <div :if={@repos != []} style="margin-top:12px">
                  <.hlabel icon="package">Strongest repositories</.hlabel>
                  <ul class="val-list">
                    <li :for={repo <- @repos}>
                      <a
                        href={repo["url"]}
                        target="_blank"
                        rel="noopener noreferrer"
                        class="semi"
                      >{repo["full_name"] || repo["name"]}</a>
                      <span :if={repo["description"]} class="muted">
                        — {repo["description"]}
                      </span>
                    </li>
                  </ul>
                </div>
                <div :if={@gaps != []} style="margin-top:12px">
                  <.hlabel icon="target">Improvement suggestions</.hlabel>
                  <ul class="val-list">
                    <li :for={g <- @gaps}>{g}</li>
                  </ul>
                </div>
              </section>
            <% end %>

            <section class="card disc-panel val-section">
              <div class="rail-head">
                <.hlabel icon="list">Limitations</.hlabel>
              </div>
              <ul class="val-list">
                <li :for={l <- @report["limitations"] || []}>{l}</li>
              </ul>
              <p :if={@mode == :temporary} class="t-xs muted" style="margin-top:8px">
                This temporary estimate is not saved. Only @{@subject_username} can generate and save their own valuation from their account.
              </p>
            </section>
          <% end %>
        <% end %>

        <%= if @mode == :stored and owner_viewer?(@owner, @current_scope) and @report != %{} do %>
          <ValuationReport.history rows={@report["valuation_history"] || []} can_delete={true} />
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  defp owner_viewer?(%{id: id}, %{user: %{id: id}}), do: true
  defp owner_viewer?(_, _), do: false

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
end
