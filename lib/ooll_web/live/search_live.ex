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
          <.project_card :for={p <- @results.projects} project={p} id={"sp-#{p.id}"} />
        </section>
        <section :if={@results.inputs != []} class="search-sec">
          <.hlabel icon="history">Inputs</.hlabel>
          <.input_card :for={i <- @results.inputs} input={i} id={"si-#{i.id}"} />
        </section>
        <section :if={@results.people != []} class="search-sec">
          <.hlabel icon="users">People</.hlabel>
          <div class="fgrid two">
            <.link
              :for={u <- @results.people}
              navigate={~p"/u/#{u.username}"}
              class="card"
              style="padding:14px;display:flex;gap:12px;align-items:center"
            >
              <.av user={u} size="av-md" />
              <div style="min-width:0">
                <div class="semi">{u.name}<.vb kind={user_badge(u)} /></div><div class="t-xs muted">
                  @{u.username}{if u.headline, do: " · #{u.headline}"}
                </div>
              </div>
            </.link>
          </div>
        </section>
        <section :if={@results.profiles != []} class="search-sec">
          <.hlabel icon="users">GitHub profiles</.hlabel>
          <div class="fgrid two">
            <.link
              :for={p <- @results.profiles}
              navigate={~p"/u/#{p.login}"}
              class="card"
              style="padding:14px;display:flex;gap:12px;align-items:center"
            >
              <.pj_av name={p.name || p.login} color="c0" class="av av-md" />
              <div style="min-width:0">
                <div class="semi">{p.name || p.login}<.vb kind="unclaimed" /></div><div class="t-xs muted">
                  @{p.login}{if p.bio, do: " · #{p.bio}"}
                </div>
              </div>
            </.link>
          </div>
        </section>
        <section :if={@results.spaces != []} class="search-sec">
          <.hlabel icon="spaces">Spaces</.hlabel>
          <div class="fgrid two">
            <.link
              :for={s <- @results.spaces}
              navigate={~p"/s/#{s.slug}"}
              class="card"
              style="padding:14px"
            >
              <div class="semi">{s.name}<.vb :if={s.verified} kind="org" /></div>
              <div class="t-xs muted">{s.members_count} members</div>
            </.link>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
