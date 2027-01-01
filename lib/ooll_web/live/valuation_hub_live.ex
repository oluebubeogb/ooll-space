defmodule OollWeb.ValuationHubLive do
  @moduledoc """
  Public Valuation page. Logged-in and logged-out users can value any developer
  from a plain GitHub username, an @username or a GitHub profile URL. The
  valuation is a temporary estimate and is not saved. A successful valuation
  also imports the public profile into Ooll when it is not stored yet.
  Admin-picked featured developers show below the input.
  """
  use OollWeb, :live_view

  import Ecto.Query

  alias Ooll.Accounts
  alias Ooll.DeveloperValuation
  alias Ooll.DeveloperValuation.Featured
  alias Ooll.GitHub.{Discovery, Profile}
  alias Ooll.Repo
  alias OollWeb.{ValuationFullReport, ValuationReport}

  require Logger

  @default_params %{"region" => "nigeria", "currency" => "NGN"}

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope && socket.assigns.current_scope.user

    {:ok,
     assign(socket,
       page_title: "Developer valuation",
       signed_in: user != nil,
       form: to_form(%{"username" => ""}, as: :valuation),
       suggestions: [],
       result: nil,
       error: nil,
       loading: false,
       loading_username: nil,
       featured: featured_cards()
     )}
  end

  # ---------------------------------------------------------------- events

  @impl true
  def handle_event("suggest", %{"valuation" => %{"username" => raw}}, socket) do
    {:noreply,
     assign(socket,
       form: to_form(%{"username" => raw}, as: :valuation),
       suggestions: suggestions(raw),
       error: nil
     )}
  end

  def handle_event("pick", _params, %{assigns: %{loading: true}} = socket) do
    {:noreply, socket}
  end

  def handle_event("pick", %{"u" => username}, socket) do
    {:noreply, start_value(socket, username)}
  end

  def handle_event("value", _params, %{assigns: %{loading: true}} = socket) do
    {:noreply, socket}
  end

  def handle_event("value", %{"valuation" => %{"username" => raw}}, socket) do
    {:noreply, start_value(socket, raw)}
  end

  # ---------------------------------------------------------------- valuation

  # Set the loading state first, then run the slow valuation in a task so the
  # page can show it before GitHub responds. This stops repeated clicks.
  defp start_value(socket, raw) do
    username = normalize_username(raw)
    form = to_form(%{"username" => raw}, as: :valuation)

    cond do
      username == "" ->
        assign(socket,
          form: form,
          suggestions: [],
          result: nil,
          error: "Enter a GitHub username, @username or profile URL."
        )

      not DeveloperValuation.valid_username?(username) ->
        assign(socket,
          form: form,
          suggestions: [],
          result: nil,
          error: "That is not a valid GitHub username."
        )

      true ->
        socket
        |> assign(
          form: form,
          suggestions: [],
          error: nil,
          result: nil,
          loading: true,
          loading_username: username
        )
        |> start_async(:value, fn -> value_username(username) end)
    end
  end

  defp value_username(username) do
    case safe_preview_stored_or_live(username) do
      {:ok, %{valuation: valuation, report: report}} ->
        auto_import(username)
        {:ok, username, valuation, report}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @impl true
  def handle_async(:value, {:ok, {:ok, username, valuation, report}}, socket) do
    {:noreply,
     assign(socket,
       result: build_result(username, valuation, report),
       loading: false,
       loading_username: nil
     )}
  end

  def handle_async(:value, {:ok, {:error, reason}}, socket) do
    {:noreply,
     assign(socket,
       result: nil,
       error: error_message(reason),
       loading: false,
       loading_username: nil
     )}
  end

  def handle_async(:value, {:exit, _reason}, socket) do
    {:noreply,
     assign(socket,
       result: nil,
       error: error_message(:calculate_failed),
       loading: false,
       loading_username: nil
     )}
  end

  defp safe_preview(username) do
    try do
      DeveloperValuation.preview_username(username, @default_params)
    rescue
      error ->
        Logger.error("Valuation hub preview failed: " <> Exception.format(:error, error, __STACKTRACE__))
        {:error, :calculate_failed}
    catch
      kind, reason ->
        Logger.error("Valuation hub preview failed: #{inspect({kind, reason})}")
        {:error, :calculate_failed}
    end
  end

  # Prefer a stored (and synced) profile when one exists, so a username that
  # was valued before shows the same evidence as the logged-in valuation. It
  # still fetches live data and merges it with the stored rows. Fall back to a
  # pure live fetch for usernames that have not been imported yet.
  defp safe_preview_stored_or_live(username) do
    case stored_profile(username) do
      %Profile{} = profile ->
        try do
          DeveloperValuation.preview(profile, @default_params)
        rescue
          error ->
            Logger.error("Valuation hub preview failed: " <> Exception.format(:error, error, __STACKTRACE__))
            safe_preview(username)
        catch
          kind, reason ->
            Logger.error("Valuation hub preview failed: #{inspect({kind, reason})}")
            safe_preview(username)
        end

      _ ->
        safe_preview(username)
    end
  end

  defp build_result(username, valuation, report) do
    preview =
      if is_map(report) and report != %{} do
        Map.get(report, "preview") || %{}
      else
        %{}
      end

    categories =
      preview
      |> Map.get("categories", %{})
      |> then(&if(is_map(&1), do: &1, else: %{}))
      |> Enum.sort_by(fn {_k, c} -> -(c["score"] || 0) end)

    %{
      username: username,
      valuation: valuation,
      report: report,
      premium: is_map(report) and Map.get(report, "tier") == "premium",
      categories: categories,
      repos: Map.get(preview, "repositories", []) || [],
      gaps: Map.get(preview, "gaps", []) || []
    }
  end

  # Store the public profile in Ooll after a successful valuation. Best effort:
  # it never blocks or fails the valuation.
  defp auto_import(username) do
    with true <- Discovery.enabled?(),
         nil <- stored_profile(username) do
      try do
        Discovery.import_url(username)
      rescue
        _ -> {:error, :import_failed}
      catch
        _, _ -> {:error, :import_failed}
      end
    end

    :ok
  end

  defp stored_profile(username) do
    Repo.one(
      from p in Profile,
        where: ilike(p.login, ^username) and is_nil(p.suppressed_at),
        limit: 1
    )
  end

  # ---------------------------------------------------------------- suggestions

  defp suggestions(raw) do
    term = normalize_username(raw)

    if term == "" do
      []
    else
      users =
        Accounts.search_users(term, 4)
        |> Enum.map(fn u ->
          %{username: u.username, name: u.name, user: u, source: "on Ooll"}
        end)

      profiles =
        Discovery.search_profiles(term, 4)
        |> Enum.map(fn p ->
          %{username: p.login, name: p.name, user: nil, source: "GitHub profile"}
        end)

      (users ++ profiles)
      |> Enum.uniq_by(&String.downcase(&1.username))
      |> Enum.take(8)
    end
  end

  # Accepts a plain username, @username, github.com/username or a full profile URL.
  defp normalize_username(raw) do
    raw
    |> to_string()
    |> String.trim()
    |> String.replace(~r{\A(https?://)?(www\.)?github\.com/}i, "")
    |> String.trim_trailing("/")
    |> String.trim_leading("@")
    |> String.trim()
  end

  defp error_message(:invalid_username),
    do: "That is not a valid GitHub username."

  defp error_message(:not_found),
    do: "GitHub has no public profile with that username."

  defp error_message(:no_profile),
    do: "This account has no public repository evidence yet."

  defp error_message(:rate_limited),
    do: "Too many estimates for this username. Try again in about an hour."

  defp error_message(:disabled),
    do: "Developer valuation is turned off."

  defp error_message(_),
    do: "The valuation did not work. Try again."

  # ---------------------------------------------------------------- featured

  defp featured_cards do
    Featured.list()
    |> Enum.map(fn f ->
      profile = f.profile

      %{
        id: f.id,
        profile: profile,
        note: f.note,
        valuation: profile && Featured.latest_valuation(profile)
      }
    end)
    |> Enum.reject(&is_nil(&1.profile))
  end

  defp valuation_label(nil), do: "temporary estimate available"

  defp valuation_label(%{generated_at: %DateTime{} = at}) do
    "updated " <> Calendar.strftime(at, "%d %b %Y")
  end

  defp valuation_label(_), do: "temporary estimate available"

  # ---------------------------------------------------------------- render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="valuation" shell={:page}>
      <div class="disc-wrap val-hub">
        <div class="row between" style="flex-wrap:wrap;gap:12px">
          <div>
            <.hlabel icon="chart" tag="h1" class="disc-title">Developer valuation</.hlabel>
          </div>
          <div class="val-hub-actions">
            <.link navigate={~p"/developer-valuation"} class="val-hub-action" id="hub-my-valuation">
              <.ico name="chart" class="icon" />
              <span>
                <span class="semi">Developer valuation</span>
                <span class="t-xs muted">
                  {if @signed_in, do: "Your own valuation", else: "Log in to open yours"}
                </span>
              </span>
            </.link>
            <.link navigate={~p"/developer-valuation/compare"} class="val-hub-action" id="hub-compare">
              <.ico name="layers" class="icon" />
              <span>
                <span class="semi">Compare developers</span>
                <span class="t-xs muted">
                  {if @signed_in, do: "Side by side", else: "Log in to compare"}
                </span>
              </span>
            </.link>
          </div>
        </div>

        <section class="card disc-panel val-hub-hero" id="hub-value">
          <div class="rail-head">
            <.hlabel icon="sparkles">Value a developer</.hlabel>
          </div>
          <.form
            for={@form}
            id="hub-value-form"
            phx-change="suggest"
            phx-submit="value"
            class="val-hub-form"
            aria-busy={to_string(@loading)}
          >
            <div class="val-hub-input">
              <.ico name="search" class="icon" />
              <.input
                field={@form[:username]}
                type="text"
                placeholder="username, @username or github.com/username"
                autocomplete="off"
                phx-debounce="250"
                aria-label="GitHub username"
              />
            </div>
            <button type="submit" class="btn btn-primary" disabled={@loading} id="hub-value-btn">
              <%= if @loading do %>
                <span class="spinner"></span> Valuing…
              <% else %>
                <.ico name="sparkles" class="icon-14" /> Value
              <% end %>
            </button>
          </.form>

          <div
            :if={@loading}
            class="loader-row val-hub-loading"
            id="hub-loading"
            role="status"
            aria-live="polite"
          >
            <span class="spinner"></span>Valuing @{@loading_username}… This can take a few seconds.
          </div>

          <div :if={@suggestions != []} class="val-suggest" id="hub-suggestions" role="listbox">
            <button
              :for={s <- @suggestions}
              type="button"
              class="val-suggest-item"
              role="option"
              phx-click="pick"
              phx-value-u={s.username}
              disabled={@loading}
            >
              <.av :if={s.user} user={s.user} size="av-sm" />
              <.pj_av :if={!s.user} name={s.name || s.username} class="av av-sm" />
              <span class="val-suggest-text">
                <span class="semi">{s.name || s.username}</span>
                <span class="t-xs muted">@{s.username} · {s.source}</span>
              </span>
              <.ico name="arrow" class="icon-14 val-suggest-go" />
            </button>
          </div>

          <div :if={@error} class="disc-alert" id="hub-error" role="alert">
            <.ico name="info" class="icon-14" /> {@error}
          </div>
        </section>

        <%= if @result do %>
          <section class="val-hub-result" id="hub-result">
            <div class="row between" style="flex-wrap:wrap;gap:10px;margin-top:18px">
              <div>
                <div class="path-mono">valuation / @{@result.username}</div>
                <.hlabel icon="chart" tag="h2" class="disc-title">
                  Temporary estimate for @{@result.username}
                </.hlabel>
              </div>
              <div class="row gap6" style="flex-wrap:wrap;align-items:center">
                <span class="tag tag-early">Temporary estimate</span>
                <.link
                  navigate={~p"/u/#{@result.username}/valuation"}
                  class="btn btn-soft"
                  style="height:30px"
                  id="hub-full-valuation"
                >
                  <.ico name="user" class="icon-14" /> Full profile valuation
                </.link>
              </div>
            </div>

            <ValuationReport.summary r={@result.report} />

            <%= if @result.premium do %>
              <ValuationFullReport.report r={@result.report} />
              <ValuationReport.technical_evidence r={@result.report} />
              <ValuationReport.portfolio_review r={@result.report} />
              <ValuationReport.market_comparison r={@result.report} />
              <ValuationReport.growth_plan r={@result.report} />
            <% else %>
              <section class="card disc-panel val-section">
                <div class="rail-head">
                  <.hlabel icon="layers">Key public signals</.hlabel>
                  <span class="tag">Temporary estimate</span>
                </div>
                <div class="val-cats">
                  <div :for={{_key, c} <- @result.categories} class="val-cat">
                    <div class="row between">
                      <span class="semi t-sm">{c["label"]}</span>
                      <span class="mono t-sm">{c["score"]}/100</span>
                    </div>
                    <div class="val-bar"><span style={"width:#{c["score"]}%"}></span></div>
                  </div>
                </div>
                <div :if={@result.repos != []} style="margin-top:12px">
                  <.hlabel icon="package">Strongest repositories</.hlabel>
                  <ul class="val-list">
                    <li :for={repo <- @result.repos}>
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
                <div :if={@result.gaps != []} style="margin-top:12px">
                  <.hlabel icon="target">Improvement suggestions</.hlabel>
                  <ul class="val-list">
                    <li :for={g <- @result.gaps}>{g}</li>
                  </ul>
                </div>
              </section>
            <% end %>

            <section class="card disc-panel val-section">
              <div class="rail-head">
                <.hlabel icon="list">Limitations</.hlabel>
              </div>
              <ul class="val-list">
                <li :for={l <- @result.report["limitations"] || []}>{l}</li>
              </ul>
              <p class="t-xs muted" style="margin-top:8px">
                This temporary estimate is not saved. Only @{@result.username} can generate and save their own valuation from their account.
              </p>
            </section>
          </section>
        <% end %>

        <div :if={@featured != []} id="hub-featured">
          <div class="sortbar" style="margin-top:24px">
            <.hlabel icon="star">Featured valuations</.hlabel>
            <span class="mono muted">selected developers</span>
          </div>
          <div class="val-feat-grid">
            <article :for={c <- @featured} class="val-feat-card" id={"feat-#{c.id}"}>
              <div class="val-feat-head">
                <.pj_av name={c.profile.name || c.profile.login} class="av av-md" />
                <div style="min-width:0">
                  <div class="semi">{c.profile.name || c.profile.login}</div>
                  <div class="t-xs muted mono">@{c.profile.login}</div>
                </div>
              </div>

              <p :if={c.note not in [nil, ""]} class="t-xs muted val-feat-note">{c.note}</p>

              <%= if c.valuation do %>
                <div class="val-feat-metrics">
                  <div>
                    <div class="t-xs muted">Market range (monthly)</div>
                    <div class="val-feat-range">
                      <%= if c.valuation.compensation_min && c.valuation.compensation_max do %>
                        {short_money(c.valuation.compensation_min)}–{short_money(c.valuation.compensation_max)}
                        <span class="val-cur">{c.valuation.currency}</span>
                      <% else %>
                        Not available
                      <% end %>
                    </div>
                  </div>
                  <div class="val-feat-score">
                    <div class="n">{c.valuation.evidence_index || "—"}<span class="t-xs muted">/100</span></div>
                    <div class="t-xs muted">Evidence</div>
                  </div>
                </div>
                <div class="row gap6 wrap" style="margin-top:8px">
                  <span class="chip">{DeveloperValuation.label("roles", c.valuation.selected_role)}</span>
                  <span class="chip">{DeveloperValuation.label("seniorities", c.valuation.seniority)}</span>
                </div>
              <% else %>
                <div class="val-feat-empty t-xs muted">
                  No saved valuation yet. Open the profile to get a temporary estimate.
                </div>
              <% end %>

              <div class="val-feat-foot">
                <span class="t-xs muted mono">{valuation_label(c.valuation)}</span>
                <.link
                  navigate={~p"/u/#{c.profile.login}/valuation"}
                  class="btn btn-soft"
                  style="height:30px"
                >
                  View <.ico name="arrow" class="icon-14" />
                </.link>
              </div>
            </article>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
