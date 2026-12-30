defmodule OollWeb.SearchComponent do
  @moduledoc "Global search box (Postgres full-text): projects, inputs, people, Spaces."
  use OollWeb, :live_component

  @impl true
  def mount(socket), do: {:ok, assign(socket, q: "", results: nil)}

  @impl true
  def update(assigns, socket), do: {:ok, assign(socket, id: assigns.id)}

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    q = String.trim(q)

    results =
      if String.length(q) < 2 do
        nil
      else
        %{
          projects: Ooll.Projects.search(q, 4),
          inputs: Ooll.Inputs.search(q, 4),
          people: Ooll.Accounts.search_users(q, 4),
          profiles: Ooll.GitHub.Discovery.search_profiles(q, 4),
          spaces: Ooll.Spaces.search(q, 3)
        }
      end

    {:noreply, assign(socket, q: q, results: results)}
  end

  def handle_event("go", %{"q" => q}, socket) do
    {:noreply, push_navigate(socket, to: ~p"/search?#{[q: q]}")}
  end

  def handle_event("close", _, socket), do: {:noreply, assign(socket, results: nil)}

  @impl true
  def render(assigns) do
    ~H"""
    <form
      id={"#{@id}-form"}
      class="search"
      role="search"
      phx-change="search"
      phx-submit="go"
      phx-target={@myself}
      phx-click-away="close"
    >
      <.ico name="search" class="icon-14" />
      <input
        id="global-search"
        name="q"
        value={@q}
        type="search"
        autocomplete="off"
        placeholder="Search projects, inputs, people, Spaces…"
        phx-debounce="250"
        aria-label="Search"
      />
      <kbd>/</kbd>
      <div :if={@results} class="search-pop">
        <%= if Enum.all?(Map.values(@results), &(&1 == [])) do %>
          <div class="empty" style="padding:16px">No matches for “{@q}”</div>
        <% end %>
        <div :if={@results.projects != []} class="grp">Projects</div>
        <.link :for={p <- @results.projects} navigate={~p"/p/#{p.slug}"}>
          <.pj_av name={p.title} color={p.avatar_color} />
          <div>
            <div>{p.title}</div><div class="s2">{p.pitch |> String.slice(0, 70)}</div>
          </div>
        </.link>
        <div :if={@results.inputs != []} class="grp">Inputs</div>
        <.link :for={i <- @results.inputs} navigate={"/" <> i.short_id}>
          <.ico name="layers" class="icon-14" />
          <div>
            <div>{i.title}</div><div class="s2 mono">{i.short_id} · {i.project.title}</div>
          </div>
        </.link>
        <div :if={@results.people != []} class="grp">People</div>
        <.link :for={u <- @results.people} navigate={~p"/u/#{u.username}"}>
          <.av user={u} size="av-sm" />
          <div>
            <div style="display:flex;align-items:center">{u.name}<.vb kind={user_badge(u)} /></div><div class="s2">
              @{u.username}
            </div>
          </div>
        </.link>
        <div :if={@results.profiles != []} class="grp">GitHub profiles</div>
        <.link :for={p <- @results.profiles} navigate={~p"/u/#{p.login}"}>
          <.pj_av name={p.name || p.login} color="c0" class="av av-sm" />
          <div>
            <div style="display:flex;align-items:center">{p.name || p.login}<.vb kind="unclaimed" /></div><div class="s2">
              @{p.login}
            </div>
          </div>
        </.link>
        <div :if={@results.spaces != []} class="grp">Spaces</div>
        <.link :for={s <- @results.spaces} navigate={~p"/s/#{s.slug}"}>
          <.pj_av name={s.name} color={s.avatar_color} class="sp-ico" />
          <div>
            <div>{s.name}</div><div class="s2">{num(s.members_count)} members</div>
          </div>
        </.link>
      </div>
    </form>
    """
  end
end
