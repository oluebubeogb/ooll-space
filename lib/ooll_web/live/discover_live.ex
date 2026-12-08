defmodule OollWeb.DiscoverLive do
  @moduledoc """
  Investor view: filter projects by genre, stage, country, open roles and
  activity; keep a watchlist with private notes.
  """
  use OollWeb, :live_view

  alias Ooll.{Projects, Genres, Investors}
  alias Ooll.Projects.Project
  alias OollWeb.LiveHooks

  @page 20

  @impl true
  def mount(_params, _session, socket) do
    user = LiveHooks.current_user(socket)

    {:ok,
     socket
     |> assign(
       page_title: "Discover talent",
       genres: Genres.list_genres() |> Enum.filter(&(&1.projects_count > 0)) |> Enum.take(12),
       countries: Projects.countries(),
       view: "table",
       note_for: nil
     )
     |> load_watchlist(user)}
  end

  defp load_watchlist(socket, nil), do: assign(socket, watchlist: [], watching: MapSet.new())

  defp load_watchlist(socket, user) do
    list = Investors.list(user.id)
    assign(socket, watchlist: list, watching: MapSet.new(list, & &1.project_id))
  end

  @impl true
  def handle_params(params, _url, socket) do
    filters = %{
      "genre" => List.wrap(params["genre"]),
      "stage" => List.wrap(params["stage"]),
      "country" => List.wrap(params["country"]),
      "open" => params["open"] == "1",
      "active" => params["active"] == "1",
      "looking" => params["looking"],
      "q" => params["q"],
      "sort" => params["sort"] || "trending"
    }

    {:noreply,
     socket
     |> assign(filters: filters, offset: 0, more: true, rows: [])
     |> load()}
  end

  defp load(%{assigns: %{more: false}} = socket), do: socket

  defp load(socket) do
    a = socket.assigns
    user = LiveHooks.current_user(socket)
    ids = Projects.discover(a.filters, a.offset, @page)
    projects = Projects.get_many(ids, user && user.id)
    week = Projects.inputs_since(ids, 7)
    rows = Enum.map(projects, &%{p: &1, week: Map.get(week, &1.id, 0)})

    socket
    |> LiveHooks.track("project", ids)
    |> assign(rows: a.rows ++ rows, offset: a.offset + length(ids), more: length(ids) == @page)
    |> assign(people: people(a.rows ++ rows))
  end

  defp people(rows) do
    rows |> Enum.map(& &1.p.owner) |> Enum.uniq_by(& &1.id) |> Enum.take(4)
  end

  @impl true
  def handle_event("load-more", _, socket), do: {:noreply, load(socket)}

  def handle_event("filter", params, socket) do
    q =
      [
        Enum.map(List.wrap(params["genre"]), &{"genre[]", &1}),
        Enum.map(List.wrap(params["stage"]), &{"stage[]", &1}),
        Enum.map(List.wrap(params["country"]), &{"country[]", &1}),
        if(params["open"] == "1", do: [{"open", "1"}], else: []),
        if(params["active"] == "1", do: [{"active", "1"}], else: []),
        if(params["q"] not in [nil, ""], do: [{"q", params["q"]}], else: []),
        if(params["sort"] not in [nil, "", "trending"], do: [{"sort", params["sort"]}], else: [])
      ]
      |> List.flatten()

    {:noreply, push_patch(socket, to: "/discover?" <> URI.encode_query(q), replace: true)}
  end

  def handle_event("view", %{"v" => v}, socket) when v in ~w(table grid),
    do: {:noreply, assign(socket, view: v)}

  def handle_event("watch", %{"id" => id}, socket) do
    case LiveHooks.current_user(socket) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:info, "Log in to keep a watchlist")
         |> push_navigate(to: ~p"/users/log-in")}

      user ->
        Investors.toggle(user.id, String.to_integer(id))
        {:noreply, load_watchlist(socket, user)}
    end
  end

  def handle_event("edit-note", %{"id" => id}, socket),
    do: {:noreply, assign(socket, note_for: String.to_integer(id))}

  def handle_event("cancel-note", _, socket), do: {:noreply, assign(socket, note_for: nil)}

  def handle_event("save-note", %{"project_id" => pid, "note" => note}, socket) do
    user = LiveHooks.current_user(socket)
    {:ok, _} = Investors.save_note(user.id, String.to_integer(pid), note)
    {:noreply, socket |> assign(note_for: nil) |> load_watchlist(user)}
  end

  defp checked?(filters, key, v), do: v in (filters[key] || [])

  defp signal(row, watching) do
    cond do
      MapSet.member?(watching, row.p.id) -> {"tag-watch", "watching"}
      Enum.any?(row.p.roles, & &1.open) -> {"tag-open", "roles"}
      row.week >= 3 -> {"tag-live", "active"}
      true -> {"", ""}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active="discover"
      shell={:wide}
    >
      <div class="shell-invest">
        <aside class="inv-filters sticky-col">
          <div class="path-mono">discover / investors</div>
          <.hlabel icon="compass" tag="h1">Discover talent</.hlabel>
          <p class="t-sm fg2" style="margin:8px 0 16px">
            A quieter view of projects with traction, open teams, and people you may want to back or introduce.
          </p>
          <form id="discover-filters" phx-change="filter" phx-submit="filter">
            <div class="search" style="margin-bottom:14px">
              <.ico name="search" class="icon-14" />
              <input
                type="search"
                name="q"
                value={@filters["q"]}
                placeholder="Search projects…"
                phx-debounce="300"
                aria-label="Search projects"
              />
            </div>
            <div :if={@genres != []} class="filt-group">
              <h3 class="h-label"><.ico name="hash" class="icon-12" /><span>Genre</span></h3>
              <label :for={g <- @genres} class="check">
                <input
                  type="checkbox"
                  name="genre[]"
                  value={g.slug}
                  checked={checked?(@filters, "genre", g.slug)}
                /> {g.name}
              </label>
            </div>
            <div class="filt-group">
              <h3 class="h-label"><.ico name="layers" class="icon-12" /><span>Stage</span></h3>
              <label :for={s <- Project.stages()} class="check">
                <input
                  type="checkbox"
                  name="stage[]"
                  value={s}
                  checked={checked?(@filters, "stage", s)}
                /> {String.capitalize(s)}
              </label>
            </div>
            <div class="filt-group">
              <h3 class="h-label"><.ico name="pulse" class="icon-12" /><span>Signal</span></h3>
              <label class="check"><input
                type="checkbox"
                name="open"
                value="1"
                checked={@filters["open"]}
              /> Open roles</label>
              <label class="check"><input
                type="checkbox"
                name="active"
                value="1"
                checked={@filters["active"]}
              /> Active this week</label>
            </div>
            <div :if={@countries != []} class="filt-group">
              <h3 class="h-label"><.ico name="pin" class="icon-12" /><span>Place</span></h3>
              <label :for={c <- @countries} class="check">
                <input
                  type="checkbox"
                  name="country[]"
                  value={c}
                  checked={checked?(@filters, "country", c)}
                /> {country_name(c)}
              </label>
            </div>
            <input type="hidden" name="sort" value={@filters["sort"]} />
          </form>
        </aside>

        <section class="inv-main">
          <div class="inv-toolbar">
            <span class="t-sm fg2"><b class="fg">{length(@rows)}{if @more, do: "+"}</b>
            projects match · sorted by {sort_label(@filters["sort"])}</span>
            <span class="grow"></span>
            <div class="seg">
              <button
                type="button"
                phx-click="view"
                phx-value-v="table"
                class={@view == "table" && "on"}
              ><.ico name="list" class="icon-14" /> Table</button>
              <button
                type="button"
                phx-click="view"
                phx-value-v="grid"
                class={@view == "grid" && "on"}
              ><.ico name="grid" class="icon-14" /> Grid</button>
            </div>
          </div>

          <div :if={@view == "table"} class="card table-wrap">
            <table class="table">
              <thead>
                <tr>
                  <th>Project</th><th class="hide-m">Genre</th><th>Stage</th><th>Votes</th><th class="hide-m">
                    This week
                  </th><th></th>
                </tr>
              </thead>
              <tbody id="discover-rows">
                <tr :for={r <- @rows} id={"dr-#{r.p.id}"}>
                  <td>
                    <.link navigate={~p"/p/#{r.p.slug}"} class="row gap8">
                      <.pj_av name={r.p.title} color={r.p.avatar_color} />
                      <div>
                        <div class="semi">{r.p.title}<.vb kind={project_badge(r.p)} /></div><div class="t-xs muted">
                          {r.p.owner.name}{if r.p.location, do: " · #{r.p.location}"}
                        </div>
                      </div>
                    </.link>
                  </td>
                  <td class="mono hide-m">{(List.first(r.p.genres) || %{slug: "—"}).slug}</td>
                  <td>
                    <span :if={r.p.version_tag} class="tag tag-ver">{r.p.version_tag}</span>
                    <.stage_tag stage={r.p.stage} />
                  </td>
                  <td class="mono">
                    <span data-likes={"project:#{r.p.id}"}>{r.p.likes_count}</span>
                  </td>
                  <td class="mono hide-m">{r.week} input{if r.week != 1, do: "s"}</td>
                  <td>
                    <button
                      type="button"
                      class={["btn btn-ghost watch-btn", MapSet.member?(@watching, r.p.id) && "on"]}
                      style="height:28px"
                      phx-click="watch"
                      phx-value-id={r.p.id}
                      aria-label="Watch"
                    >
                      <.ico name="star" class="icon-14" />
                    </button>
                    <% {cls, lbl} = signal(r, @watching) %><span
                      :if={lbl != ""}
                      class={"tag #{cls} hide-m"}
                    >{lbl}</span>
                  </td>
                </tr>
              </tbody>
            </table>
            <p :if={@rows == []} class="empty">No projects match these filters.</p>
          </div>

          <div :if={@view == "grid"} class="rank-list">
            <.project_card :for={r <- @rows} project={r.p} id={"dg-#{r.p.id}"} />
          </div>
          <div :if={@more} id="discover-more" phx-hook="Infinite" class="loader-row">
            <span class="spinner"></span>Loading more…
          </div>

          <div :if={@people != []} class="sortbar" style="margin-top:18px">
            <.hlabel icon="userplus">People to meet</.hlabel><span class="mono muted">talent</span>
          </div>
          <div class="fgrid two">
            <.link
              :for={u <- @people}
              navigate={~p"/u/#{u.username}"}
              class="card"
              style="padding:14px;display:flex;gap:12px"
            >
              <.av user={u} size="av-md" />
              <div style="min-width:0">
                <div class="semi">{u.name}<.vb kind={user_badge(u)} /></div>
                <div class="t-xs muted">
                  {u.headline || Enum.join(u.roles, " · ")}{if u.location, do: " · #{u.location}"}
                </div>
                <p :if={u.bio not in [nil, "", u.headline]} class="t-sm fg2 mt4 clamp-2">{u.bio}</p>
              </div>
            </.link>
          </div>
        </section>

        <aside class="rail sticky-col">
          <section class="card rail-card">
            <div class="rail-head">
              <.hlabel icon="eye">Watchlist</.hlabel><span class="mono muted">{length(@watchlist)}</span>
            </div>
            <p :if={@watchlist == []} class="t-sm fg2">
              Star a project to follow its momentum here. Only you see your watchlist.
            </p>
            <div :for={w <- @watchlist} class="watch-item">
              <div class="row gap8">
                <.pj_av name={w.project.title} color={w.project.avatar_color} class="pj-av" />
                <.link navigate={~p"/p/#{w.project.slug}"} class="semi grow">{w.project.title}</.link>
                <button
                  type="button"
                  class="btn-icon"
                  phx-click="edit-note"
                  phx-value-id={w.project_id}
                  aria-label="Edit note"
                ><.ico name="edit" class="icon-14" /></button>
              </div>
              <div class="t-xs muted mt4">
                +{w.project.likes_count} likes · {w.project.inputs_count} inputs · {w.project.stage}
              </div>
              <%= if @note_for == w.project_id do %>
                <form phx-submit="save-note" class="mt8">
                  <input type="hidden" name="project_id" value={w.project_id} />
                  <textarea
                    name="note"
                    class="textarea"
                    rows="3"
                    placeholder="Private note"
                    phx-mounted={JS.focus()}
                  >{w.note}</textarea>
                  <div class="row gap6 mt6" style="justify-content:flex-end">
                    <button
                      type="button"
                      class="btn btn-ghost"
                      style="height:28px"
                      phx-click="cancel-note"
                    >Cancel</button>
                    <button class="btn btn-primary" style="height:28px">Save</button>
                  </div>
                </form>
              <% else %>
                <p :if={w.note not in [nil, ""]} class="note-box t-sm mt6">“{w.note}”</p>
              <% end %>
            </div>
            <p :if={@watchlist != []} class="t-xs muted mt8">
              <.ico name="lock" class="icon-12" /> private · only you
            </p>
          </section>
        </aside>
      </div>
    </Layouts.app>
    """
  end

  defp sort_label("new"), do: "newest"
  defp sort_label("most_inputs"), do: "most inputs"
  defp sort_label(_), do: "momentum"
end
