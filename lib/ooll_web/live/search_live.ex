defmodule OollWeb.SearchLive do
  @moduledoc "Full search results: projects, inputs (incl. short ids), people and spaces."
  use OollWeb, :live_view

  alias Ooll.{Projects, Inputs, Accounts, Spaces}
  alias Ooll.GitHub.Discovery

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, page_title: "Search")}

  @impl true
  def handle_params(params, _url, socket) do
    q = params |> Map.get("q", "") |> String.trim() |> String.slice(0, 100)
    tab = if params["t"] in ~w(projects inputs people spaces), do: params["t"], else: "all"

    results =
      if String.length(q) < 2 do
        %{projects: [], inputs: [], people: [], profiles: [], spaces: []}
      else
        n = if tab == "all", do: 5, else: 30

        %{
          projects: if(tab in ~w(all projects), do: projects(q, n, socket), else: []),
          inputs: if(tab in ~w(all inputs), do: Inputs.search(q, n), else: []),
          people: if(tab in ~w(all people), do: Accounts.search_users(q, n), else: []),
          profiles: if(tab in ~w(all people), do: Discovery.search_profiles(q, n), else: []),
          spaces: if(tab in ~w(all spaces), do: Spaces.search(q, n), else: [])
        }
      end

    {:noreply,
     assign(socket,
       q: q,
       tab: tab,
       results: results,
       page_title: if(q == "", do: "Search", else: "#{q} · Search")
     )}
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply,
     push_patch(socket, to: ~p"/search?#{[q: q, t: socket.assigns.tab]}", replace: true)}
  end

  defp projects(q, n, socket) do
    user = OollWeb.LiveHooks.current_user(socket)
    ids = q |> Projects.search(n) |> Enum.map(& &1.id)
    ids |> Projects.get_many(user && user.id) |> Inputs.order_as(ids)
  end

  defp total(r),
    do:
      length(r.projects) + length(r.inputs) + length(r.people) + length(r.profiles) +
        length(r.spaces)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} shell={:page}>
      <div class="page-mid">
        <.header icon="search">
          Search<:subtitle>
            Projects, inputs, people and spaces. Paste a short id like 98ueh2xw to jump to an input.
          </:subtitle>
        </.header>
        <form phx-change="search" phx-submit="search" class="search search-lg" role="search">
          <.ico name="search" class="icon-14" />
          <input
            type="search"
            name="q"
            value={@q}
            placeholder="Search ooll.space…"
            phx-debounce="250"
            autofocus
            aria-label="Search"
          />
        </form>
        <div class="tabs" style="margin-top:12px">
          <.link
            :for={
              {t, icon, label} <- [
                {"all", "search", "All"},
                {"projects", "layers", "Projects"},
                {"inputs", "history", "Inputs"},
                {"people", "users", "People"},
                {"spaces", "spaces", "Spaces"}
              ]
            }
            patch={~p"/search?#{[q: @q, t: t]}"}
            class={["tab", @tab == t && "active"]}
          >
            <.ico name={icon} class="icon-14" /> {label}
          </.link>
        </div>

        <p :if={String.length(@q) >= 2 and total(@results) == 0} class="empty">
          Nothing matches “{@q}” yet.
        </p>

        <section :if={@results.projects != []} class="search-sec">
          <.hlabel icon="layers">Projects</.hlabel>
          <div class="gh-list">
            <.link
              :for={p <- @results.projects}
              navigate={~p"/p/#{p.slug}"}
              class="gh-row"
              id={"sp-#{p.id}"}
            >
              <div class="gh-title-row">
                <span class="gh-title">{p.title}</span><.vb kind={project_badge(p)} /><span
                  :if={p.version_tag}
                  class="tag tag-ver"
                >{p.version_tag}</span><.stage_tag stage={p.stage} />
              </div>
              <p class="gh-desc clamp-2">{p.pitch}</p>
              <div :if={p.genres != []} class="gh-tags">
                <.genre_tags genres={p.genres} limit={4} />
              </div>
              <div class="gh-meta">
                <span class="gh-m"><.ico name="user" class="icon-12" /> {p.owner.name}</span>
                <span class="gh-m">
                  <.ico name="layers" class="icon-12" /> {num(p.inputs_count)} inputs
                </span>
                <span class="gh-m">
                  <.ico name="message" class="icon-12" /> {num(p.threads_count)} threads
                </span>
                <span class="gh-m">{ago(p.inserted_at)}</span>
              </div>
            </.link>
          </div>
        </section>
        <section :if={@results.inputs != []} class="search-sec">
          <.hlabel icon="history">Inputs</.hlabel>
          <div class="gh-list">
            <.link
              :for={i <- @results.inputs}
              navigate={"/" <> i.short_id}
              class="gh-row"
              id={"si-#{i.id}"}
            >
              <div class="gh-title-row">
                <span class="gh-title sm">{i.title}</span>
              </div>
              <p :if={i.body != ""} class="gh-desc clamp-2">
                {Ooll.Markdown.excerpt(i.body, 260)}
              </p>
              <div class="gh-meta">
                <span class="gh-m"><.ico name="layers" class="icon-12" /> {i.project.title}</span>
                <span class="gh-m"><.ico name="user" class="icon-12" /> {i.author.name}</span>
                <span class="gh-m mono">{i.short_id}</span>
                <span class="gh-m">{ago(i.inserted_at)}</span>
                <span class="gh-m">
                  <.ico name="message" class="icon-12" /> {num(i.comments_count)} comments
                </span>
              </div>
            </.link>
          </div>
        </section>
        <section :if={@results.people != []} class="search-sec">
          <.hlabel icon="users">People</.hlabel>
          <div class="gh-list">
            <.link
              :for={u <- @results.people}
              navigate={~p"/u/#{u.username}"}
              class="gh-row gh-person"
            >
              <.av user={u} size="av-md" />
              <div class="grow">
                <div class="gh-title-row">
                  <span class="gh-title sm">{u.name}</span><.vb kind={user_badge(u)} />
                </div>
                <p :if={u.headline} class="gh-desc clamp-2">{u.headline}</p>
                <div class="gh-meta">
                  <span class="gh-m"><.ico name="user" class="icon-12" /> @{u.username}</span>
                </div>
              </div>
            </.link>
          </div>
        </section>
        <section :if={@results.profiles != []} class="search-sec">
          <.hlabel icon="users">GitHub profiles</.hlabel>
          <div class="gh-list">
            <.link
              :for={p <- @results.profiles}
              navigate={~p"/u/#{p.login}"}
              class="gh-row gh-person"
            >
              <.pj_av name={p.name || p.login} color="c0" class="av av-md" />
              <div class="grow">
                <div class="gh-title-row">
                  <span class="gh-title sm">{p.name || p.login}</span><.vb kind="unclaimed" />
                </div>
                <p :if={p.bio} class="gh-desc clamp-2">{p.bio}</p>
                <div class="gh-meta">
                  <span class="gh-m"><.ico name="user" class="icon-12" /> @{p.login}</span>
                </div>
              </div>
            </.link>
          </div>
        </section>
        <section :if={@results.spaces != []} class="search-sec">
          <.hlabel icon="spaces">Spaces</.hlabel>
          <div class="gh-list">
            <.link :for={s <- @results.spaces} navigate={~p"/s/#{s.slug}"} class="gh-row">
              <div class="gh-title-row">
                <span class="gh-title">{s.name}</span><.vb :if={s.verified} kind="org" />
              </div>
              <p :if={s.description} class="gh-desc clamp-2">{s.description}</p>
              <div class="gh-meta">
                <span class="gh-m"><.ico name="users" class="icon-12" /> {num(s.members_count)} members</span>
              </div>
            </.link>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
