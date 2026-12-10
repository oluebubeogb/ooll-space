defmodule OollWeb.ProfileLive do
  @moduledoc "A person's profile: stats, input heatmap, built/contributing projects, inputs stream."
  use OollWeb, :live_view

  alias Ooll.{Accounts, Inputs, Projects, Feeds}
  alias OollWeb.LiveHooks

  @page 10

  @impl true
  def mount(%{"username" => username}, _session, socket) do
    viewer = LiveHooks.current_user(socket)
    user = Accounts.get_user_by_username(username) || raise OollWeb.NotFound
    if user.banned_at && !(viewer && viewer.is_admin), do: raise(OollWeb.NotFound)

    if connected?(socket) && viewer && viewer.id != user.id,
      do: Feeds.bump(viewer.id, "user", user.id, :view)

    built = Projects.projects_built_by(user)
    contributing = Projects.projects_contributing(user)

    {:ok,
     socket
     |> assign(
       user: user,
       me?: viewer && viewer.id == user.id,
       built: built,
       contributing: contributing,
       heat: heat_cells(Inputs.heatmap(user.id, 26)),
       page_title: "#{user.name} (@#{user.username})",
       offset: 0,
       more: true,
       meta: %{
         title: "#{user.name} on ooll.space",
         description: user.headline || user.bio || "#{user.name} builds in public on ooll.space",
         image: user.avatar_key && Ooll.Media.url(user.avatar_key, :avatar, 256),
         type: "profile"
       }
     )
     |> stream(:inputs, [])
     |> load()}
  end

  defp load(%{assigns: %{more: false}} = socket), do: socket

  defp load(socket) do
    viewer = LiveHooks.current_user(socket)
    a = socket.assigns
    fetched = Inputs.list_by_author(a.user.id, a.offset, viewer && viewer.id, @page + 1)
    inputs = Enum.take(fetched, @page)

    socket
    |> LiveHooks.track("input", Enum.map(inputs, & &1.id))
    |> stream(:inputs, inputs)
    |> assign(
      offset: a.offset + length(inputs),
      more: length(fetched) > @page,
      empty: a.offset == 0 and inputs == []
    )
  end

  # Pad to whole weeks (columns start on Sunday) and bucket counts into 5 levels.
  defp heat_cells(days) do
    {first, _} = hd(days)
    pad = rem(Date.day_of_week(first), 7)
    total = Enum.reduce(days, 0, fn {_, n}, acc -> acc + n end)
    cells = List.duplicate(nil, pad) ++ Enum.map(days, fn {d, n} -> {d, n, level(n)} end)
    %{cells: cells, total: total, weeks: div(length(cells) + 6, 7)}
  end

  defp level(0), do: 0
  defp level(1), do: 1
  defp level(2), do: 2
  defp level(n) when n <= 4, do: 3
  defp level(_), do: 4

  @impl true
  def handle_event("load-more", _, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_info(_, socket), do: {:noreply, socket}

  attr :p, :any, required: true

  defp mini_proj(assigns) do
    ~H"""
    <article class="card mini-proj" style="box-shadow:none">
      <div class="row between">
        <h3 style="display:flex;align-items:center;font-size:15px;font-weight:600">
          <.link navigate={~p"/p/#{@p.slug}"} class="stretch">{@p.title}</.link><.vb kind={
            project_badge(@p)
          } />
        </h3><.stage_tag stage={@p.stage} />
      </div>
      <p class="t-sm fg2 mt4 clamp-2">{@p.pitch}</p>
      <div :if={@p.genres != []} class="tagrow" style="margin-top:8px">
        <.genre_tags genres={@p.genres} limit={3} inferred={false} />
      </div>
      <div class="pstats" style="margin-top:8px">
        <b>{num(@p.inputs_count)}</b> inputs · <b>{num(@p.threads_count)}</b> threads
      </div>
    </article>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active={if @me?, do: "profile"}
    >
      <section class="card profile-card">
        <div class="profile-head">
          <.av user={@user} size="av-lg" />
          <div class="grow" style="min-width:0">
            <h1 style="display:flex;align-items:center;font-size:16px;font-weight:600">
              {@user.name}<.vb kind={user_badge(@user)} />
            </h1>
            <div class="t-sm muted">
              @{@user.username}{if @user.location, do: " · #{@user.location}"}{if @user.country,
                do: ", #{@user.country}"}
            </div>
            <div :if={@user.headline} class="t-sm fg2 mt4">{@user.headline}</div>
            <div class="row gap6 mt6" style="flex-wrap:wrap">
              <span :if={@user.is_investor} class="tag tag-open">investor</span>
              <span :if={@user.kind == "org"} class="tag tag-watch">organisation</span>
              <span :for={r <- @user.roles} class="chip">{r}</span>
            </div>
          </div>
        </div>
        <p
          :if={@user.bio not in [nil, "", @user.headline]}
          class="post-body"
          style="padding:0 16px 12px"
        >
          {linkify(@user.bio)}
        </p>
        <div :if={extra_skills(@user) != []} class="taglist tl-skills" style="padding:0 16px 12px">
          <span
            :for={{s, i} <- Enum.with_index(extra_skills(@user))}
            class={"tl c-#{Enum.at(~w(green terra ochre teal plum olive), rem(i, 6))}"}
          >{s}</span>
        </div>
        <div :if={@user.links != []} class="row gap8" style="padding:0 16px 12px;flex-wrap:wrap">
          <a
            :for={l <- @user.links}
            class="btn btn-soft ext"
            href={l["url"]}
            target="_blank"
            rel="noopener noreferrer"
          ><.ico name={if host(l["url"]) =~ "github", do: "gh", else: "link"} class="icon-14" /> {l[
            "label"
          ] || host(l["url"])}</a>
        </div>
        <div class="profile-actions">
          <%= if @me? do %>
            <.link navigate={~p"/users/settings"} class="btn btn-ghost btn-lg"><.ico
              name="edit"
              class="icon-14"
            /> Edit profile</.link>
            <.link navigate={~p"/projects/new"} class="btn btn-primary btn-lg"><.ico
              name="plus"
              class="icon-14"
            /> New project</.link>
          <% else %>
            <.link navigate={~p"/messages/to/#{@user.username}"} class="btn btn-primary btn-lg"><.ico
              name="message"
              class="icon-14"
            /> Message</.link>
            <.link
              :if={p = List.first(@built)}
              navigate={~p"/p/#{p.slug}?join=1"}
              class="btn btn-ghost btn-lg"
            ><.ico name="fork" class="icon-14" /> Collaborate</.link>
          <% end %>
        </div>
        <div class="profile-stats">
          <div class="stat-box">
            <div class="n">{num(@user.inputs_count)}</div><div class="l">Inputs</div>
          </div>
          <div class="stat-box">
            <div class="n">{num(@user.threads_count)}</div><div class="l">Threads</div>
          </div>
          <div class="stat-box">
            <div class="n">{length(@built) + length(@contributing)}</div><div class="l">Projects</div>
          </div>
        </div>
      </section>

      <section class="card heatmap-wrap" style="margin:12px 0">
        <div class="between row">
          <.hlabel icon="activity">Inputs</.hlabel><span class="mono muted">{@heat.total} in 26 weeks</span>
        </div>
        <div class="heatmap" style={"grid-template-columns:repeat(#{@heat.weeks}, minmax(6px, 14px))"}>
          <%= for c <- @heat.cells do %>
            <%= if c do %>
              <% {d, n, l} = c %><span
                class={["heat", l > 0 && "h#{l}"]}
                title={"#{n} input#{if n != 1, do: "s"} · #{Calendar.strftime(d, "%d %b %Y")}"}
              ></span>
            <% else %>
              <span class="heat" style="visibility:hidden"></span>
            <% end %>
          <% end %>
        </div>
        <div class="heat-legend">
          Less
          <span class="heat"></span><span class="heat h1"></span><span class="heat h2"></span><span class="heat h3"></span><span class="heat h4"></span>
          More
        </div>
      </section>

      <section :if={@built != []} class="m-only" style="margin:0 0 12px">
        <div class="sortbar">
          <.hlabel icon="package">Built</.hlabel><span class="mono muted">{length(@built)}</span>
        </div>
        <div class="proj-list" style="padding:0 14px;gap:10px">
          <.mini_proj :for={p <- @built} p={p} />
        </div>
      </section>

      <div class="sortbar">
        <.hlabel icon="history">Inputs</.hlabel><span class="mono muted">{num(@user.inputs_count)}</span>
      </div>
      <div id="profile-inputs" class="feed" phx-update="stream" phx-viewport-bottom={@more && "load-more"}>
        <.input_card :for={{dom_id, i} <- @streams.inputs} input={i} id={dom_id} />
      </div>
      <.endless more={@more} empty={@empty} empty_text={"#{@user.name} hasn't posted an input yet."} />

      <:rail>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="package">Built</.hlabel><span class="mono muted">{length(@built)}</span>
          </div>
          <div class="proj-list" style="padding:0">
            <.mini_proj :for={p <- @built} p={p} />
            <p :if={@built == []} class="t-sm muted">No projects yet.</p>
          </div>
        </section>
        <section :if={@contributing != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="fork">Contributing to</.hlabel><span class="mono muted">{length(
              @contributing
            )}</span>
          </div>
          <div class="proj-list" style="padding:0">
            <.mini_proj :for={p <- @contributing} p={p} />
          </div>
        </section>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="share">Share</.hlabel>
          </div>
          <.share_row url={"#{base_url()}/u/#{@user.username}"} title={"#{@user.name} on ooll.space"} />
        </section>
      </:rail>
    </Layouts.app>
    """
  end

  defp extra_skills(user), do: (user.skills || []) -- (user.roles || [])
end
