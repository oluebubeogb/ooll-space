defmodule OollWeb.GenreLive.Index do
  @moduledoc "All genres, inferred from what people write. Each links to its ranked page."
  use OollWeb, :live_view

  alias Ooll.{Genres, Projects}

  @impl true
  def mount(_params, _session, socket) do
    genres = Genres.list_genres()
    max = genres |> Enum.map(& &1.projects_count) |> Enum.max(fn -> 1 end) |> max(1)

    tops =
      Map.new(genres, fn g ->
        {g.id, Projects.get_many(Projects.top_in_genre(g.id, 0, 3), nil)}
      end)

    {:ok, assign(socket, page_title: "Genres", genres: genres, max: max, tops: tops)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="genres">
      <div class="page-lead">
        <div class="path-mono">genres</div>
        <.hlabel icon="hash" tag="h1">Genres</.hlabel>
        <p>
          Nobody picks a genre here. They're inferred from each pitch, its inputs and the discussion around it, and they shift as a project grows.
        </p>
      </div>
      <div class="genre-grid">
        <.link :for={g <- @genres} navigate={~p"/g/#{g.slug}"} class="card genre-card">
          <div class="row between">
            <span class="gname-lg" style={"--gc:var(--c-#{g.color})"}><.ico
              name={OollWeb.Icons.genre_icon(g)}
              class="icon-14 gico"
            />{g.name}</span>
            <span class="mono muted">{g.projects_count}</span>
          </div>
          <span class="gbar"><span style={"width:#{round(g.projects_count / @max * 100)}%"}></span></span>
          <p :if={g.description} class="t-sm fg2">{g.description}</p>
          <div :if={@tops[g.id] != []} class="genre-tops">
            <span :for={{p, i} <- Enum.with_index(@tops[g.id], 1)} class="t-xs"><span class="mono muted">0{i}</span> {p.title}</span>
          </div>
        </.link>
      </div>
      <:rail>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="info">How genres work</.hlabel>
          </div>
          <p class="t-sm fg2">
            A classifier reads the description, inputs and comment threads, then scores each genre. Top picks show as coloured tags on every project.
          </p>
          <p class="t-sm fg2 mt8">
            Genre pages rank projects by recent momentum and how strongly they fit.
          </p>
        </section>
      </:rail>
    </Layouts.app>
    """
  end
end
