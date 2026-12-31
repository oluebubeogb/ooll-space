defmodule OollWeb.CompareLive do
  @moduledoc """
  Compare 2 to 5 developers side by side: seniority, overall technical score,
  competency table, strengths vs gaps, salary range, ownership quality, activity
  consistency and role fit. Each developer is evaluated from public evidence
  only. Recruiter notes are private to the logged-in user.
  """
  use OollWeb, :live_view

  alias Ooll.Accounts
  alias Ooll.DeveloperValuation
  alias Ooll.DeveloperValuation.{Compare, Entitlements}
  alias OollWeb.CompareTable

  @default_form %{"region" => "nigeria", "currency" => "NGN", "usernames" => ""}

  @impl true
  def mount(params, _session, socket) do
    user = Accounts.get_user!(socket.assigns.current_scope.user.id)
    plan = Entitlements.plan(user)

    socket =
      socket
      |> assign(
        page_title: "Compare developers",
        user: user,
        premium: plan == :premium,
        paywall: Entitlements.paywall_enabled?(),
        options: DeveloperValuation.options(),
        form: @default_form,
        result: nil,
        comparison_id: nil,
        share_url: nil,
        notes: %{},
        recent: Compare.list_comparisons(user)
      )
      |> load_comparison(params["id"])

    {:ok, socket}
  end

  defp load_comparison(socket, nil), do: socket

  defp load_comparison(socket, id) do
    case Compare.get_comparison(socket.assigns.user, id) do
      {:ok, comparison} ->
        data = comparison.comparison_json || %{}
        rows = data["developers"] || []
        names = Enum.map(rows, fn r -> r["username"] end)

        assign(socket,
          result: data,
          comparison_id: comparison.id,
          share_url: share_path(comparison),
          form:
            Map.merge(@default_form, %{
              "region" => get_in(data, ["params", "region"]) || "nigeria",
              "currency" => get_in(data, ["params", "currency"]) || "NGN",
              "usernames" => Enum.join(names, ", ")
            }),
          notes: Compare.notes_for(socket.assigns.user, names)
        )

      _ ->
        socket
    end
  end

  @impl true
  def handle_event("change", %{"compare" => params}, socket) do
    {:noreply, assign(socket, form: Map.merge(socket.assigns.form, params))}
  end

  def handle_event("compare", %{"compare" => params}, socket) do
    form = Map.merge(socket.assigns.form, params)
    user = socket.assigns.user
    locale = %{"region" => form["region"], "currency" => form["currency"]}

    if not socket.assigns.premium do
      {:noreply,
       socket
       |> assign(form: form)
       |> put_flash(:error, "Comparing developers is a Premium feature.")}
    else
      with {:ok, names} <- Compare.parse_usernames(form["usernames"]),
           {:ok, comparison} <- Compare.build(user, names, locale) do
        saved =
          case Compare.save(user, names, locale, comparison) do
            {:ok, row} -> row
            _ -> nil
          end

        {:noreply,
         socket
         |> assign(
           form: form,
           result: comparison,
           comparison_id: saved && saved.id,
           share_url: saved && share_path(saved),
           notes: Compare.notes_for(user, names),
           recent: Compare.list_comparisons(user)
         )
         |> put_flash(:info, "Comparison ready.")}
      else
        {:error, reason} ->
          {:noreply, socket |> assign(form: form) |> put_flash(:error, error_message(reason))}
      end
    end
  end

  def handle_event("delete_comparison", %{"id" => id}, socket) do
    user = socket.assigns.user

    case Compare.delete_comparison(user, id) do
      {:ok, deleted} ->
        {:noreply,
         socket
         |> assign(
           recent: Compare.list_comparisons(user),
           comparison_id: if(socket.assigns.comparison_id == deleted.id, do: nil, else: socket.assigns.comparison_id),
           share_url: if(socket.assigns.comparison_id == deleted.id, do: nil, else: socket.assigns.share_url)
         )
         |> put_flash(:info, "Saved comparison deleted.")}

      _ ->
        {:noreply, put_flash(socket, :error, "That saved comparison was not found.")}
    end
  end

  def handle_event("save_note", %{"username" => username, "note" => note}, socket) do
    case Compare.save_note(socket.assigns.user, username, note) do
      {:ok, _} ->
        names = result_names(socket.assigns.result)
        {:noreply,
         socket
         |> assign(notes: Compare.notes_for(socket.assigns.user, names))
         |> put_flash(:info, "Private recruiter note saved.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  defp share_path(%{share_token: token}) when is_binary(token) and token != "",
    do: "/valuation/compare/#{token}"

  defp share_path(_), do: nil

  defp result_names(nil), do: []

  defp result_names(result) do
    (result["developers"] || [])
    |> Enum.map(fn r -> r["username"] end)
    |> Enum.reject(&is_nil/1)
  end

  defp error_message(:premium_required), do: "Comparing developers is a Premium feature."
  defp error_message(:need_two), do: "Enter 2 to 5 GitHub usernames."
  defp error_message(:too_many), do: "Enter at most 5 GitHub usernames."
  defp error_message(:invalid_username), do: "One username is not a valid GitHub login."
  defp error_message(:no_candidates), do: "None of these usernames could be evaluated."
  defp error_message(:disabled), do: "Developer valuation is turned off."
  defp error_message(:rate_limited), do: "Too many public estimates for this username. Try again in about an hour."
  defp error_message(_), do: "That did not work. Try again."

  # ---------------------------------------------------------------- render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} shell={:page}>
      <div class="val-wrap">
        <div class="row between" style="flex-wrap:wrap;gap:10px">
          <div>
            <.link
              navigate={~p"/developer-valuation"}
              class="t-xs muted row gap6"
              style="align-items:center"
            >
              <.ico name="back" class="icon-12" /> My valuation
            </.link>
            <.hlabel icon="layers" tag="h1" class="disc-title">Compare developers</.hlabel>
            <p class="t-sm muted" style="margin-top:2px">
              Select 2 to 5 public GitHub accounts for a side-by-side comparison of seniority, technical score,
              competencies, strengths, gaps, salary range, ownership quality and activity consistency.
            </p>
          </div>
          <span class={["tag", @premium && "tag-live"]}>
            {cond do
              not @paywall -> "Full access"
              @premium -> "Premium"
              true -> "Free"
            end}
          </span>
        </div>

        <section class="card disc-panel" style="margin-top:14px">
          <div class="rail-head">
            <.hlabel icon="filter">Choose developers</.hlabel>
            <span class="t-xs muted">public evidence only</span>
          </div>
          <form id="compare-form" phx-change="change" phx-submit="compare" class="val-form">
            <div class="field">
              <label for="c-usernames">GitHub usernames (2–5), separated by comma, space or new line</label>
              <textarea
                id="c-usernames"
                name="compare[usernames]"
                rows="2"
                placeholder="username-one, username-two"
              >{@form["usernames"]}</textarea>
            </div>
            <div class="val-grid val-grid-2">
              <.val_select
                id="c-region"
                name="region"
                label="Region"
                value={@form["region"]}
                options={@options["regions"]}
              />
              <.val_select
                id="c-currency"
                name="currency"
                label="Currency"
                value={@form["currency"]}
                options={@options["currencies"]}
              />
            </div>
            <div class="row gap8" style="flex-wrap:wrap;margin-top:6px">
              <button type="submit" class="btn btn-primary" phx-disable-with="Comparing…">
                <.ico name="chart" class="icon-14" /> Compare
              </button>
            </div>
          </form>
        </section>

        <%= if is_nil(@result) do %>
          <section class="card disc-panel" style="margin-top:12px">
            <.hlabel icon="info">No comparison yet</.hlabel>
            <p class="t-sm fg2" style="margin-top:8px">
              Enter 2 to 5 public GitHub usernames and select "Compare".
            </p>
          </section>
        <% else %>
          <% rows = @result["developers"] || [] %>
          <CompareTable.table result={@result} />

          <section :if={@share_url} class="card disc-panel val-section">
            <div class="rail-head">
              <.hlabel icon="share">Share this snapshot</.hlabel>
              <span class="tag tag-live">same result, same date</span>
            </div>
            <p class="t-sm muted" style="margin-top:8px">
              Anyone who opens this link sees this exact snapshot and its date. It does not recalculate live.
              Private recruiter notes are never shown on the link.
            </p>
            <div class="mono t-xs" style="margin-top:8px;word-break:break-all">
              {OollWeb.Endpoint.url()}{@share_url}
            </div>
            <div class="row gap8" style="flex-wrap:wrap;margin-top:8px">
              <button type="button" class="btn btn-soft" data-copy={OollWeb.Endpoint.url() <> @share_url}>
                <.ico name="copy" class="icon-14" /><span data-copy-label>Copy link</span>
              </button>
              <a href={@share_url} target="_blank" rel="noopener noreferrer" class="btn btn-ghost">
                <.ico name="eye" class="icon-14" /> Open shared view
              </a>
            </div>
          </section>

          <section :if={(@result["failed"] || []) != []} class="card disc-panel val-section">
            <div class="rail-head"><.hlabel icon="info">Not evaluated</.hlabel></div>
            <ul class="val-list" style="margin-top:8px">
              <li :for={f <- @result["failed"]}>@{f["username"]}: {f["error"]}</li>
            </ul>
          </section>

          <div class="val-cols" style="margin-top:12px">
            <section :for={row <- rows} class="card disc-panel val-section">
              <div class="rail-head">
                <.hlabel icon="user">@{row["username"]}</.hlabel>
                <span class="tag">{row["live"] && "fresh GitHub data" || "stored data"}</span>
              </div>
              <p class="t-xs muted" style="margin-top:4px">
                {row["seniority"]} ·
                {if is_integer(row["overall_score"]), do: "#{row["overall_score"]}/100", else: "no score"}
                · original work {get_in(row, ["ownership", "original_work_percent"]) || 0}%
              </p>
              <div style="margin-top:8px">
                <.hlabel icon="check">Key strengths</.hlabel>
                <ul class="val-list">
                  <li :for={s <- Enum.take(row["strengths"] || [], 3)}>{s}</li>
                  <li :if={(row["strengths"] || []) == []} class="muted">No strength signal reached the threshold.</li>
                </ul>
              </div>
              <div style="margin-top:8px">
                <.hlabel icon="target">Key gaps</.hlabel>
                <ul class="val-list">
                  <li :for={g <- Enum.take(row["gaps"] || [], 3)}>{g}</li>
                  <li :if={(row["gaps"] || []) == []} class="muted">No gap was found by the rubric.</li>
                </ul>
              </div>
              <div style="margin-top:10px">
                <.hlabel icon="flag">Private recruiter note</.hlabel>
                <form phx-submit="save_note" class="val-form" style="margin-top:6px">
                  <input type="hidden" name="username" value={row["username"]} />
                  <div class="field">
                    <textarea
                      name="note"
                      rows="3"
                      placeholder="Only you can see this note"
                    >{@notes[row["username"]]}</textarea>
                  </div>
                  <button type="submit" class="btn btn-soft" style="height:28px">
                    <.ico name="send" class="icon-14" /> Save note
                  </button>
                </form>
                <p class="t-xs muted" style="margin-top:4px">
                  Notes are private to your account. They are never shown to the developer or other users.
                </p>
              </div>
              <p class="t-xs muted" style="margin-top:8px">
                <a :if={row["profile_url"]} href={row["profile_url"]} target="_blank" rel="noopener noreferrer">
                  Open GitHub profile of @{row["username"]}
                </a>
              </p>
            </section>
          </div>
        <% end %>

        <section :if={@recent != []} class="card disc-panel val-section">
          <div class="rail-head">
            <.hlabel icon="history">Saved comparisons</.hlabel>
            <span class="mono t-xs muted">{length(@recent)}</span>
          </div>
          <ul class="val-list" style="margin-top:8px">
            <li :for={c <- @recent} class="row between" style="gap:8px;align-items:center">
              <span>
                <.link navigate={~p"/developer-valuation/compare/#{c.id}"} class="semi">
                  {Enum.join(c.usernames, ", ")}
                </.link>
                <span class="muted"> · {gmt1(c.inserted_at, "%d %b %Y %H:%M")} GMT+1</span>
              </span>
              <span class="row gap6" style="align-items:center">
                <button
                  :if={c.share_token}
                  type="button"
                  class="btn btn-ghost"
                  style="height:26px"
                  data-copy={OollWeb.Endpoint.url() <> "/valuation/compare/#{c.share_token}"}
                >
                  <.ico name="copy" class="icon-14" /><span data-copy-label>Copy link</span>
                </button>
                <button
                  type="button"
                  class="btn btn-ghost"
                  style="height:26px"
                  phx-click="delete_comparison"
                  phx-value-id={c.id}
                  data-confirm="Delete this saved comparison?"
                >
                  <.ico name="trash" class="icon-14" /> Delete
                </button>
              </span>
            </li>
          </ul>
        </section>
      </div>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: ""
  attr :options, :list, required: true

  defp val_select(assigns) do
    ~H"""
    <div class="field">
      <label for={@id}>{@label}</label>
      <select id={@id} name={"compare[#{@name}]"}>
        <option :for={{label, value} <- @options} value={value} selected={@value == value}>
          {label}
        </option>
      </select>
    </div>
    """
  end
end
