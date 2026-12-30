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
  alias Ooll.DeveloperValuation.{Compare, Entitlements, Intel}

  @default_form %{"region" => "worldwide", "currency" => "USD", "usernames" => ""}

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
          form:
            Map.merge(@default_form, %{
              "region" => get_in(data, ["params", "region"]) || "worldwide",
              "currency" => get_in(data, ["params", "currency"]) || "USD",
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
           comparison_id: if(socket.assigns.comparison_id == deleted.id, do: nil, else: socket.assigns.comparison_id)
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
          <section class="card disc-panel val-section">
            <div class="rail-head">
              <.hlabel icon="chart">Side-by-side comparison</.hlabel>
              <span class="mono t-xs muted">{@result["params"]["region"]} · {@result["params"]["currency"]} · monthly</span>
            </div>
            <p class="t-sm fg2" style="margin-top:8px">{@result["summary"]}</p>
            <p class="t-sm" style="margin-top:4px">{@result["role_fit"]}</p>
            <div class="table-wrap" style="margin-top:10px">
              <table class="table disc-table">
                <thead>
                  <tr>
                    <th>Signal</th>
                    <th :for={row <- rows}>@{row["username"]}</th>
                  </tr>
                </thead>
                <tbody>
                  <tr>
                    <td class="semi t-sm">Seniority</td>
                    <td :for={row <- rows} class="t-sm">{row["seniority"] || "Not available"}</td>
                  </tr>
                  <tr>
                    <td class="semi t-sm">Overall technical score</td>
                    <td :for={row <- rows} class="mono t-sm">
                      {if is_integer(row["overall_score"]), do: "#{row["overall_score"]}/100", else: "Not available"}
                    </td>
                  </tr>
                  <tr>
                    <td class="semi t-sm">Salary range (monthly)</td>
                    <td :for={row <- rows} class="mono t-xs">
                      {if get_in(row, ["salary", "available"]) == true,
                        do: row["salary"]["range_text"],
                        else: "Not available"}
                    </td>
                  </tr>
                  <tr>
                    <td class="semi t-sm">Original work share</td>
                    <td :for={row <- rows} class="mono t-xs">
                      {get_in(row, ["ownership", "original_work_percent"]) || 0}%
                    </td>
                  </tr>
                  <tr>
                    <td class="semi t-sm">Original repos / forks / merged PRs</td>
                    <td :for={row <- rows} class="mono t-xs">
                      {get_in(row, ["ownership", "original_count"]) || 0} / {get_in(row, ["ownership", "fork_count"]) || 0} / {get_in(row, ["ownership", "merged_pr_count"]) || 0}
                    </td>
                  </tr>
                  <tr>
                    <td class="semi t-sm">Activity consistency</td>
                    <td :for={row <- rows} class="mono t-xs">
                      {if is_integer(get_in(row, ["consistency", "score"])),
                        do: "#{get_in(row, ["consistency", "score"])}/100",
                        else: "Not available"}
                    </td>
                  </tr>
                  <tr>
                    <td class="semi t-sm">Role fit: backend</td>
                    <td :for={row <- rows} class="mono t-xs">{fit_cell(row, "backend")}</td>
                  </tr>
                  <tr>
                    <td class="semi t-sm">Role fit: frontend</td>
                    <td :for={row <- rows} class="mono t-xs">{fit_cell(row, "frontend")}</td>
                  </tr>
                  <tr>
                    <td class="semi t-sm">Role fit: platform / DevOps</td>
                    <td :for={row <- rows} class="mono t-xs">{fit_cell(row, "platform")}</td>
                  </tr>
                  <tr>
                    <td class="semi t-sm">Role fit: general software</td>
                    <td :for={row <- rows} class="mono t-xs">{fit_cell(row, "general")}</td>
                  </tr>
                  <tr :for={i <- 0..7}>
                    <td class="semi t-sm">{comp_label(@result, i)}</td>
                    <td :for={row <- rows} class="mono t-xs">{comp_cell(row, i)}</td>
                  </tr>
                </tbody>
              </table>
            </div>
            <p class="t-xs muted" style="margin-top:8px">{@result["note"]}</p>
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
                <span class="muted"> · {Calendar.strftime(c.inserted_at, "%d %b %Y %H:%M")} UTC</span>
              </span>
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
            </li>
          </ul>
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp fit_cell(row, key) do
    case get_in(row, ["role_fit", key]) do
      score when is_integer(score) -> "#{score}/100"
      _ -> "—"
    end
  end

  defp comp_label(result, index) do
    first = List.first(result["developers"] || []) || %{}

    case Enum.at(first["competencies"] || [], index) do
      %{"label" => label} -> label
      _ -> (Enum.at(Intel.competencies(), index) || %{})["label"] || "Competency #{index + 1}"
    end
  end

  defp comp_cell(row, index) do
    case Enum.at(row["competencies"] || [], index) do
      %{"score" => score, "confidence" => confidence} when is_integer(score) ->
        "#{score}/100 · #{confidence}"

      _ ->
        "Insufficient public evidence"
    end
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
