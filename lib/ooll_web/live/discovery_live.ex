defmodule OollWeb.DiscoveryLive do
  @moduledoc """
  Admin: Developer Discovery. Overview, manual URL import with preview,
  repository-derived search with candidate selection, profile detail, activity
  pipeline and tunable settings.
  """
  use OollWeb, :live_view

  alias Ooll.GitHub.{Activity, Discovery, Policy, Settings}
  alias OollWeb.LiveHooks

  @sections ~w(overview import search profiles activity settings profile)

  @default_filters %{
    "q" => "",
    "language" => "",
    "topic" => "",
    "min_stars" => "",
    "pushed_after" => "",
    "page" => "1"
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Developer discovery")
     |> assign(defaults())}
  end

  defp defaults do
    [
      section: "overview",
      q: "",
      state_filter: "",
      url: "",
      preview: nil,
      preview_error: nil,
      stats: Discovery.stats(),
      activity_counts: Activity.counts(),
      suppressed_repos: Discovery.suppressed_repo_names(),
      runs: [],
      recent_published: [],
      profiles: [],
      conflicts: %{},
      events: [],
      detail: nil,
      settings: Settings.all(),
      filters: @default_filters,
      search_meta: nil,
      search_error: nil,
      searching: false,
      candidates: nil,
      selected: MapSet.new()
    ]
  end

  @impl true
  def handle_params(params, _url, socket) do
    section = if params["section"] in @sections, do: params["section"], else: "overview"

    socket =
      socket
      |> assign(
        section: section,
        q: params["q"] || "",
        state_filter: params["state"] || ""
      )
      |> load(params)

    {:noreply, socket}
  end

  defp load(socket, params \\ %{}) do
    a = socket.assigns

    socket =
      socket
      |> assign(
        stats: Discovery.stats(),
        activity_counts: Activity.counts(),
        suppressed_repos: Discovery.suppressed_repo_names()
      )

    case a.section do
      "overview" ->
        assign(socket,
          runs: Discovery.list_import_runs(10),
          recent_published: Activity.recent_published(5),
          settings: Settings.all()
        )

      "profiles" ->
        profiles = Discovery.list_profiles(a.q, state: a.state_filter, limit: 60)

        assign(socket,
          profiles: profiles,
          conflicts: Discovery.conflict_usernames(profiles)
        )

      "activity" ->
        assign(socket, events: Discovery.recent_activities(60))

      "settings" ->
        assign(socket, settings: Settings.all())

      "profile" ->
        id = params["id"] || (a.detail && a.detail.profile.id)
        assign(socket, detail: id && Discovery.profile_detail(id))

      _ ->
        socket
    end
  end

  # ---------------------------------------------------------------- events: import

  @impl true
  def handle_event("url", %{"url" => url}, socket), do: {:noreply, assign(socket, url: url)}

  def handle_event("preview", params, socket) do
    url = params["url"] || socket.assigns.url

    case Discovery.preview(url) do
      {:ok, preview} ->
        {:noreply, assign(socket, url: url, preview: preview, preview_error: nil)}

      {:error, reason} ->
        {:noreply, assign(socket, url: url, preview: nil, preview_error: github_error(reason))}
    end
  end

  def handle_event("import", params, socket) do
    url = params["url"] || socket.assigns.url

    case Ooll.GitHub.URL.parse(url) do
      {:ok, _parsed} ->
        Ooll.Workers.GitHubImport.enqueue(url)

        {:noreply,
         socket
         |> assign(url: url, preview: nil, preview_error: nil)
         |> put_flash(:info, "Import queued. Refresh in a moment.")}

      {:error, _} ->
        {:noreply,
         assign(socket,
           url: url,
           preview: nil,
           preview_error: "Enter a valid GitHub profile, repository or organisation URL."
         )}
    end
  end

  # ---------------------------------------------------------------- events: profiles

  def handle_event("profile_filter", params, socket) do
    q = params["q"] || ""
    state = params["state"] || ""
    query = URI.encode_query(%{"section" => "profiles", "q" => q, "state" => state})
    {:noreply, push_patch(socket, to: ~p"/admin/developer-discovery?#{query}", replace: true)}
  end

  def handle_event("sync_profile", %{"id" => id}, socket) do
    Ooll.Workers.GitHubProfileSync.enqueue(id)
    {:noreply, socket |> put_flash(:info, "Profile sync queued.") |> load()}
  end

  def handle_event("sync_activity", %{"id" => id}, socket) do
    Ooll.Workers.GitHubActivitySync.enqueue(id)
    {:noreply, socket |> put_flash(:info, "Activity sync queued.") |> load()}
  end

  def handle_event("suppress", %{"id" => id}, socket) do
    admin = LiveHooks.current_user(socket)

    case Discovery.get_profile(id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Profile not found.")}

      profile ->
        if profile.suppressed_at,
          do: Discovery.unsuppress(profile),
          else: Discovery.suppress(profile, admin, "admin")

        {:noreply, socket |> put_flash(:info, "Profile updated.") |> load()}
    end
  end

  def handle_event("toggle_automation", %{"id" => id}, socket) do
    case Discovery.get_profile(id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Profile not found.")}

      profile ->
        {:ok, updated} = Discovery.set_automation(profile, !profile.automation_enabled)

        {:noreply,
         socket
         |> put_flash(
           :info,
           if(updated.automation_enabled, do: "Automated posts are on.", else: "Automated posts are off.")
         )
         |> load()}
    end
  end

  def handle_event("suppress_repo", %{"id" => id}, socket) do
    admin = LiveHooks.current_user(socket)

    case Discovery.get_repository(id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Repository not found.")}

      repo ->
        if Discovery.repository_suppressed?(repo),
          do: Discovery.unsuppress_repository(repo),
          else: Discovery.suppress_repository(repo, admin, "admin")

        {:noreply, socket |> put_flash(:info, "Repository updated.") |> load()}
    end
  end

  def handle_event("publish_now", _params, socket) do
    Ooll.Workers.GitHubPublish.enqueue()
    {:noreply, socket |> put_flash(:info, "Publishing sweep queued.") |> load()}
  end

  # ---------------------------------------------------------------- events: search

  def handle_event("filter_change", %{"filters" => f}, socket) do
    {:noreply, assign(socket, filters: Map.merge(@default_filters, Map.put(f, "page", "1")))}
  end

  def handle_event("run_search", %{"filters" => f}, socket) do
    filters = Map.merge(@default_filters, Map.put(f, "page", "1"))
    {:noreply, start_search(socket, filters)}
  end

  def handle_event("search_page", %{"page" => page}, socket) do
    filters = Map.put(socket.assigns.filters, "page", to_string(page))
    {:noreply, start_search(socket, filters)}
  end

  def handle_event("select", params, socket) do
    ids = params["ids"] || []
    selected = MapSet.new(Enum.map(ids, &to_int/1))

    {:noreply, assign(socket, selected: selected)}
  end

  def handle_event("select_all", _params, socket) do
    candidates = socket.assigns.candidates || []
    all = candidates |> Enum.reject(& &1.suppressed?) |> Enum.map(& &1.github_user_id) |> MapSet.new()

    selected = if MapSet.equal?(all, socket.assigns.selected), do: MapSet.new(), else: all
    {:noreply, assign(socket, selected: selected)}
  end

  def handle_event("import_selected", _params, socket) do
    chosen =
      (socket.assigns.candidates || [])
      |> Enum.filter(&MapSet.member?(socket.assigns.selected, &1.github_user_id))

    import_candidates(socket, chosen)
  end

  def handle_event("import_candidate", %{"id" => id}, socket) do
    chosen =
      (socket.assigns.candidates || [])
      |> Enum.filter(&(&1.github_user_id == to_int(id)))

    import_candidates(socket, chosen)
  end

  defp import_candidates(socket, []), do: {:noreply, put_flash(socket, :error, "Select at least one candidate.")}

  defp import_candidates(socket, chosen) do
    admin = LiveHooks.current_user(socket)

    case Discovery.bulk_import(chosen, admin,
           limit: Policy.per_run_limit(),
           filters: socket.assigns.filters,
           input_type: "search"
         ) do
      {:ok, run} ->
        c = run.counters || %{}

        {:noreply,
         socket
         |> assign(selected: MapSet.new(), runs: Discovery.list_import_runs(10))
         |> put_flash(
           :info,
           "#{c["queued"] || 0} import(s) queued. #{c["skipped_duplicate"] || 0} already imported, #{c["skipped_suppressed"] || 0} suppressed."
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not queue the import. Try again.")}
    end
  end

  defp start_search(socket, filters) do
    socket
    |> assign(
      filters: filters,
      searching: true,
      search_error: nil,
      candidates: nil,
      search_meta: nil,
      selected: MapSet.new()
    )
    |> start_async(:search, fn -> Discovery.search_candidates(filters) end)
  end

  @impl true
  def handle_async(:search, {:ok, {:ok, result}}, socket) do
    {:noreply,
     assign(socket,
       candidates: result.candidates,
       search_meta: Map.delete(result, :candidates),
       searching: false,
       search_error: nil
     )}
  end

  def handle_async(:search, {:ok, {:error, reason}}, socket) do
    {:noreply, assign(socket, searching: false, search_error: github_error(reason))}
  end

  def handle_async(:search, {:exit, _reason}, socket) do
    {:noreply, assign(socket, searching: false, search_error: "Search failed. Try again.")}
  end

  # ---------------------------------------------------------------- events: settings

  def handle_event("run_discovery_now", _params, socket) do
    admin = LiveHooks.current_user(socket)
    s = socket.assigns.settings
    today = Date.utc_today() |> Date.add(-30) |> Date.to_iso8601()

    filters = %{
      "q" => to_string(s["discovery_query"] || ""),
      "language" => to_string(s["discovery_language"] || ""),
      "topic" => to_string(s["discovery_topic"] || ""),
      "min_stars" => "10",
      "pushed_after" => today
    }

    Ooll.Workers.GitHubDiscovery.enqueue(filters,
      limit: Policy.per_run_limit(),
      admin_id: admin && admin.id,
      input_type: "manual"
    )

    {:noreply, put_flash(socket, :info, "Scheduled discovery run queued.")}
  end

  def handle_event("save_settings", params, socket) do
    s = params["settings"] || %{}
    allowed = params["allowed"] || []

    attrs = %{
      "discovery_enabled" => s["discovery_enabled"] == "true",
      "activity_sync_enabled" => s["activity_sync_enabled"] == "true",
      "auto_publish_enabled" => s["auto_publish_enabled"] == "true",
      "discovery_schedule" => if(s["discovery_schedule"] in ~w(daily weekly off), do: s["discovery_schedule"], else: "daily"),
      "discovery_language" => Policy.sanitize(s["discovery_language"], 60),
      "discovery_topic" => Policy.sanitize(s["discovery_topic"], 60),
      "discovery_query" => Policy.sanitize(s["discovery_query"], 120),
      "per_run_limit" => clamp_int(s["per_run_limit"], 1, 100, 25),
      "profile_sync_days" => clamp_int(s["profile_sync_days"], 1, 90, 14),
      "activity_lookback_hours" => clamp_int(s["activity_lookback_hours"], 1, 720, 72),
      "posts_per_profile_per_day" => clamp_int(s["posts_per_profile_per_day"], 0, 50, 3),
      "global_posts_per_day" => clamp_int(s["global_posts_per_day"], 0, 500, 50),
      "retention_days" => clamp_int(s["retention_days"], 7, 3650, 90),
      "allowed_event_types" => Enum.filter(allowed, &(&1 in Activity.event_types()))
    }

    case Settings.put_many(attrs) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(settings: Settings.all())
         |> put_flash(:info, "Settings saved.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not save settings.")}
    end
  end

  # ---------------------------------------------------------------- helpers

  defp github_error(:disabled), do: "GitHub discovery is disabled."
  defp github_error(:not_found), do: "That GitHub account, organisation or repository was not found."
  defp github_error(:organization), do: "This is an organisation. It is not imported as an individual developer."
  defp github_error({:rate_limited, _}), do: "GitHub rate limit reached. Try again later."
  defp github_error(:unsupported_host), do: "Only github.com links are supported."
  defp github_error(:empty), do: "That organisation has no public members to import."

  defp github_error(reason)
       when reason in [:invalid_input, :invalid_url, :empty, :unsupported_url],
       do: "Enter a valid GitHub profile, repository or organisation URL."

  defp github_error(_), do: "Could not load that GitHub data. Try again."

  defp to_int(v) when is_integer(v), do: v

  defp to_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, _} -> n
      _ -> 0
    end
  end

  defp to_int(_), do: 0

  defp clamp_int(v, min, max, default) do
    case to_int(v) do
      n when n >= min and n <= max -> n
      _ -> default
    end
  end

  defp role_label("owner"), do: "repository owner"
  defp role_label("profile"), do: "GitHub account"
  defp role_label(_), do: "contributor"

  defp event_label("release"), do: "Release"
  defp event_label("new_repository"), do: "New repo"
  defp event_label("pushed"), do: "Push"
  defp event_label(other), do: to_string(other)

  defp status_tag("published"), do: "tag tag-live"
  defp status_tag("pending"), do: "tag tag-feat"
  defp status_tag(_), do: "tag tag-early"

  defp reason_label(nil), do: ""

  defp reason_label(reason) do
    reason |> to_string() |> String.replace("_", " ")
  end

  defp counters_text(c) when is_map(c) do
    queued = c["queued"] || 0
    dup = c["skipped_duplicate"] || 0
    sup = c["skipped_suppressed"] || 0
    "#{queued} queued · #{dup} duplicate · #{sup} suppressed"
  end

  defp counters_text(_), do: "—"

  defp filter_summary(q) when is_map(q) do
    f = q["filters"] || %{}

    [f["q"], f["language"], f["topic"], f["min_stars"], f["pushed_after"]]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> "all active repos"
      parts -> Enum.join(parts, " · ")
    end
  end

  defp filter_summary(_), do: ""

  defp via_label("manual"), do: "manual import"
  defp via_label("search"), do: "search discovery"
  defp via_label("scheduled"), do: "scheduled discovery"
  defp via_label("org:" <> org), do: "org @" <> org
  defp via_label(v) when is_binary(v), do: v
  defp via_label(_), do: "manual import"

  defp page_of(filters), do: max(to_int(filters["page"] || "1"), 1)

  # ---------------------------------------------------------------- render

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="admin" shell={:page}>
      <div class="disc-wrap">
        <div class="disc-top row between" style="flex-wrap:wrap;gap:10px">
          <div>
            <.link navigate={~p"/admin"} class="t-xs muted row gap6" style="align-items:center">
              <.ico name="back" class="icon-12" /> Admin
            </.link>
            <.hlabel icon="gh" tag="h1" class="disc-title">Developer discovery</.hlabel>
            <p class="t-sm muted" style="margin-top:2px">
              Search, import and publish public GitHub work as clearly labelled unclaimed profiles.
            </p>
          </div>
          <div class="row gap6" style="flex-wrap:wrap;align-items:center">
            <span class={["tag", @settings["discovery_enabled"] && "tag-live"]}>
              discovery {if @settings["discovery_enabled"], do: "on", else: "off"}
            </span>
            <span class={["tag", @settings["activity_sync_enabled"] && "tag-live"]}>
              activity sync {if @settings["activity_sync_enabled"], do: "on", else: "off"}
            </span>
            <span class={["tag", @settings["auto_publish_enabled"] && "tag-live"]}>
              publishing {if @settings["auto_publish_enabled"], do: "on", else: "off"}
            </span>
            <button type="button" class="btn btn-soft" phx-click="run_discovery_now">
              <.ico name="sparkles" class="icon-14" /> Run discovery now
            </button>
          </div>
        </div>

        <div class="tabs disc-tabs" role="tablist">
          <.link
            :for={
              {t, i, l} <- [
                {"overview", "chart", "Overview"},
                {"import", "plus", "Import"},
                {"search", "search", "Search"},
                {"profiles", "users", "Profiles"},
                {"activity", "activity", "Activity"},
                {"settings", "settings", "Settings"}
              ]
            }
            patch={~p"/admin/developer-discovery?section=#{t}"}
            class={["tab", @section == t && "active"]}
            role="tab"
          >
            <.ico name={i} class="icon-14" /> {l}
          </.link>
        </div>

        <%= case @section do %>
          <% "overview" -> %>
            <%= render_overview(assigns) %>
          <% "import" -> %>
            <%= render_import(assigns) %>
          <% "search" -> %>
            <%= render_search(assigns) %>
          <% "profiles" -> %>
            <%= render_profiles(assigns) %>
          <% "activity" -> %>
            <%= render_activity(assigns) %>
          <% "settings" -> %>
            <%= render_settings(assigns) %>
          <% "profile" -> %>
            <%= render_detail(assigns) %>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  # ---------------------------------------------------------------- overview

  defp render_overview(assigns) do
    ~H"""
    <div class="disc-stats">
      <div class="disc-stat disc-stat-main">
        <div class="n">{num(@stats.total)}</div><div class="l">Discovered profiles</div>
      </div>
      <div class="disc-stat">
        <div class="n">{num(@stats.unclaimed)}</div>
        <div class="l"><span class="vb-dot vb-dot-unclaimed">!</span> Unclaimed</div>
      </div>
      <div class="disc-stat">
        <div class="n">{num(@stats.claimed)}</div>
        <div class="l"><.ico name="check" class="icon-12" /> Claimed</div>
      </div>
      <div class="disc-stat">
        <div class="n">{num(@stats.suppressed)}</div><div class="l">Suppressed</div>
      </div>
      <div class="disc-stat">
        <div class="n">{num(@stats.sync_failed)}</div><div class="l">Sync failed</div>
      </div>
      <div class="disc-stat">
        <div class="n">{num(@stats.active)}</div><div class="l">Active (7 days)</div>
      </div>
    </div>

    <div class="disc-cols">
      <section class="card disc-panel">
        <div class="rail-head">
          <.hlabel icon="activity">Activity pipeline</.hlabel>
          <button type="button" class="btn btn-ghost" style="height:26px" phx-click="publish_now">
            Publish pending
          </button>
        </div>
        <div class="row gap8" style="flex-wrap:wrap;margin:10px 0">
          <span class="tag tag-live">published {@activity_counts.published}</span>
          <span class="tag tag-feat">pending {@activity_counts.pending}</span>
          <span class="tag tag-early">ignored {@activity_counts.ignored}</span>
        </div>
        <div class="disc-list">
          <div :for={a <- @recent_published} class="disc-row">
            <div class="grow" style="min-width:0">
              <div class="semi t-sm" style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap">{a.title}</div>
              <div class="t-xs muted">
                <a href={~p"/u/#{a.profile.login}"}><.ico name="gh" class="icon-12" /> @{a.profile.login}</a>
                · {ago(a.published_at)}
              </div>
            </div>
            <span class="tag">{event_label(a.event_type)}</span>
          </div>
          <p :if={@recent_published == []} class="t-sm muted" style="padding:8px 0">
            No automated posts yet. Activity sync and publishing create them.
          </p>
        </div>
      </section>

      <section class="card disc-panel">
        <div class="rail-head">
          <.hlabel icon="history">Recent import runs</.hlabel>
        </div>
        <div class="disc-list">
          <div :for={r <- @runs} class="disc-row">
            <div class="grow" style="min-width:0">
              <div class="semi t-sm">{r.input_type} run · {ago(r.inserted_at)}</div>
              <div class="t-xs muted clamp-2">{filter_summary(r.query)}</div>
            </div>
            <span class="tag">{counters_text(r.counters)}</span>
          </div>
          <p :if={@runs == []} class="t-sm muted" style="padding:8px 0">
            No discovery runs yet. Use Search or "Run discovery now".
          </p>
        </div>
      </section>
    </div>

    <div class="disc-quick">
      <.link patch={~p"/admin/developer-discovery?section=import"} class="card disc-quick-card">
        <.ico name="plus" class="icon-18" />
        <div><div class="semi">Import a URL</div><div class="t-xs muted">Paste a GitHub profile, repo or organisation link.</div></div>
      </.link>
      <.link patch={~p"/admin/developer-discovery?section=search"} class="card disc-quick-card">
        <.ico name="search" class="icon-18" />
        <div><div class="semi">Search developers</div><div class="t-xs muted">Find candidates by language, topic, stars and date.</div></div>
      </.link>
      <.link patch={~p"/admin/developer-discovery?section=settings"} class="card disc-quick-card">
        <.ico name="settings" class="icon-18" />
        <div><div class="semi">Settings and switches</div><div class="t-xs muted">Schedule, limits, event types, caps and retention.</div></div>
      </.link>
    </div>
    """
  end

  # ---------------------------------------------------------------- import

  defp render_import(assigns) do
    ~H"""
    <section class="card disc-panel">
      <div class="rail-head">
        <.hlabel icon="gh">Import GitHub profile, repository or organisation</.hlabel>
      </div>
      <form id="disc-import-form" phx-change="url" phx-submit="import" class="disc-import-row">
        <input
          type="text"
          name="url"
          value={@url}
          placeholder="https://github.com/username  ·  https://github.com/owner/repo  ·  https://github.com/org"
          aria-label="GitHub URL"
          phx-debounce="200"
        />
        <button type="button" class="btn btn-ghost" phx-click="preview" phx-value-url={@url}>
          <.ico name="eye" class="icon-14" /> Preview
        </button>
        <button type="submit" class="btn btn-primary"><.ico name="plus" class="icon-14" /> Import</button>
      </form>
      <p class="t-xs muted" style="margin-top:8px">
        Import creates one unclaimed profile per GitHub numeric ID. Organisation links queue their public members, up to the per-run limit.
      </p>
      <div :if={@preview_error} class="disc-alert"><.ico name="info" class="icon-14" /> {@preview_error}</div>

      <div :if={@preview} class="disc-preview">
        <div class="row gap12" style="align-items:flex-start">
          <span class="av av-lg av-c0">
            <img :if={@preview.user.avatar_url} src={@preview.user.avatar_url} alt="" />
            <span :if={!@preview.user.avatar_url}>{String.first(@preview.user.login || "?")}</span>
          </span>
          <div class="grow" style="min-width:0">
            <div class="disc-name">
              {@preview.user.name || @preview.user.login}<.vb kind="unclaimed" />
            </div>
            <div class="t-sm muted">@{@preview.user.login} · GitHub ID {@preview.user.github_user_id}</div>
            <p :if={@preview.user.bio} class="t-sm fg2 mt4">{@preview.user.bio}</p>
            <div class="row gap6 mt6" style="flex-wrap:wrap">
              <span :if={@preview.organization?} class="tag tag-watch">organisation</span>
              <span :if={!@preview.organization?} class="tag">{@preview.user.public_repos} public repos</span>
              <a class="t-xs" href={@preview.user.html_url} target="_blank" rel="noopener noreferrer">
                {@preview.user.html_url}
              </a>
            </div>
          </div>
        </div>

        <%= if @preview.organization? do %>
          <div class="disc-note">
            <b>Organisation.</b> Import queues its public members as unclaimed profiles, labelled as discovered via this organisation.
          </div>
          <div class="cand-topics" style="margin-top:8px">
            <span :for={m <- Enum.take(@preview.members, 16)} class="chip">@{m["login"]}</span>
            <span :if={@preview.members == []} class="t-sm muted">No public members found.</span>
          </div>
        <% else %>
          <div class="proj-list" style="padding:0;gap:8px;margin-top:12px">
            <article :for={r <- Enum.take(@preview.repos, 6)} class="card mini-proj" style="box-shadow:none">
              <div class="row between">
                <b class="t-sm">{r["name"]}</b>
                <span :if={r["language"]} class="tag">{r["language"]}</span>
              </div>
              <p :if={r["description"]} class="t-xs fg2 mt4 clamp-2">{r["description"]}</p>
              <div class="t-xs muted" style="margin-top:4px">★ {r["stargazers_count"] || 0}</div>
            </article>
          </div>
          <p :if={@preview.repos == []} class="t-sm muted" style="margin-top:10px">No public repositories.</p>
        <% end %>
      </div>
    </section>
    """
  end

  # ---------------------------------------------------------------- search

  defp render_search(assigns) do
    ~H"""
    <section class="card disc-panel">
      <div class="rail-head">
        <.hlabel icon="search">Search developers from public repositories</.hlabel>
      </div>
      <form id="disc-search-form" phx-change="filter_change" phx-submit="run_search" class="disc-search-grid">
        <div class="field disc-f-wide">
          <label for="fq">Keywords</label>
          <input id="fq" type="text" name="filters[q]" value={@filters["q"]} placeholder="phoenix, elixir, fintech…" />
        </div>
        <div class="field">
          <label for="flang">Language</label>
          <input id="flang" type="text" name="filters[language]" value={@filters["language"]} placeholder="Elixir" />
        </div>
        <div class="field">
          <label for="ftopic">Topic</label>
          <input id="ftopic" type="text" name="filters[topic]" value={@filters["topic"]} placeholder="phoenix" />
        </div>
        <div class="field">
          <label for="fstars">Min stars</label>
          <input id="fstars" type="number" min="0" name="filters[min_stars]" value={@filters["min_stars"]} placeholder="10" />
        </div>
        <div class="field">
          <label for="fdate">Pushed after</label>
          <input id="fdate" type="date" name="filters[pushed_after]" value={@filters["pushed_after"]} />
        </div>
        <div class="field disc-f-btn">
          <button type="submit" class="btn btn-primary" phx-disable-with="Searching…">
            <.ico name="search" class="icon-14" /> Search GitHub
          </button>
        </div>
      </form>
      <p class="disc-note">
        <b>Repository-derived candidates.</b> Results come from public repository metadata: owners and public contributors of matched repositories. This is a candidate pool, not a complete people directory, and not proof of skill or identity.
      </p>

      <div :if={@search_error} class="disc-alert"><.ico name="info" class="icon-14" /> {@search_error}</div>

      <div :if={@searching} class="loader-row" style="margin:18px 0"><span class="spinner"></span>Searching GitHub…</div>

      <%= if @candidates && !@searching do %>
        <div class="disc-results-head">
          <div>
            <b>{num(@search_meta.total_count)}</b> repository-derived candidates
            <div class="t-xs muted mono">query: {@search_meta.query}</div>
          </div>
          <div class="row gap8" style="flex-wrap:wrap">
            <button type="button" class="btn btn-ghost" phx-click="select_all">
              {if MapSet.size(@selected) == 0, do: "Select all", else: "Clear selection"}
            </button>
            <button
              type="button"
              class="btn btn-primary"
              phx-click="import_selected"
              disabled={MapSet.size(@selected) == 0}
              phx-disable-with="Queueing…"
            >
              <.ico name="plus" class="icon-14" /> Import selected ({MapSet.size(@selected)})
            </button>
          </div>
        </div>

        <form id="cand-form" phx-change="select">
          <div class="cand-grid">
            <article :for={c <- @candidates} class={["cand-card", c.suppressed? && "cand-off"]}>
              <div class="cand-head">
                <label class="cand-check">
                  <input
                    type="checkbox"
                    name="ids[]"
                    value={c.github_user_id}
                    checked={MapSet.member?(@selected, c.github_user_id)}
                    disabled={c.suppressed?}
                  />
                </label>
                <span class="av av-md av-c0">
                  <img :if={c.avatar_url} src={c.avatar_url} alt="" loading="lazy" />
                  <span :if={!c.avatar_url}>{String.first(c.login || "?")}</span>
                </span>
                <div class="grow" style="min-width:0">
                  <div class="disc-name">
                    <a href={c.html_url} target="_blank" rel="noopener noreferrer">@{c.login}</a><.vb :if={!c.existing_profile_id && !c.suppressed?} kind="unclaimed" />
                  </div>
                  <div class="t-xs muted">
                    {role_label(c.role)} · ★ {num(c.stars_count)}
                  </div>
                </div>
              </div>

              <div class="row gap6 mt6" style="flex-wrap:wrap">
                <span :if={c.suppressed?} class="tag tag-trend">suppressed</span>
                <span :if={c.existing_profile_id} class="tag tag-live">already imported</span>
                <span :if={c.existing_ooll_user} class="tag tag-open">Ooll @{c.existing_ooll_user}</span>
                <span :for={l <- Enum.take(c.languages, 2)} class="chip">{l}</span>
                <span :for={t <- Enum.take(c.topics, 3)} class="chip">#{t}</span>
              </div>

              <div class="cand-foot">
                <a class="t-xs" href={c.source_url} target="_blank" rel="noopener noreferrer">
                  <.ico name="package" class="icon-12" /> {c.source_repo}
                </a>
                <div class="row gap6">
                  <.link
                    :if={c.existing_profile_id}
                    patch={~p"/admin/developer-discovery?section=profile&id=#{c.existing_profile_id}"}
                    class="btn btn-ghost"
                    style="height:26px"
                  >Open</.link>
                  <button
                    :if={!c.existing_profile_id && !c.suppressed?}
                    type="button"
                    class="btn btn-soft"
                    style="height:26px"
                    phx-click="import_candidate"
                    phx-value-id={c.github_user_id}
                  >Import</button>
                </div>
              </div>
            </article>
          </div>
        </form>

        <p :if={@candidates == []} class="empty">
          No candidates matched. Try a broader language, topic or fewer keywords.
        </p>

        <div class="row between" style="margin-top:14px">
          <button
            :if={page_of(@filters) > 1}
            type="button"
            class="btn btn-ghost"
            phx-click="search_page"
            phx-value-page={page_of(@filters) - 1}
          ><.ico name="back" class="icon-14" /> Previous page</button>
          <span class="t-xs muted">Page {page_of(@filters)}</span>
          <button
            :if={@search_meta.has_more}
            type="button"
            class="btn btn-ghost"
            phx-click="search_page"
            phx-value-page={page_of(@filters) + 1}
          >Next page <.ico name="arrow" class="icon-14" /></button>
        </div>
      <% end %>
    </section>
    """
  end

  # ---------------------------------------------------------------- profiles

  defp render_profiles(assigns) do
    ~H"""
    <section class="card disc-panel">
      <div class="rail-head">
        <.hlabel icon="users">Discovered profiles</.hlabel>
        <span class="mono muted t-xs">{length(@profiles)} shown</span>
      </div>
      <form id="profile-filter-form" phx-change="profile_filter" class="disc-filter-row">
        <div class="search" style="flex:1;min-width:200px">
          <.ico name="search" class="icon-14" />
          <input type="search" name="q" value={@q} placeholder="Search by name or login…" phx-debounce="300" />
        </div>
        <select name="state" class="select" style="max-width:190px">
          <option value="" selected={@state_filter == ""}>All states</option>
          <option value="unclaimed" selected={@state_filter == "unclaimed"}>Unclaimed</option>
          <option value="claimed" selected={@state_filter == "claimed"}>Claimed</option>
          <option value="suppressed" selected={@state_filter == "suppressed"}>Suppressed</option>
          <option value="failed" selected={@state_filter == "failed"}>Sync failed</option>
        </select>
      </form>

      <div class="table-wrap">
        <table class="table disc-table">
          <thead>
            <tr><th>Profile</th><th>State</th><th>Source</th><th>Repos</th><th>Synced</th><th></th></tr>
          </thead>
          <tbody>
            <tr :for={p <- @profiles}>
              <td>
                <.link patch={~p"/admin/developer-discovery?section=profile&id=#{p.id}"} class="row gap8" style="align-items:center">
                  <span class="av av-sm av-c0">
                    <img :if={p.avatar_url} src={p.avatar_url} alt="" loading="lazy" />
                    <span :if={!p.avatar_url}>{String.first(p.login || "?")}</span>
                  </span>
                  <span>
                    <span class="semi">{p.name || p.login}<.vb kind={github_badge(p)} /></span>
                    <span class="t-xs muted mono" style="display:block">@{p.login}</span>
                  </span>
                </.link>
              </td>
              <td>
                <span :if={p.suppressed_at} class="tag tag-trend">suppressed</span>
                <span :if={p.claimed_by_user_id && is_nil(p.suppressed_at)} class="tag tag-live">claimed</span>
                <span :if={is_nil(p.claimed_by_user_id) && is_nil(p.suppressed_at)} class="tag tag-early">unclaimed</span>
                <span :if={@conflicts[String.downcase(p.login || "")]} class="tag tag-trend">
                  username conflict: @{@conflicts[String.downcase(p.login || "")]}
                </span>
                <span :if={p.sync_status == "error"} class="tag tag-trend">sync failed</span>
              </td>
              <td class="t-xs">{via_label(p.discovered_via)}</td>
              <td class="mono">{p.public_repos}</td>
              <td class="mono t-xs">{p.last_synced_at && ago(p.last_synced_at)}</td>
              <td class="row gap6">
                <button type="button" class="btn btn-ghost" style="height:26px" phx-click="sync_profile" phx-value-id={p.id}>sync</button>
                <button
                  type="button"
                  class={if p.suppressed_at, do: "btn btn-ghost", else: "btn btn-danger"}
                  style="height:26px"
                  phx-click="suppress"
                  phx-value-id={p.id}
                >{if p.suppressed_at, do: "unsuppress", else: "suppress"}</button>
              </td>
            </tr>
          </tbody>
        </table>
        <p :if={@profiles == []} class="empty">No profiles found.</p>
      </div>
    </section>
    """
  end

  # ---------------------------------------------------------------- activity

  defp render_activity(assigns) do
    ~H"""
    <section class="card disc-panel">
      <div class="rail-head">
        <.hlabel icon="activity">Activity and automated posts</.hlabel>
        <button type="button" class="btn btn-soft" style="height:28px" phx-click="publish_now">
          <.ico name="sparkles" class="icon-14" /> Publish pending now
        </button>
      </div>
      <div class="row gap8" style="flex-wrap:wrap;margin:10px 0">
        <span class="tag tag-live">published {@activity_counts.published}</span>
        <span class="tag tag-feat">pending {@activity_counts.pending}</span>
        <span class="tag tag-early">ignored {@activity_counts.ignored}</span>
      </div>
      <div class="table-wrap">
        <table class="table disc-table">
          <thead>
            <tr><th>When</th><th>Profile</th><th>Event</th><th>Repository</th><th>Status</th><th>Post</th></tr>
          </thead>
          <tbody>
            <tr :for={a <- @events}>
              <td class="mono t-xs">{a.source_created_at && ago(a.source_created_at)}</td>
              <td>
                <.link :if={a.profile} patch={~p"/admin/developer-discovery?section=profile&id=#{a.profile.id}"} class="semi">@{a.profile.login}</.link>
              </td>
              <td><span class="tag">{event_label(a.event_type)}</span></td>
              <td>
                <span :if={a.repository} class="t-xs mono">{a.repository.full_name}</span>
                <span :if={a.repository && MapSet.member?(@suppressed_repos, a.repository.full_name)} class="tag tag-trend">suppressed</span>
              </td>
              <td>
                <span class={status_tag(a.publish_status)}>{a.publish_status}</span>
                <span :if={a.ignored_reason} class="t-xs muted">{reason_label(a.ignored_reason)}</span>
              </td>
              <td class="t-xs">
                <span :if={a.title} class="clamp-2">{a.title}</span>
                <a :if={a.source_url} href={a.source_url} target="_blank" rel="noopener noreferrer" class="semi">source ↗</a>
              </td>
            </tr>
          </tbody>
        </table>
        <p :if={@events == []} class="empty">
          No activity yet. Sync a profile's activity or run the scheduled jobs.
        </p>
      </div>
    </section>
    """
  end

  # ---------------------------------------------------------------- profile detail

  defp render_detail(%{detail: nil} = assigns) do
    ~H"""
    <section class="card disc-panel">
      <.link patch={~p"/admin/developer-discovery?section=profiles"} class="t-xs muted row gap6">
        <.ico name="back" class="icon-12" /> All profiles
      </.link>
      <p class="empty">Profile not found.</p>
    </section>
    """
  end

  defp render_detail(assigns) do
    assigns =
      assign(assigns,
        p: assigns.detail.profile,
        events: assigns.detail.activities
      )

    ~H"""
    <div class="row between" style="margin-bottom:10px">
      <.link patch={~p"/admin/developer-discovery?section=profiles"} class="t-xs muted row gap6">
        <.ico name="back" class="icon-12" /> All profiles
      </.link>
      <span class="mono t-xs muted">GitHub ID {@p.github_user_id}</span>
    </div>

    <section class="card disc-panel disc-profile-head">
      <div class="row gap12" style="align-items:flex-start;flex-wrap:wrap">
        <span class="av av-xl av-c0">
          <img :if={@p.avatar_url} src={@p.avatar_url} alt="" />
          <span :if={!@p.avatar_url}>{String.first(@p.login || "?")}</span>
        </span>
        <div class="grow" style="min-width:220px">
          <div class="disc-name" style="font-size:18px">
            {@p.name || @p.login}<.vb kind={github_badge(@p)} />
          </div>
          <div class="t-sm muted">
            @{@p.login}{if @p.location not in [nil, ""], do: " · #{@p.location}"}
          </div>
          <p :if={@p.bio not in [nil, ""]} class="t-sm fg2 mt4">{@p.bio}</p>
          <div class="row gap6 mt6" style="flex-wrap:wrap">
            <span :if={@p.suppressed_at} class="tag tag-trend">suppressed</span>
            <span :if={is_nil(@p.claimed_by_user_id) && is_nil(@p.suppressed_at)} class="tag tag-early">unclaimed</span>
            <span :if={@p.claimed_by_user_id} class="tag tag-live">claimed</span>
            <span :if={@p.sync_status == "error"} class="tag tag-trend">sync failed</span>
            <span class="tag">{via_label(@p.discovered_via)}</span>
            <span :if={@p.claimed_by} class="tag tag-open">Ooll @{@p.claimed_by.username}</span>
          </div>
          <div class="row gap8 mt6" style="flex-wrap:wrap">
            <a class="btn btn-soft" style="height:30px" href={@p.html_url} target="_blank" rel="noopener noreferrer">
              <.ico name="gh" class="icon-14" /> GitHub profile
            </a>
            <a :if={!@p.suppressed_at} class="btn btn-soft" style="height:30px" href={~p"/u/#{@p.login}"} target="_blank">
              <.ico name="eye" class="icon-14" /> Public profile
            </a>
            <button type="button" class="btn btn-ghost" style="height:30px" phx-click="sync_profile" phx-value-id={@p.id}>
              <.ico name="history" class="icon-14" /> Sync profile
            </button>
            <button type="button" class="btn btn-ghost" style="height:30px" phx-click="sync_activity" phx-value-id={@p.id}>
              <.ico name="activity" class="icon-14" /> Sync activity
            </button>
            <button
              :if={@p.claimed_by_user_id}
              type="button"
              class="btn btn-ghost"
              style="height:30px"
              phx-click="toggle_automation"
              phx-value-id={@p.id}
            >
              <.ico name="sparkles" class="icon-14" /> automated posts: {if @p.automation_enabled, do: "on", else: "off"}
            </button>
            <button
              type="button"
              class={if @p.suppressed_at, do: "btn btn-ghost", else: "btn btn-danger"}
              style="height:30px"
              phx-click="suppress"
              phx-value-id={@p.id}
            >
              {if @p.suppressed_at, do: "Unsuppress", else: "Suppress profile"}
            </button>
          </div>
        </div>
      </div>

      <div class="disc-stats disc-stats-sm" style="margin-top:14px">
        <div class="disc-stat">
          <div class="n">{num(@p.public_repos)}</div><div class="l">Public repos</div>
        </div>
        <div class="disc-stat">
          <div class="n">{length(@p.repositories)}</div><div class="l">Imported repos</div>
        </div>
        <div class="disc-stat">
          <div class="n">{Enum.count(@events, &(&1.publish_status == "published"))}</div>
          <div class="l">Posted events</div>
        </div>
        <div class="disc-stat">
          <div class="n">{Enum.count(@events, &(&1.publish_status == "pending"))}</div>
          <div class="l">Pending events</div>
        </div>
      </div>

      <p class="t-xs muted" style="margin-top:10px">
        Claiming proves control of the GitHub account. It does not add the verified check.
        Verified is a separate status.
      </p>
    </section>

    <div class="disc-cols">
      <section class="card disc-panel">
        <div class="rail-head">
          <.hlabel icon="package">Imported repositories</.hlabel>
          <span class="mono muted t-xs">{length(@p.repositories)}</span>
        </div>
        <div class="disc-list">
          <div :for={r <- @p.repositories} class="disc-row">
            <div class="grow" style="min-width:0">
              <a class="semi t-sm" href={r.html_url} target="_blank" rel="noopener noreferrer">{r.full_name}</a>
              <span :if={r.language} class="tag" style="margin-left:6px">{r.language}</span>
              <span :if={r.archived} class="tag" style="margin-left:4px">archived</span>
              <span :if={r.fork} class="tag" style="margin-left:4px">fork</span>
              <span :if={MapSet.member?(@suppressed_repos, r.full_name)} class="tag tag-trend" style="margin-left:4px">suppressed</span>
              <div :if={r.description} class="t-xs muted clamp-2">{r.description}</div>
              <div class="t-xs muted">★ {num(r.stars_count)} · pushed {r.pushed_at && ago(r.pushed_at)}</div>
            </div>
            <button
              type="button"
              class={if MapSet.member?(@suppressed_repos, r.full_name), do: "btn btn-ghost", else: "btn btn-danger"}
              style="height:26px"
              phx-click="suppress_repo"
              phx-value-id={r.id}
            >
              {if MapSet.member?(@suppressed_repos, r.full_name), do: "unsuppress", else: "suppress repo"}
            </button>
          </div>
          <p :if={@p.repositories == []} class="t-sm muted" style="padding:8px 0">No repositories imported.</p>
        </div>
      </section>

      <section class="card disc-panel">
        <div class="rail-head">
          <.hlabel icon="history">Activity history</.hlabel>
          <span class="mono muted t-xs">{length(@events)}</span>
        </div>
        <div class="disc-list">
          <div :for={a <- @events} class="disc-row">
            <div class="grow" style="min-width:0">
              <div class="t-sm semi">{a.title || event_label(a.event_type)}</div>
              <div class="t-xs muted">
                {event_label(a.event_type)}
                <span :if={a.repository}> · {a.repository.full_name}</span>
                <span :if={a.source_created_at}> · {ago(a.source_created_at)}</span>
              </div>
              <a :if={a.source_url} class="t-xs" href={a.source_url} target="_blank" rel="noopener noreferrer">source ↗</a>
            </div>
            <div style="text-align:right">
              <span class={status_tag(a.publish_status)}>{a.publish_status}</span>
              <div :if={a.ignored_reason} class="t-xs muted">{reason_label(a.ignored_reason)}</div>
            </div>
          </div>
          <p :if={@events == []} class="t-sm muted" style="padding:8px 0">No activity recorded yet.</p>
        </div>
      </section>
    </div>
    """
  end

  # ---------------------------------------------------------------- settings

  defp render_settings(assigns) do
    ~H"""
    <form id="disc-settings-form" phx-submit="save_settings" class="disc-settings">
      <section class="card disc-panel">
        <div class="rail-head"><.hlabel icon="bolt">Feature switches</.hlabel></div>
        <p class="t-xs muted" style="margin-bottom:8px">
          These are runtime kill switches. Environment variables set the defaults; a saved value wins.
        </p>
        <label class="disc-switch">
          <input type="hidden" name="settings[discovery_enabled]" value="false" />
          <input type="checkbox" name="settings[discovery_enabled]" value="true" checked={@settings["discovery_enabled"] == true} />
          <span><b>Discovery</b> — allow import, search and scheduled discovery.</span>
        </label>
        <label class="disc-switch">
          <input type="hidden" name="settings[activity_sync_enabled]" value="false" />
          <input type="checkbox" name="settings[activity_sync_enabled]" value="true" checked={@settings["activity_sync_enabled"] == true} />
          <span><b>Activity sync</b> — fetch public releases and commits.</span>
        </label>
        <label class="disc-switch">
          <input type="hidden" name="settings[auto_publish_enabled]" value="false" />
          <input type="checkbox" name="settings[auto_publish_enabled]" value="true" checked={@settings["auto_publish_enabled"] == true} />
          <span><b>Auto publishing</b> — create labelled feed entries from source events.</span>
        </label>
      </section>

      <section class="card disc-panel">
        <div class="rail-head"><.hlabel icon="calendar">Scheduled discovery</.hlabel></div>
        <div class="disc-search-grid">
          <div class="field">
            <label for="sched">Schedule</label>
            <select id="sched" name="settings[discovery_schedule]" class="select">
              <option value="off" selected={@settings["discovery_schedule"] == "off"}>Off</option>
              <option value="daily" selected={@settings["discovery_schedule"] == "daily"}>Daily</option>
              <option value="weekly" selected={@settings["discovery_schedule"] == "weekly"}>Weekly (Mondays)</option>
            </select>
          </div>
          <div class="field">
            <label for="dlang">Default language</label>
            <input id="dlang" type="text" name="settings[discovery_language]" value={@settings["discovery_language"]} placeholder="Elixir" />
          </div>
          <div class="field">
            <label for="dtopic">Default topic</label>
            <input id="dtopic" type="text" name="settings[discovery_topic]" value={@settings["discovery_topic"]} placeholder="fintech" />
          </div>
          <div class="field disc-f-wide">
            <label for="dquery">Default keywords</label>
            <input id="dquery" type="text" name="settings[discovery_query]" value={@settings["discovery_query"]} placeholder="build in public, devtools…" />
          </div>
        </div>
        <p class="t-xs muted" style="margin-top:6px">
          Scheduled runs always add stars:&gt;=10 and pushed in the last 30 days. Leave filters empty to use that default only.
        </p>
      </section>

      <section class="card disc-panel">
        <div class="rail-head"><.hlabel icon="filter">Limits, event types and retention</.hlabel></div>
        <div class="disc-search-grid">
          <div class="field">
            <label for="prl">Per-run import limit</label>
            <input id="prl" type="number" min="1" max="100" name="settings[per_run_limit]" value={@settings["per_run_limit"]} />
          </div>
          <div class="field">
            <label for="psd">Profile refresh (days)</label>
            <input id="psd" type="number" min="1" max="90" name="settings[profile_sync_days]" value={@settings["profile_sync_days"]} />
          </div>
          <div class="field">
            <label for="alb">Commit lookback (hours)</label>
            <input id="alb" type="number" min="1" max="720" name="settings[activity_lookback_hours]" value={@settings["activity_lookback_hours"]} />
          </div>
          <div class="field">
            <label for="ppd">Posts per profile per day</label>
            <input id="ppd" type="number" min="0" max="50" name="settings[posts_per_profile_per_day]" value={@settings["posts_per_profile_per_day"]} />
          </div>
          <div class="field">
            <label for="gpd">Global posts per day</label>
            <input id="gpd" type="number" min="0" max="500" name="settings[global_posts_per_day]" value={@settings["global_posts_per_day"]} />
          </div>
          <div class="field">
            <label for="ret">Retention (days)</label>
            <input id="ret" type="number" min="7" max="3650" name="settings[retention_days]" value={@settings["retention_days"]} />
          </div>
        </div>
        <div class="field" style="margin-top:12px">
          <label>Allowed event types</label>
          <div class="row gap12" style="flex-wrap:wrap;margin-top:4px">
            <label :for={t <- Activity.event_types()} class="checkrow t-sm">
              <input type="checkbox" name="allowed[]" value={t} checked={t in List.wrap(@settings["allowed_event_types"])} />
              {event_label(t)}
            </label>
          </div>
        </div>
      </section>

      <div class="row" style="justify-content:flex-end">
        <.button variant="primary" phx-disable-with="Saving…">Save settings</.button>
      </div>
    </form>
    """
  end
end
