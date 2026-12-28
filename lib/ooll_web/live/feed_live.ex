defmodule OollWeb.FeedLive do
  @moduledoc "Home: For you (personalised by what you visit), Trending, New. Endless scroll."
  use OollWeb, :live_view

  alias Ooll.{Feeds, Projects, Genres, Spaces}
  alias OollWeb.LiveHooks

  @impl true
  def mount(_params, _session, socket) do
    user = LiveHooks.current_user(socket)
    if connected?(socket), do: Phoenix.PubSub.subscribe(Ooll.PubSub, "feed:new")

    {:ok,
     socket
     |> stream_configure(:items, dom_id: fn {t, x} -> "#{t}-#{x.id}" end)
     |> assign(:rail, rail(user))
     |> assign(:fresh, 0)}
  end

  @impl true
  def handle_params(_params, _url, socket) do
    tab = socket.assigns.live_action

    title =
      %{for_you: "For you", trending: "Trending", new: "New"}[tab]

    {:noreply,
     socket
     |> assign(page_title: title, tab: tab, cursor: nil, more: true, fresh: 0)
     |> stream(:items, [], reset: true)
     |> load_page()}
  end

  defp load_page(%{assigns: %{more: false}} = socket), do: socket

  defp load_page(socket) do
    user = LiveHooks.current_user(socket)
    viewer_id = user && user.id

    {items, cursor} =
      Feeds.page(socket.assigns.tab, cursor: socket.assigns.cursor, viewer_id: viewer_id)

    hydrated = Feeds.hydrate(items, viewer_id)

    socket
    |> LiveHooks.track("input", for({:input, i} <- hydrated, do: i.id))
    |> LiveHooks.track("project", for({:project, p} <- hydrated, do: p.id))
    |> stream(:items, hydrated)
    |> assign(
      cursor: cursor,
      more: cursor != nil,
      empty: socket.assigns[:cursor] == nil and hydrated == []
    )
  end

  @impl true
  def handle_event("load-more", _, socket), do: {:noreply, load_page(socket)}

  def handle_event("show-fresh", _, socket) do
    {:noreply, push_patch(socket, to: path(socket.assigns.tab))}
  end

  @impl true
  def handle_info({:new_input, id}, socket) do
    user = LiveHooks.current_user(socket)

    case socket.assigns.tab do
      :new ->
        items = Feeds.hydrate([%{type: "input", id: id}], user && user.id)

        {:noreply, socket |> LiveHooks.track("input", [id]) |> stream(:items, items, at: 0)}

      _ ->
        {:noreply, update(socket, :fresh, &(&1 + 1))}
    end
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp path(:for_you), do: ~p"/"
  defp path(:trending), do: ~p"/trending"
  defp path(:new), do: ~p"/latest"

  defp rail(user) do
    frequented = Projects.frequented(user && user.id, 3)
    today = Projects.inputs_today(Enum.map(frequented, & &1.id))

    spaces =
      Spaces.list_public(3)
      |> Enum.map(fn s -> {s, OollWeb.Presence.list("space_presence:#{s.id}") |> map_size()} end)

    %{frequented: frequented, today: today, genres: Genres.top_genres(5), spaces: spaces}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active={if @tab == :trending, do: "trending", else: "home"}
    >
      <div class="feedbar">
        <div class="tabs" role="tablist">
          <.link patch={~p"/"} class={["tab", @tab == :for_you && "active"]} role="tab"><.ico
            name="sparkles"
            class="icon-14"
          /> For you</.link>
          <.link patch={~p"/trending"} class={["tab", @tab == :trending && "active"]} role="tab"><.ico
            name="flame"
            class="icon-14"
          /> Trending</.link>
          <.link patch={~p"/latest"} class={["tab", @tab == :new && "active"]} role="tab"><.ico
            name="clock"
            class="icon-14"
          /> New</.link>
        </div>
        <span :if={@tab == :for_you} class="hint"><.ico name="eye" class="icon-12" />
        Based on what you visit</span>
        <span :if={@tab == :trending} class="hint"><.ico name="flame" class="icon-12" />
        Likes, with time decay</span>
        <span :if={@tab == :new} class="hint"><.ico name="clock" class="icon-12" /> Newest first, live</span>
      </div>
      <span :if={@tab == :for_you} class="hint m-hint"><.ico name="eye" class="icon-12" />
      Based on what you visit</span>
      <button
        :if={@fresh > 0}
        type="button"
        class="btn btn-soft"
        style="margin:0 auto 10px;display:flex"
        phx-click="show-fresh"
      >
        <.ico name="arrow" class="icon-14" /> {@fresh} new input{if @fresh > 1, do: "s"}
      </button>
      <div
        id="feed"
        class="feed"
        style="gap:12px"
        phx-update="stream"
        phx-viewport-bottom={@more && "load-more"}
      >
        <%= for {dom_id, item} <- @streams.items do %>
          <%= case item do %>
            <% {:input, i} -> %>
              <.input_card input={i} id={dom_id} />
            <% {:project, p} -> %>
              <.project_card project={p} id={dom_id} />
            <% {:activity, a} -> %>
              <.activity_card activity={a} id={dom_id} />
          <% end %>
        <% end %>
      </div>
      <.endless
        more={@more}
        label="Loading more…"
        empty={@empty}
        empty_text="No inputs yet. Be the first to post one."
      />

      <:rail>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="history">
              {if @current_scope, do: "Because you visit", else: "Trending projects"}
            </.hlabel><span class="mono muted">auto</span>
          </div>
          <.link :for={p <- @rail.frequented} class="rail-link" navigate={~p"/p/#{p.slug}"}>
            <.pj_av name={p.title} color={p.avatar_color} />
            <div>
              <div class="t">{p.title}<.vb kind={project_badge(p)} /></div><div class="s">
                {num(p.inputs_count)} inputs · {num(p.threads_count)} threads
              </div>
            </div>
            <span :if={(@rail.today[p.id] || 0) > 0} class="new">+{@rail.today[p.id]} today</span>
          </.link>
          <div :if={@rail.frequented == []} class="t-sm muted">Projects you visit show up here.</div>
        </section>
        <section :if={@rail.genres != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="hash">Top genres</.hlabel><span class="mono muted">auto</span>
          </div>
          <div :for={g <- @rail.genres} class="genre-line">
            <.link class={"c-#{g.color}"} navigate={~p"/g/#{g.slug}"}>{g.name}</.link><span>{g.projects_count}</span>
          </div>
        </section>
        <section :if={@rail.spaces != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="spaces">Active Spaces</.hlabel><span class="mono muted">{length(
              @rail.spaces
            )}</span>
          </div>
          <.link :for={{s, online} <- @rail.spaces} class="rail-link" navigate={~p"/s/#{s.slug}"}>
            <.pj_av name={s.name} color={s.avatar_color} />
            <div>
              <div class="t">{s.name}<.vb kind={s.verified && "org"} /></div><div class="s">
                {num(s.members_count)} members · {online} online
              </div>
            </div>
          </.link>
        </section>
      </:rail>
    </Layouts.app>
    """
  end
end
