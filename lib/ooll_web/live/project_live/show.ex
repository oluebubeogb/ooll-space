defmodule OollWeb.ProjectLive.Show do
  @moduledoc "A project page: hero, inputs stream with All/Contributors/Community filter, join requests."
  use OollWeb, :live_view

  alias Ooll.{Projects, Inputs, Feeds, Investors, RateLimit}
  alias OollWeb.LiveHooks

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    user = LiveHooks.current_user(socket)

    case Projects.get_project_by_slug(slug) do
      nil ->
        raise OollWeb.NotFound

      %{hidden_at: h} when not is_nil(h) and not (is_map(user) and user.is_admin) ->
        raise OollWeb.NotFound

      project ->
        if connected?(socket) do
          Projects.subscribe(project.id)
          Feeds.bump_project(user && user.id, project.id, :view)
        end

        {:ok,
         socket
         |> assign(:project_id, project.id)
         |> load_project(project)
         |> LiveHooks.track("project", [project.id])
         |> assign(join_open: false, join_role: nil, report_open: false)}
    end
  end

  defp load_project(socket, project) do
    user = LiveHooks.current_user(socket)
    project = Projects.with_viewer(project, user)
    links = project.links

    gh = Enum.find(links, &(&1.kind == "github"))
    site = Enum.find(links, &(&1.kind != "github"))

    socket
    |> assign(
      project: project,
      page_title: project.title,
      contributors: Projects.contributors(project),
      roles: Projects.roles_with_counts(project),
      counts: Inputs.filter_counts(project.id),
      pending: Projects.pending_request(project, user),
      requests:
        if(Projects.can_edit?(project, user),
          do: Projects.list_pending_requests(project),
          else: []
        ),
      can_edit: Projects.can_edit?(project, user),
      watching: !!user && MapSet.member?(Investors.watching_ids(user.id), project.id),
      gh: gh,
      site: site,
      meta: %{
        title: "#{project.title} · #{project.pitch}" |> String.slice(0, 90),
        description: project.pitch,
        image: project.cover_key && Ooll.Media.url(project.cover_key, :cover, 1280),
        url: OollWeb.Endpoint.url() <> "/p/#{project.slug}"
      }
    )
  end

  @impl true
  def handle_params(params, _url, socket) do
    filter = if params["f"] in ~w(contributors community), do: params["f"], else: "all"

    join_open = params["join"] not in [nil, ""] and socket.assigns.project.viewer_role == nil

    join_role =
      case Integer.parse(params["join"] || "") do
        {id, ""} -> Enum.find(socket.assigns.roles, &(&1.id == id))
        _ -> nil
      end

    {:noreply,
     socket
     |> assign(
       filter: filter,
       cursor: nil,
       more: true,
       join_open: join_open,
       join_role: join_role
     )
     |> stream(:inputs, [], reset: true)
     |> load_inputs()}
  end

  defp load_inputs(%{assigns: %{more: false}} = socket), do: socket

  defp load_inputs(socket) do
    user = LiveHooks.current_user(socket)

    {inputs, cursor} =
      Inputs.list_project_inputs(
        socket.assigns.project.id,
        socket.assigns.filter,
        socket.assigns.cursor,
        user && user.id
      )

    socket
    |> LiveHooks.track("input", Enum.map(inputs, & &1.id))
    |> stream(:inputs, inputs)
    |> assign(
      cursor: cursor,
      more: cursor != nil,
      empty: is_nil(socket.assigns.cursor) and inputs == []
    )
  end

  @impl true
  def handle_event("load-more", _, socket), do: {:noreply, load_inputs(socket)}

  def handle_event("open-join", params, socket) do
    case LiveHooks.current_user(socket) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:info, "Log in to ask to join")
         |> push_navigate(to: ~p"/users/log-in")}

      _ ->
        role =
          params["role"] && Enum.find(socket.assigns.roles, &(to_string(&1.id) == params["role"]))

        {:noreply, assign(socket, join_open: true, join_role: role)}
    end
  end

  def handle_event("close-join", _, socket) do
    {:noreply,
     socket |> assign(join_open: false) |> push_patch(to: ~p"/p/#{socket.assigns.project.slug}")}
  end

  def handle_event("join", %{"join" => attrs}, socket) do
    user = LiveHooks.current_user(socket)

    with :ok <- RateLimit.check(:join, user.id),
         {:ok, _} <- Projects.request_to_join(socket.assigns.project, user, attrs) do
      {:noreply,
       socket
       |> assign(
         join_open: false,
         pending: Projects.pending_request(socket.assigns.project, user)
       )
       |> put_flash(
         :info,
         "Request sent. #{socket.assigns.project.owner.name} will get a notification."
       )}
    else
      {:error, :already_member} ->
        {:noreply, put_flash(socket, :info, "You're already on this project.")}

      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :error, "Too many requests, try again later.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply,
         socket |> assign(join_open: false) |> put_flash(:info, "You already asked to join.")}
    end
  end

  def handle_event("decide", %{"id" => id, "d" => d}, socket) do
    user = LiveHooks.current_user(socket)
    req = Ooll.Repo.get!(Ooll.Projects.JoinRequest, id)

    case Projects.decide_request(user, req, if(d == "accept", do: :accept, else: :decline)) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load_project(Projects.get_project_by_slug(socket.assigns.project.slug))
         |> put_flash(
           :info,
           if(d == "accept", do: "Added as a contributor.", else: "Request declined.")
         )}

      _ ->
        {:noreply, put_flash(socket, :error, "Couldn't update that request.")}
    end
  end

  def handle_event("watch", _, socket) do
    user = LiveHooks.current_user(socket)

    if user do
      on = Investors.toggle(user.id, socket.assigns.project.id)

      {:noreply,
       socket
       |> assign(watching: on)
       |> put_flash(:info, if(on, do: "Added to your watchlist", else: "Removed from watchlist"))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("report", %{"report" => attrs}, socket) do
    user = LiveHooks.current_user(socket)

    if user && RateLimit.check(:report, user.id) == :ok do
      Ooll.Moderation.report(
        user,
        Map.merge(attrs, %{"subject_type" => "project", "subject_id" => socket.assigns.project.id})
      )
    end

    {:noreply,
     socket |> assign(report_open: false) |> put_flash(:info, "Thanks, an admin will review it.")}
  end

  def handle_event("toggle-report", _, socket),
    do: {:noreply, update(socket, :report_open, &(!&1))}

  @impl true
  def handle_info({:input_posted, input}, socket) do
    input = hd(Inputs.get_many([input.id], LiveHooks.current_user(socket).id))

    {:noreply,
     socket
     |> put_flash(:info, "Posted. Its link is ooll.space/#{input.short_id}")
     |> stream_insert(:inputs, input, at: 0)}
  end

  def handle_info({:new_input, id}, socket) do
    user = LiveHooks.current_user(socket)

    case Inputs.get_many([id], user && user.id) do
      [i] ->
        show? =
          socket.assigns.filter == "all" or
            (socket.assigns.filter == "contributors" and i.author_role != "community") or
            (socket.assigns.filter == "community" and i.author_role == "community")

        socket = assign(socket, counts: Inputs.filter_counts(socket.assigns.project.id))

        if show?,
          do:
            {:noreply,
             socket |> LiveHooks.track("input", [id]) |> stream_insert(:inputs, i, at: 0)},
          else: {:noreply, socket}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_info({event, _id}, socket)
      when event in [:project_updated, :members_updated, :genres_updated] do
    {:noreply, load_project(socket, Projects.get_project_by_slug(socket.assigns.project.slug))}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp stream_cls("owner"), do: "owner"
  defp stream_cls("contributor"), do: "contrib"
  defp stream_cls(_), do: "comm"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} shell={:two}>
      <div class="crumb">
        <.link navigate={~p"/"} aria-label="Back"><.ico name="back" class="icon-14" /></.link><.link navigate={
          ~p"/"
        }>Home</.link>
        <%= if g = List.first(@project.genres) do %>
          <span class="mono">/</span><.link
            class={"c-#{g.color}"}
            style="font-weight:600"
            navigate={~p"/g/#{g.slug}"}
          >{g.name}</.link>
        <% end %>
        <span class="mono">/</span><span class="semi fg2">{@project.title}</span>
      </div>

      <section class="card proj2-hero">
        <img
          :if={@project.cover_key}
          src={Ooll.Media.url(@project.cover_key, :cover, 1280)}
          alt=""
          style="width:100%;aspect-ratio:3/1;object-fit:cover;border-radius:10px;margin-bottom:14px;border:1px solid var(--line)"
        />
        <div class="hero-top">
          <div class="grow">
            <div class="post-head">
              <.av user={@project.owner} size="av-sm" /><.uname user={@project.owner} />
              <span :if={@project.location} class="sep">·</span><span :if={@project.location}>{@project.location}</span>
              <span class="sep">·</span><span>{started(@project.inserted_at)}</span>
            </div>
            <div class="plinkrow" style="margin-top:10px">
              <h1 class="post-title" style="margin:0;display:inline-flex;align-items:center">
                {@project.title}<.vb kind={project_badge(@project)} />
              </h1>
              <span :if={@project.version_tag} class="tag tag-ver">{@project.version_tag}</span>
              <.stage_tag stage={@project.stage} />
              <span :if={@project.hot > 0 and @project.likes_count >= 10} class="tag tag-trend">trending</span>
              <span :if={@project.hidden_at} class="tag tag-trend">hidden</span>
            </div>
          </div>
          <div class="hero-actions">
            <.react
              type="project"
              id={@project.id}
              likes={@project.likes_count}
              dislikes={@project.dislikes_count}
              mine={@project.my_reaction}
              size="lg"
            />
            <%= cond do %>
              <% @can_edit -> %>
                <.link navigate={~p"/p/#{@project.slug}/edit"} class="btn btn-ghost btn-lg"><.ico
                  name="edit"
                  class="icon-14"
                /> Edit</.link>
              <% @project.viewer_role -> %>
                <span class="tag tag-open">you're a {@project.viewer_role}</span>
              <% @pending -> %>
                <span class="btn btn-soft btn-lg" aria-disabled="true"><.ico
                  name="clock"
                  class="icon-14"
                /> Request pending</span>
              <% true -> %>
                <button type="button" class="btn btn-ghost btn-lg" phx-click="open-join"><.ico
                  name="fork"
                  class="icon-14"
                /> Collaborate</button>
                <button type="button" class="btn btn-primary btn-lg" phx-click="open-join">Request to join</button>
            <% end %>
            <button
              :if={@current_scope}
              type="button"
              class={["btn btn-ghost btn-lg watch-btn", @watching && "on"]}
              phx-click="watch"
              aria-label="Watchlist"
            >
              <.ico name="star" class="icon-14" />
            </button>
          </div>
        </div>
        <p class="hero-pitch" style="margin-top:12px">{@project.pitch}</p>
        <div class="tagrow">
          <.genre_tags genres={@project.genres} />
          <span :if={@roles != []}><.looking roles={@roles} project={@project} /></span>
        </div>
        <div class="big-counts">
          <div class="bc">
            <div class="n">{num(@project.inputs_count)}</div><div class="l">Inputs</div>
          </div>
          <div class="bc">
            <div class="n">{num(@project.threads_count)}</div><div class="l">Threads</div>
          </div>
          <div class="bc">
            <div class="n">{num(@project.contributors_count)}</div><div class="l">Contributors</div>
          </div>
          <div class="bc">
            <div class="n">{num(@project.likes_count)}</div><div class="l">Likes</div>
          </div>
          <span class="grow"></span>
          <a
            :if={@gh}
            class="btn btn-soft ext"
            href={@gh.url}
            target="_blank"
            rel="noopener noreferrer"
          ><.ico name="gh" class="icon-14" /> {host(@gh.url)}</a>
          <a
            :if={@site}
            class="btn btn-soft ext"
            href={@site.url}
            target="_blank"
            rel="noopener noreferrer"
          ><.ico name="link" class="icon-14" /> {host(@site.url)}</a>
        </div>
      </section>

      <section
        :if={(@project.description || "") != "" or length(@project.links) > 0}
        class="card"
        style="padding:16px 20px;margin-bottom:14px"
      >
        <div class="rail-head">
          <.hlabel icon="info">About</.hlabel>
        </div>
        <div :if={(@project.description || "") != ""} class="md post-body">
          {raw(Ooll.Markdown.to_html(@project.description))}
        </div>
        <div :if={@project.links != []} class="fgrid two" style="margin-top:12px">
          <.link_card :for={l <- @project.links} link={l} />
        </div>
      </section>

      <div class="filterbar">
        <.hlabel icon="layers">Inputs</.hlabel>
        <div class="seg" role="tablist">
          <.link patch={~p"/p/#{@project.slug}"} class={@filter == "all" && "on"}><.ico
            name="layers"
            class="icon-14"
          /> All <i>{@counts["all"]}</i></.link>
          <.link
            patch={~p"/p/#{@project.slug}?f=contributors"}
            class={@filter == "contributors" && "on"}
          ><.ico name="users" class="icon-14" /> Contributors <i>{@counts["contributors"]}</i></.link>
          <.link patch={~p"/p/#{@project.slug}?f=community"} class={@filter == "community" && "on"}><.ico
            name="globe"
            class="icon-14"
          /> Community <i>{@counts["community"]}</i></.link>
        </div>
      </div>

      <.live_component
        :if={@current_scope}
        module={OollWeb.InputComposer}
        id="composer"
        user={@current_scope.user}
        project={@project}
      />
      <.link
        :if={!@current_scope}
        navigate={~p"/users/log-in"}
        class="card post-composer"
        style="display:flex"
      >
        <span class="av av-c0">?</span><div class="box">
          Log in to post an input to {@project.title}. Anyone can, owner, contributors and the community.
        </div>
      </.link>

      <div class="spine-note">
        <span><i></i>owner</span><span><i class="o"></i>contributor</span><span><i class="t"></i>community</span>
      </div>
      <div id="inputs" class="stream" phx-update="stream" phx-viewport-bottom={@more && "load-more"}>
        <div
          :for={{dom_id, i} <- @streams.inputs}
          id={dom_id}
          class={["item", stream_cls(i.author_role)]}
        >
          <.input_card input={i} id={"c-" <> dom_id} />
        </div>
      </div>
      <.endless
        more={@more}
        label="Loading more inputs…"
        empty={@empty}
        empty_text="No inputs here yet."
      />

      <:rail>
        <section :if={@requests != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="userplus">Join requests</.hlabel><span class="tag tag-open">{length(
              @requests
            )}</span>
          </div>
          <div :for={r <- @requests} class="role-item">
            <div class="row gap8"><.av user={r.user} size="av-sm" /><.uname user={r.user} /></div>
            <div class="role-sub mt4">
              {(r.project_role && r.project_role.title) || "Collaborator"} · {ago_long(r.inserted_at)}
            </div>
            <p :if={r.message} class="t-sm fg2 mt4">{r.message}</p>
            <div class="row gap8 mt8">
              <button
                type="button"
                class="btn btn-primary"
                phx-click="decide"
                phx-value-id={r.id}
                phx-value-d="accept"
              >Accept</button>
              <button
                type="button"
                class="btn btn-ghost"
                phx-click="decide"
                phx-value-id={r.id}
                phx-value-d="decline"
              >Decline</button>
              <.link class="btn btn-ghost" navigate={~p"/messages/to/#{r.user.username}"}><.ico
                name="message"
                class="icon-14"
              /></.link>
            </div>
          </div>
        </section>
        <section :if={@roles != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="userplus">Looking for</.hlabel><span class="tag tag-open">{length(@roles)} open</span>
          </div>
          <div :for={r <- @roles} class="role-item">
            <div class="role-title">{r.title}</div>
            <div :if={r.detail} class="role-sub">{r.detail}</div>
            <div :if={r.pending_count > 0} class="t-xs muted mt6">
              {r.pending_count} request{if r.pending_count > 1, do: "s"} in review
            </div>
          </div>
          <button
            :if={!@can_edit && !@project.viewer_role && !@pending}
            type="button"
            class="btn btn-primary btn-lg"
            style="width:100%;margin-top:12px"
            phx-click="open-join"
          >Request to join</button>
        </section>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="users">Contributors</.hlabel><span class="mono muted">{length(
              @contributors
            )}</span>
          </div>
          <.link :for={m <- @contributors} class="member" navigate={~p"/u/#{m.user.username}"}>
            <.av user={m.user} size="av-sm" />
            <div>
              <div class="nm">{m.user.name}<.vb kind={user_badge(m.user)} /></div><div class="rl2">
                {m.title || m.role} · {m.inputs_count} inputs
              </div>
            </div>
          </.link>
        </section>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="share">Share</.hlabel><span class="mono muted">{display_host()}/p/{@project.slug}</span>
          </div>
          <.share_row
            url={"#{base_url()}/p/#{@project.slug}"}
            title={@project.title <> " on ooll.space"}
          />
        </section>
        <div class="row gap8" style="justify-content:flex-end">
          <button
            :if={@current_scope}
            type="button"
            class="btn btn-ghost"
            phx-click="toggle-report"
            style="height:28px"
          ><.ico name="flag" class="icon-12" /> Report</button>
        </div>
      </:rail>
    </Layouts.app>

    <div :if={@join_open} class="modal-root" phx-window-keydown="close-join" phx-key="escape">
      <div class="modal-backdrop" phx-click="close-join"></div>
      <div class="modal" role="dialog" aria-modal="true" aria-labelledby="join-title">
        <div class="modal-head">
          <h2 class="h-label" id="join-title">
            <.ico name="fork" class="icon-14" /><span>Collaborate on {@project.title}</span>
          </h2>
          <button type="button" class="btn-icon" phx-click="close-join" aria-label="Close"><.ico name="close" /></button>
        </div>
        <.form for={%{}} as={:join} phx-submit="join" class="fgrid">
          <div :if={@roles != []} class="field">
            <label for="join-role"><.ico name="userplus" class="icon-14" />Role</label>
            <select id="join-role" name="join[project_role_id]" class="select">
              <option value="">Any way I can help</option>
              <option :for={r <- @roles} value={r.id} selected={@join_role && @join_role.id == r.id}>
                {r.title}
              </option>
            </select>
          </div>
          <div class="field">
            <label for="join-msg"><.ico name="message" class="icon-14" />Message to {@project.owner.name}</label>
            <textarea
              id="join-msg"
              name="join[message]"
              class="textarea"
              rows="4"
              maxlength="1000"
              placeholder="What you'd bring, links to your work, and how much time you have."
            ></textarea>
          </div>
          <div class="row gap8" style="justify-content:flex-end">
            <button type="button" class="btn btn-ghost" phx-click="close-join">Cancel</button>
            <button class="btn btn-primary" phx-disable-with="Sending…">Send request</button>
          </div>
        </.form>
      </div>
    </div>

    <div :if={@report_open} class="modal-root">
      <div class="modal-backdrop" phx-click="toggle-report"></div>
      <div class="modal" role="dialog" aria-modal="true">
        <div class="modal-head">
          <h2 class="h-label">
            <.ico name="flag" class="icon-14" /><span>Report {@project.title}</span>
          </h2>
        </div>
        <.form for={%{}} as={:report} phx-submit="report" class="fgrid">
          <select name="report[reason]" class="select">
            <option :for={r <- Ooll.Moderation.Report.reasons()} value={r}>
              {String.capitalize(r)}
            </option>
          </select>
          <textarea
            name="report[details]"
            class="textarea"
            rows="3"
            placeholder="Anything we should know (optional)"
          ></textarea>
          <div class="row gap8" style="justify-content:flex-end">
            <button type="button" class="btn btn-ghost" phx-click="toggle-report">Cancel</button><button class="btn btn-danger">Report</button>
          </div>
        </.form>
      </div>
    </div>
    """
  end
end
