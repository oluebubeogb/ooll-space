defmodule OollWeb.AdminLive do
  @moduledoc """
  Admin dashboard: stats, reports queue (hide / dismiss), verification badges
  (green for people and projects, ochre for organisations), investor flag,
  admin role and bans.
  """
  use OollWeb, :live_view

  import Ecto.Query
  alias Ooll.{Repo, Accounts, Moderation, Projects, Spaces, Orgs}
  alias Ooll.GitHub.Discovery
  alias OollWeb.LiveHooks

  @tabs ~w(reports users projects spaces orgs)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Admin",
       q: "",
       url: "",
       preview: nil,
       preview_error: nil,
       gh_stats: %{total: 0, unclaimed: 0, claimed: 0, suppressed: 0}
     )}
  end

  @impl true
  def handle_params(params, _url, socket) do
    tab =
      cond do
        params["tab"] in @tabs -> params["tab"]
        socket.assigns.live_action == :discovery -> "discovery"
        true -> "reports"
      end

    {:noreply, socket |> assign(tab: tab, q: params["q"] || "") |> load()}
  end

  defp load(socket) do
    a = socket.assigns
    like = "%#{String.replace(a.q, ~r/[%_\\]/, "")}%"

    rows =
      case a.tab do
        "reports" ->
          Moderation.list_open() |> Enum.map(&Map.put(&1, :subject, subject(&1)))

        "users" ->
          Accounts.list_users(a.q)

        "projects" ->
          Repo.all(
            from p in Ooll.Projects.Project,
              where: ilike(p.title, ^like),
              order_by: [desc: p.inserted_at],
              limit: 50,
              preload: [:owner]
          )

        "spaces" ->
          Repo.all(
            from s in Ooll.Spaces.Space,
              where: ilike(s.name, ^like),
              order_by: [desc: s.members_count],
              limit: 50
          )

        "orgs" ->
          Repo.all(
            from o in Ooll.Orgs.Organisation,
              where: ilike(o.name, ^like),
              order_by: [desc: o.inserted_at],
              limit: 50
          )

        "discovery" ->
          Discovery.list_profiles(a.q)
      end

    assign(socket,
      rows: rows,
      stats: Moderation.stats(),
      gh_stats: Discovery.stats()
    )
  end

  defp subject(%{subject_type: "project", subject_id: id}) do
    case Repo.get(Ooll.Projects.Project, id) do
      nil -> nil
      p -> %{title: p.title, url: "/p/#{p.slug}", hidden: p.hidden_at != nil}
    end
  end

  defp subject(%{subject_type: "input", subject_id: id}) do
    case Repo.get(Ooll.Inputs.Input, id) do
      nil -> nil
      i -> %{title: i.title, url: "/#{i.short_id}", hidden: i.hidden_at != nil}
    end
  end

  defp subject(%{subject_type: "comment", subject_id: id}) do
    case Repo.get(Ooll.Threads.Comment, id) |> Repo.preload(:input) do
      nil ->
        nil

      c ->
        %{
          title: String.slice(c.body, 0, 80),
          url: "/#{c.input.short_id}/c/#{c.id}",
          hidden: c.hidden_at != nil
        }
    end
  end

  defp subject(%{subject_type: "github_profile", subject_id: id}) do
    case Repo.get(Ooll.GitHub.Profile, id) do
      nil ->
        nil

      p ->
        %{
          title: p.name || p.login,
          url: "/u/#{p.login}",
          hidden: p.suppressed_at != nil
        }
    end
  end

  defp subject(%{subject_type: t, subject_id: id}),
    do: %{title: "#{t} ##{id}", url: nil, hidden: false}

  @impl true
  def handle_event("url", %{"url" => url}, socket) do
    {:noreply, assign(socket, url: url)}
  end

  def handle_event("preview", params, socket) do
    url = params["url"] || socket.assigns.url

    case Discovery.preview(url) do
      {:ok, preview} ->
        {:noreply, assign(socket, url: url, preview: preview, preview_error: nil)}

      {:error, reason} ->
        {:noreply,
         assign(socket, url: url, preview: nil, preview_error: preview_error(reason))}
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
           preview_error: "Enter a valid GitHub profile or repository URL."
         )}
    end
  end

  def handle_event("gh_sync", %{"id" => id}, socket) do
    Ooll.Workers.GitHubProfileSync.enqueue(id)
    {:noreply, socket |> put_flash(:info, "Sync queued.") |> load()}
  end

  def handle_event("gh_suppress", %{"id" => id}, socket) do
    admin = LiveHooks.current_user(socket)

    case Discovery.get_profile(id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Profile not found.")}

      profile ->
        if profile.suppressed_at,
          do: Discovery.unsuppress(profile),
          else: Discovery.suppress(profile, admin)

        {:noreply, socket |> put_flash(:info, "Profile updated.") |> load()}
    end
  end

  defp preview_error(:disabled), do: "GitHub discovery is disabled."
  defp preview_error(:not_found), do: "That GitHub account or repository was not found."
  defp preview_error({:rate_limited, _}), do: "GitHub rate limit reached. Try again later."
  defp preview_error(:unsupported_host), do: "Only github.com links are supported."
  defp preview_error(reason) when reason in [:invalid_input, :invalid_url, :empty, :unsupported_url],
    do: "Enter a valid GitHub profile or repository URL."
  defp preview_error(_), do: "Could not load that GitHub profile. Try again."

  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, push_patch(socket, to: ~p"/admin/#{socket.assigns.tab}?#{[q: q]}", replace: true)}
  end

  def handle_event("report", %{"id" => id, "do" => action}, socket) do
    admin = LiveHooks.current_user(socket)
    r = Moderation.get_report!(id)

    case action do
      "hide" ->
        Moderation.hide_subject(r.subject_type, r.subject_id, true)
        Moderation.resolve(r, admin, "resolved")

      "dismiss" ->
        Moderation.resolve(r, admin, "dismissed")
    end

    {:noreply, socket |> put_flash(:info, "Report updated") |> load()}
  end

  def handle_event("user", %{"id" => id, "do" => action}, socket) do
    user = Accounts.get_user!(id)

    attrs =
      case action do
        "verify" -> %{verified: !user.verified}

        "premium" ->
          %{
            premium_until:
              if(
                user.premium_until &&
                  DateTime.compare(user.premium_until, DateTime.utc_now(:second)) == :gt,
                do: nil,
                else: DateTime.add(DateTime.utc_now(:second), 30 * 86_400, :second)
              )
          }

        "investor" -> %{is_investor: !user.is_investor}
        "admin" -> %{is_admin: !user.is_admin}
        "org" -> %{kind: if(user.kind == "org", do: "person", else: "org")}
        "ban" -> %{banned_at: if(user.banned_at, do: nil, else: DateTime.utc_now(:second))}
      end

    me = LiveHooks.current_user(socket)

    if action in ~w(admin ban) and user.id == me.id do
      {:noreply, put_flash(socket, :error, "You can't change that on your own account.")}
    else
      {:ok, u} = Accounts.admin_update(user, attrs)
      if action == "ban" and u.banned_at, do: Accounts.delete_all_tokens(u)

      if action == "verify" and u.verified,
        do: Ooll.Notifications.notify(u.id, "verified", nil, %{})

      {:noreply, load(socket)}
    end
  end

  def handle_event("project", %{"id" => id, "do" => action}, socket) do
    p = Repo.get!(Ooll.Projects.Project, id)

    case action do
      "verify" ->
        Projects.set_verified(p, !p.verified)

      "verify-org" ->
        p
        |> Ecto.Changeset.change(
          verified: true,
          verified_kind: if(p.verified_kind == "org", do: "user", else: "org")
        )
        |> Repo.update()

      "hide" ->
        Projects.set_hidden(p, is_nil(p.hidden_at))
    end

    {:noreply, load(socket)}
  end

  def handle_event("space", %{"id" => id, "do" => action}, socket) do
    s = Repo.get!(Ooll.Spaces.Space, id)

    case action do
      "verify" -> Spaces.set_verified(s, !s.verified)
      "hide" -> Moderation.hide_subject("space", s.id, is_nil(s.hidden_at))
    end

    {:noreply, load(socket)}
  end

  def handle_event("org", %{"id" => id}, socket) do
    o = Repo.get!(Ooll.Orgs.Organisation, id)
    Orgs.set_verified(o, !o.verified)
    {:noreply, load(socket)}
  end

  defp on(true), do: "btn btn-primary"
  defp on(_), do: "btn btn-ghost"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="admin" shell={:page}>
      <div class="page-mid" style="max-width:1180px">
        <.header icon="shield">
          Admin<:subtitle>Moderation, verification and accounts.</:subtitle>
        </.header>
        <div class="team-stats" style="margin-bottom:16px;flex-wrap:wrap">
          <div class="team-stat">
            <div class="n">{num(@stats.users)}</div><div class="l">People</div>
          </div>
          <div class="team-stat">
            <div class="n">{num(@stats.projects)}</div><div class="l">Projects</div>
          </div>
          <div class="team-stat">
            <div class="n">{num(@stats.inputs)}</div><div class="l">Inputs</div>
          </div>
          <div class="team-stat">
            <div class="n">{num(@stats.comments)}</div><div class="l">Comments</div>
          </div>
          <div class="team-stat">
            <div class="n">{@stats.open_reports}</div><div class="l">Open reports</div>
          </div>
        </div>
        <div class="tabs">
          <.link
            :for={
              {t, i, l} <- [
                {"reports", "flag", "Reports"},
                {"users", "users", "People"},
                {"projects", "layers", "Projects"},
                {"spaces", "spaces", "Spaces"},
                {"orgs", "building", "Organisations"}
              ]
            }
            patch={~p"/admin/#{t}"}
            class={["tab", @tab == t && "active"]}
          >
            <.ico name={i} class="icon-14" /> {l}
          </.link>
          <.link navigate={~p"/admin/developer-discovery"} class="tab tab-gh">
            <.ico name="gh" class="icon-14" /> Developer discovery
          </.link>
          <.link navigate={~p"/admin/valuation"} class="tab">
            <.ico name="chart" class="icon-14" /> Valuation
          </.link>
          <.link navigate={~p"/admin/meetings"} class="tab">
            <.ico name="video" class="icon-14" /> Meetings
          </.link>
        </div>
        <form
          :if={@tab != "reports"}
          phx-change="search"
          phx-submit="search"
          class="search"
          style="max-width:420px;margin:12px 0"
        >
          <.ico name="search" class="icon-14" /><input
            type="search"
            name="q"
            value={@q}
            placeholder="Search…"
            phx-debounce="300"
            aria-label="Search"
          />
        </form>

        <div :if={@tab == "discovery"} class="card" style="margin:12px 0;padding:14px">
          <.hlabel icon="gh">Import GitHub profile or repository</.hlabel>
          <form
            id="gh-import-form"
            phx-change="url"
            phx-submit="import"
            class="row gap8"
            style="margin-top:10px;flex-wrap:wrap"
          >
            <input
              type="text"
              name="url"
              value={@url}
              placeholder="https://github.com/username or https://github.com/owner/repo"
              aria-label="GitHub URL"
              phx-debounce="200"
              style="flex:1;min-width:240px"
            />
            <button
              type="button"
              class="btn btn-ghost"
              phx-click="preview"
              phx-value-url={@url}
            >Preview</button>
            <button type="submit" class="btn btn-primary">Import</button>
          </form>
          <div :if={@preview_error} class="t-sm" style="margin-top:8px">
            {@preview_error}
          </div>
          <div
            :if={@preview}
            class="row gap8"
            style="margin-top:12px;align-items:flex-start"
          >
            <span class="av av-md av-c0"><img src={@preview.user.avatar_url} alt="" /></span>
            <div class="grow">
              <div class="semi">
                {@preview.user.name || @preview.user.login} <span class="muted">@{@preview.user.login}</span>
              </div>
              <div :if={@preview.user.bio} class="t-sm fg2">{@preview.user.bio}</div>
              <div class="t-xs muted">
                {@preview.user.public_repos} public repos · {length(@preview.repos)} fetched · #{@preview.user.github_user_id}
              </div>
              <a
                class="t-xs"
                href={@preview.user.html_url}
                target="_blank"
                rel="noopener noreferrer"
              >{@preview.user.html_url}</a>
            </div>
          </div>
          <div class="row gap8" style="margin-top:12px;flex-wrap:wrap">
            <span class="tag">discovered {@gh_stats.total}</span>
            <span class="tag tag-early">unclaimed {@gh_stats.unclaimed}</span>
            <span class="tag tag-live">claimed {@gh_stats.claimed}</span>
            <span class="tag tag-trend">suppressed {@gh_stats.suppressed}</span>
          </div>
        </div>

        <div class="card table-wrap" style="margin-top:12px">
          <table class="table admin-table">
            <%= case @tab do %>
              <% "reports" -> %>
                <thead>
                  <tr>
                    <th>Reported</th><th>Reason</th><th>By</th><th>When</th><th></th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={r <- @rows}>
                    <td>
                      <span class="mono muted">{r.subject_type}</span>
                      <%= if r.subject do %>
                        <.link :if={r.subject.url} navigate={r.subject.url} class="semi">{r.subject.title}</.link>
                        <span :if={r.subject.hidden} class="tag tag-trend">hidden</span>
                      <% else %>
                        <span class="muted">deleted</span>
                      <% end %>
                      <div :if={r.details} class="t-xs muted">{r.details}</div>
                    </td>
                    <td><span class="tag">{r.reason}</span></td>
                    <td>{r.reporter && "@#{r.reporter.username}"}</td>
                    <td class="mono t-xs">{ago(r.inserted_at)}</td>
                    <td class="row gap6">
                      <button
                        type="button"
                        class="btn btn-danger"
                        style="height:28px"
                        phx-click="report"
                        phx-value-id={r.id}
                        phx-value-do="hide"
                      ><.ico name="eye-off" class="icon-12" /> Hide</button>
                      <button
                        type="button"
                        class="btn btn-ghost"
                        style="height:28px"
                        phx-click="report"
                        phx-value-id={r.id}
                        phx-value-do="dismiss"
                      >Dismiss</button>
                    </td>
                  </tr>
                </tbody>
              <% "users" -> %>
                <thead>
                  <tr>
                    <th>Person</th><th>Email</th><th>Joined</th><th>Flags</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={u <- @rows}>
                    <td>
                      <.link navigate={~p"/u/#{u.username}"} class="row gap8"><.av
                        user={u}
                        size="av-sm"
                      /><span class="semi">{u.name}<.vb kind={user_badge(u)} /></span><span class="muted">@{u.username}</span></.link>
                    </td>
                    <td class="t-xs">{u.email}{if !u.confirmed_at, do: " · unconfirmed"}</td>
                    <td class="mono t-xs">{ago(u.inserted_at)}</td>
                    <td class="row gap6" style="flex-wrap:wrap">
                      <button
                        type="button"
                        class={on(u.verified)}
                        style="height:26px"
                        phx-click="user"
                        phx-value-id={u.id}
                        phx-value-do="verify"
                      >verified</button>
                      <button
                        type="button"
                        class={on(u.premium_until != nil && DateTime.compare(u.premium_until, DateTime.utc_now(:second)) == :gt)}
                        style="height:26px"
                        phx-click="user"
                        phx-value-id={u.id}
                        phx-value-do="premium"
                      >premium</button>
                      <button
                        type="button"
                        class={on(u.kind == "org")}
                        style="height:26px"
                        phx-click="user"
                        phx-value-id={u.id}
                        phx-value-do="org"
                      >org</button>
                      <button
                        type="button"
                        class={on(u.is_investor)}
                        style="height:26px"
                        phx-click="user"
                        phx-value-id={u.id}
                        phx-value-do="investor"
                      >investor</button>
                      <button
                        type="button"
                        class={on(u.is_admin)}
                        style="height:26px"
                        phx-click="user"
                        phx-value-id={u.id}
                        phx-value-do="admin"
                        data-confirm="Change admin role?"
                      >admin</button>
                      <button
                        type="button"
                        class={if u.banned_at, do: "btn btn-danger", else: "btn btn-ghost"}
                        style="height:26px"
                        phx-click="user"
                        phx-value-id={u.id}
                        phx-value-do="ban"
                        data-confirm={
                          if u.banned_at,
                            do: "Unban?",
                            else: "Ban this account and sign it out everywhere?"
                        }
                      >{if u.banned_at, do: "banned", else: "ban"}</button>
                    </td>
                  </tr>
                </tbody>
              <% "projects" -> %>
                <thead>
                  <tr>
                    <th>Project</th><th>Owner</th><th>Stats</th><th></th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={p <- @rows}>
                    <td>
                      <.link navigate={~p"/p/#{p.slug}"} class="semi">{p.title}<.vb kind={
                        project_badge(p)
                      } /></.link> <span :if={p.hidden_at} class="tag tag-trend">hidden</span>
                    </td>
                    <td>@{p.owner.username}</td>
                    <td class="mono t-xs">
                      {p.inputs_count} inputs · {p.likes_count}+ {p.dislikes_count}−
                    </td>
                    <td class="row gap6">
                      <button
                        type="button"
                        class={on(p.verified)}
                        style="height:26px"
                        phx-click="project"
                        phx-value-id={p.id}
                        phx-value-do="verify"
                      >verified</button>
                      <button
                        type="button"
                        class={on(p.verified && p.verified_kind == "org")}
                        style="height:26px"
                        phx-click="project"
                        phx-value-id={p.id}
                        phx-value-do="verify-org"
                      >org badge</button>
                      <button
                        type="button"
                        class={if p.hidden_at, do: "btn btn-danger", else: "btn btn-ghost"}
                        style="height:26px"
                        phx-click="project"
                        phx-value-id={p.id}
                        phx-value-do="hide"
                      >{if p.hidden_at, do: "hidden", else: "hide"}</button>
                    </td>
                  </tr>
                </tbody>
              <% "spaces" -> %>
                <thead>
                  <tr>
                    <th>Space</th><th>Members</th><th>Visibility</th><th></th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={s <- @rows}>
                    <td>
                      <.link navigate={~p"/s/#{s.slug}"} class="semi">{s.name}<.vb
                        :if={s.verified}
                        kind="org"
                      /></.link>
                    </td>
                    <td class="mono">{s.members_count}</td>
                    <td>{s.visibility}</td>
                    <td class="row gap6">
                      <button
                        type="button"
                        class={on(s.verified)}
                        style="height:26px"
                        phx-click="space"
                        phx-value-id={s.id}
                        phx-value-do="verify"
                      >verified</button>
                      <button
                        type="button"
                        class={if s.hidden_at, do: "btn btn-danger", else: "btn btn-ghost"}
                        style="height:26px"
                        phx-click="space"
                        phx-value-id={s.id}
                        phx-value-do="hide"
                      >{if s.hidden_at, do: "hidden", else: "hide"}</button>
                    </td>
                  </tr>
                </tbody>
              <% "orgs" -> %>
                <thead>
                  <tr>
                    <th>Organisation</th><th>Kind</th><th></th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={o <- @rows}>
                    <td class="semi">{o.name}<.vb :if={o.verified} kind="org" /></td>
                    <td>{o.kind}</td>
                    <td>
                      <button
                        type="button"
                        class={on(o.verified)}
                        style="height:26px"
                        phx-click="org"
                        phx-value-id={o.id}
                      >verified</button>
                    </td>
                  </tr>
                </tbody>
              <% "discovery" -> %>
                <thead>
                  <tr>
                    <th>Profile</th><th>State</th><th>Repos</th><th>Synced</th><th></th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={p <- @rows}>
                    <td>
                      <.link navigate={~p"/u/#{p.login}"} class="semi">{p.name || p.login}</.link>
                      <div class="t-xs muted mono">@{p.login}</div>
                    </td>
                    <td>
                      <span :if={p.suppressed_at} class="tag tag-trend">suppressed</span>
                      <span :if={p.claimed_by_user_id && is_nil(p.suppressed_at)} class="tag tag-live">claimed</span>
                      <span :if={is_nil(p.claimed_by_user_id) && is_nil(p.suppressed_at)} class="tag tag-early">unclaimed</span>
                    </td>
                    <td class="mono">{p.public_repos}</td>
                    <td class="mono t-xs">{p.last_synced_at && ago(p.last_synced_at)}</td>
                    <td class="row gap6">
                      <button
                        type="button"
                        class="btn btn-ghost"
                        style="height:26px"
                        phx-click="gh_sync"
                        phx-value-id={p.id}
                      >sync</button>
                      <button
                        type="button"
                        class={if p.suppressed_at, do: "btn btn-ghost", else: "btn btn-danger"}
                        style="height:26px"
                        phx-click="gh_suppress"
                        phx-value-id={p.id}
                      >{if p.suppressed_at, do: "unsuppress", else: "suppress"}</button>
                    </td>
                  </tr>
                </tbody>
            <% end %>
          </table>
          <p :if={@rows == []} class="empty">
            {if @tab == "reports", do: "No open reports. Nice.", else: "Nothing found."}
          </p>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
