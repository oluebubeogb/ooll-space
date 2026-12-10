defmodule OollWeb.GenreLive.Show do
  @moduledoc "Top ideas in a genre: Top / Trending / New, stage filters, endless scroll."
  use OollWeb, :live_view

  alias Ooll.{Genres, Projects}
  alias Ooll.Projects.Project
  alias OollWeb.LiveHooks

  @page 12

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    genre = Genres.get_genre_by_slug(slug) || raise OollWeb.NotFound

    {:ok,
     socket
     |> assign(
       genre: genre,
       page_title: genre.name,
       stats: Genres.stats(genre.id),
       related: Genres.related(genre.id),
       meta: %{title: "Top #{genre.name} ideas on ooll.space", description: genre.description}
     )}
  end

  @impl true
  def handle_params(params, _url, socket) do
    sort = if params["sort"] in ~w(trending new), do: params["sort"], else: "top"
    stage = if params["stage"] in Project.stages(), do: params["stage"], else: nil
    open = params["open"] == "1"

    {:noreply,
     socket
     |> assign(sort: sort, stage: stage, open: open, offset: 0, more: true)
     |> stream(:projects, [], reset: true)
     |> load()}
  end

  defp load(%{assigns: %{more: false}} = socket), do: socket

  defp load(socket) do
    a = socket.assigns
    user = LiveHooks.current_user(socket)

    ids =
      if a.sort == "top" and is_nil(a.stage) and !a.open do
        Projects.top_in_genre(a.genre.id, a.offset, @page)
      else
        Projects.discover(
          %{
            "genre" => a.genre.slug,
            "stage" => a.stage,
            "open" => a.open,
            "sort" => if(a.sort == "new", do: "new", else: "trending")
          },
          a.offset,
          @page
        )
      end

    projects = Projects.get_many(ids, user && user.id)

    socket
    |> LiveHooks.track("project", ids)
    |> stream(
      :projects,
      Enum.with_index(projects, a.offset + 1)
      |> Enum.map(fn {p, i} -> %{id: p.id, rank: i, p: p} end)
    )
    |> assign(
      offset: a.offset + length(ids),
      more: length(ids) == @page,
      empty: a.offset == 0 and ids == []
    )
  end

  @impl true
  def handle_event("load-more", _, socket), do: {:noreply, load(socket)}

  defp qs(assigns, changes) do
    params =
      %{"sort" => assigns.sort, "stage" => assigns.stage, "open" => assigns.open && "1"}
      |> Map.merge(changes)
      |> Enum.reject(fn {k, v} -> v in [nil, false, ""] or (k == "sort" and v == "top") end)

    case params do
      [] -> ~p"/g/#{assigns.genre.slug}"
      p -> ~p"/g/#{assigns.genre.slug}?#{p}"
    end
  end

  defp pad(i) when i < 10, do: "0#{i}"
  defp pad(i), do: to_string(i)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="genres">
      <div class="page-lead">
        <div class="path-mono"><.link navigate={~p"/genres"}>genre</.link> / {@genre.slug}</div>
        <h1 class="h-label" style={"--gc:var(--c-#{@genre.color})"}>
          <.ico name={OollWeb.Icons.genre_icon(@genre)} class="icon-14 gico" /><span>{@genre.name}</span>
        </h1>
        <p :if={@genre.description}>
          {@genre.description}. Genres are inferred from each pitch and the discussion around it.
        </p>
        <div class="filter-row">
          <.link
            patch={qs(assigns, %{"stage" => nil, "open" => nil})}
            class={["filter", is_nil(@stage) && !@open && "on"]}
          >All stages</.link>
          <.link
            :for={s <- ~w(idea prototype beta live)}
            patch={qs(assigns, %{"stage" => s})}
            class={["filter", @stage == s && "on"]}
          >{String.capitalize(s)}</.link>
          <.link patch={qs(assigns, %{"open" => !@open && "1"})} class={["filter", @open && "on"]}>Open roles</.link>
        </div>
      </div>
      <div class="tabs">
        <.link patch={qs(assigns, %{"sort" => "top"})} class={["tab", @sort == "top" && "active"]}><.ico
          name="chart"
          class="icon-14"
        /> Top</.link>
        <.link
          patch={qs(assigns, %{"sort" => "trending"})}
          class={["tab", @sort == "trending" && "active"]}
        ><.ico name="flame" class="icon-14" /> Trending</.link>
        <.link patch={qs(assigns, %{"sort" => "new"})} class={["tab", @sort == "new" && "active"]}><.ico
          name="clock"
          class="icon-14"
        /> New</.link>
      </div>
      <div
        id="genre-projects"
        class="rank-list"
        phx-update="stream"
        phx-viewport-bottom={@more && "load-more"}
      >
        <div :for={{dom_id, r} <- @streams.projects} id={dom_id} class="ranked">
          <div class="rank-no">{pad(r.rank)}</div>
          <.project_card project={r.p} id={"pc-#{r.id}"} />
        </div>
      </div>
      <.endless more={@more} empty={@empty} empty_text={"No #{@genre.name} projects match yet."} />

      <:rail>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="layers">In this genre</.hlabel>
          </div>
          <div class="team-stats" style="flex-direction:column;gap:10px">
            <div class="team-stat">
              <div class="n">{num(@stats.projects)}</div><div class="l">Projects</div>
            </div>
            <div class="team-stat">
              <div class="n">{num(@stats.open_roles)}</div><div class="l">Open roles</div>
            </div>
            <div class="team-stat">
              <div class="n">{num(@stats.shipping)}</div><div class="l">Shipping this week</div>
            </div>
          </div>
        </section>
        <section :if={@related != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="sparkles">Related</.hlabel><span class="mono muted">auto</span>
          </div>
          <% top = @related |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 1 end) %>
          <.link :for={{g, n} <- @related} navigate={~p"/g/#{g.slug}"} class="genre-row">
            <span class="gname">{String.downcase(g.name)}</span>
            <span class={["gbar", g.color == "ochre" && "ochre", g.color == "terra" && "terra"]}><span style={"width:#{round(n / top * 100)}%"}></span></span>
            <span class="gcount">{n}</span>
          </.link>
        </section>
      </:rail>
    </Layouts.app>
    """
  end
end
