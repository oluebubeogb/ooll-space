defmodule OollWeb.InputLive.Show do
  @moduledoc "The full page for one input at ooll.space/<short_id>, with its endless thread."
  use OollWeb, :live_view

  alias Ooll.{Inputs, Threads, Feeds, Projects, RateLimit, Meetings}
  alias OollWeb.{LiveHooks, CommentTree}

  @impl true
  def mount(%{"short_id" => sid} = params, _session, socket) do
    user = LiveHooks.current_user(socket)

    with true <- Ooll.ShortId.valid?(sid),
         %{} = input <- Inputs.get_by_short_id(sid),
         input = hd(Inputs.with_viewer([input], user && user.id)),
         true <- (is_nil(input.hidden_at) or (user && user.is_admin)) || false do
      if connected?(socket) do
        Threads.subscribe(input.id)
        Feeds.bump_project(user && user.id, input.project_id, :view)
      end

      focus =
        case params["comment_id"] && Integer.parse(params["comment_id"]) do
          {cid, ""} -> Threads.subtree(cid, user && user.id)
          _ -> nil
        end

      if params["comment_id"] && (is_nil(focus) or focus.input_id != input.id),
        do: raise(OollWeb.NotFound)

      project = Projects.with_viewer(input.project, user)
      first = List.first(input.images)

      {:ok,
       socket
       |> assign(
         input: input,
         project: project,
         focus: focus,
         roles: Threads.member_ids(input),
         more_from: Inputs.more_from_project(input.project_id, input.id, 4),
         day: Inputs.day_number(input, input.project),
         can_edit: user && Inputs.can_edit?(input, user),
         pending: Projects.pending_request(project, user),
         live_meetings: if(user, do: Meetings.live_for_user(user), else: []),
         sort: "top",
         offset: 0,
         more: true,
         roots: MapSet.new(),
         reply_error: nil,
         report_open: false,
         confirm_delete: false,
         page_title: "#{input.title} · #{input.project.title}",
         meta: %{
           title: "#{input.title} · #{input.project.title}",
           description: Ooll.Markdown.excerpt(input.body, 200) |> blank_to(input.project.pitch),
           image:
             (first && Ooll.Media.og_url(first.key)) ||
               (input.project.cover_key && Ooll.Media.og_url(input.project.cover_key)),
           url: OollWeb.UI.short_url(input.short_id),
           type: "article"
         }
       )
       |> LiveHooks.track("input", [input.id])
       |> LiveHooks.track("project", [project.id])
       |> stream(:comments, [])
       |> then(fn s -> if focus, do: track_tree(s, focus), else: load_comments(s) end)}
    else
      _ -> raise OollWeb.NotFound
    end
  end

  defp blank_to("", other), do: other
  defp blank_to(v, _), do: v

  defp track_tree(socket, node) do
    LiveHooks.track(socket, "comment", ids(node))
  end

  defp ids(node), do: [node.id | Enum.flat_map(node.replies, &ids/1)]

  defp load_comments(%{assigns: %{more: false}} = socket), do: socket

  defp load_comments(socket) do
    user = LiveHooks.current_user(socket)
    a = socket.assigns
    {page, more} = Threads.list_top_level(a.input.id, a.sort, a.offset, user && user.id)

    socket
    |> LiveHooks.track("comment", Enum.flat_map(page, &ids/1))
    |> stream(:comments, page)
    |> assign(
      offset: a.offset + length(page),
      more: more,
      roots: Enum.into(Enum.map(page, & &1.id), a.roots),
      empty: a.offset == 0 and page == []
    )
  end

  @impl true
  def handle_event("load-more", _, socket), do: {:noreply, load_comments(socket)}

  def handle_event("sort", %{"s" => s}, socket) when s in ~w(top new contributors) do
    {:noreply,
     socket
     |> assign(sort: s, offset: 0, more: true, roots: MapSet.new())
     |> stream(:comments, [], reset: true)
     |> load_comments()}
  end

  def handle_event("comment", %{"body" => body}, socket) do
    case LiveHooks.current_user(socket) do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      user ->
        with :ok <- RateLimit.check(:post, user.id),
             {:ok, c} <-
               Threads.create_comment(user, socket.assigns.input, nil, %{"body" => body}) do
          {:noreply,
           socket
           |> assign(reply_error: nil)
           |> push_event("composer:reset", %{id: "thread-composer"})
           |> add_root(c)}
        else
          {:error, :rate_limited} ->
            {:noreply, assign(socket, reply_error: "You're posting fast. Wait a minute.")}

          {:error, _} ->
            {:noreply, assign(socket, reply_error: "Write something first.")}
        end
    end
  end

  def handle_event("delete", _, socket) do
    user = LiveHooks.current_user(socket)

    if Inputs.can_edit?(socket.assigns.input, user) do
      {:ok, _} = Inputs.delete_input(socket.assigns.input)

      {:noreply,
       socket
       |> put_flash(:info, "Input deleted")
       |> push_navigate(to: ~p"/p/#{socket.assigns.project.slug}")}
    else
      {:noreply, socket}
    end
  end

  def handle_event("toggle-delete", _, socket),
    do: {:noreply, update(socket, :confirm_delete, &(!&1))}

  def handle_event("share-to-meeting", %{"code" => code}, socket) do
    user = LiveHooks.current_user(socket)
    meeting = Enum.find(socket.assigns.live_meetings, &(&1.code == code))

    if user && meeting do
      case Meetings.share_input(meeting, user, socket.assigns.input.id) do
        {:ok, _share, _input} ->
          {:noreply, put_flash(socket, :info, "Shared into \"#{meeting.title}\"")}

        _ ->
          {:noreply, put_flash(socket, :error, "Could not share into the meeting.")}
      end
    else
      {:noreply, put_flash(socket, :error, "That meeting is not live.")}
    end
  end

  def handle_event("toggle-report", _, socket),
    do: {:noreply, update(socket, :report_open, &(!&1))}

  def handle_event("report", %{"report" => attrs}, socket) do
    user = LiveHooks.current_user(socket)

    if user && RateLimit.check(:report, user.id) == :ok do
      Ooll.Moderation.report(
        user,
        Map.merge(attrs, %{"subject_type" => "input", "subject_id" => socket.assigns.input.id})
      )
    end

    {:noreply,
     socket |> assign(report_open: false) |> put_flash(:info, "Thanks, an admin will review it.")}
  end

  defp add_root(socket, c) do
    if MapSet.member?(socket.assigns.roots, c.id) or socket.assigns.focus do
      socket
    else
      socket
      |> LiveHooks.track("comment", [c.id])
      |> assign(roots: MapSet.put(socket.assigns.roots, c.id), empty: false)
      |> stream_insert(:comments, c, at: 0)
    end
  end

  @impl true
  def handle_info({:new_comment, %{parent_id: nil} = c}, socket),
    do: {:noreply, add_root(socket, c)}

  def handle_info({:new_comment, c}, socket) do
    socket = LiveHooks.track(socket, "comment", [c.id])

    cond do
      socket.assigns.focus ->
        send_update(CommentTree, id: "ct-focus", new_reply: c)

      MapSet.member?(socket.assigns.roots, c.root_id) ->
        send_update(CommentTree, id: "ct-#{c.root_id}", new_reply: c)

      true ->
        :ok
    end

    {:noreply, socket}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} shell={:two}>
      <div class="crumb">
        <.link navigate={~p"/p/#{@project.slug}"} aria-label="Back"><.ico name="back" class="icon-14" /></.link>
        <.link class="plink" navigate={~p"/p/#{@project.slug}"}><.ico name="layers" class="icon-14" />{@project.title}<.vb kind={
          project_badge(@project)
        } /></.link>
        <span class="mono">/</span><span class="mono">inputs</span><span class="mono">/</span><span class="semi fg2 mono">{@input.short_id}</span>
      </div>

      <article class="card pagehead">
        <div class="row between" style="gap:12px;margin-bottom:12px;flex-wrap:wrap">
          <div class="post-head">
            <.av user={@input.author} size="av-sm" /><.uname user={@input.author} /><.role_tag role={
              @input.author_role
            } />
            <span :if={@input.author.location} class="sep hide-m">·</span><span
              :if={@input.author.location}
              class="hide-m"
            >{@input.author.location}</span>
            <span class="sep">·</span><span title={@input.inserted_at}>{ago_long(@input.inserted_at)}</span>
          </div>
          <span class="urlchip">{display_host()}/<b>{@input.short_id}</b><button
            type="button"
            class="btn btn-ghost"
            data-copy={short_url(@input.short_id)}
          ><.ico name="copy" class="icon-12" /> Copy</button></span>
        </div>
        <div class="plinkrow" style="margin:0">
          <.link class="plink" navigate={~p"/p/#{@project.slug}"}><.ico name="layers" class="icon-14" />{@project.title}</.link>
          <span class="kind">Day {@day}</span><span class="kind">· {kind_label(@input.kind)}</span>
          <span :if={@input.version_tag} class="tag tag-ver">{@input.version_tag}</span>
          <span :if={@input.hidden_at} class="tag tag-trend">hidden</span>
        </div>
        <h1 class="post-title" style="font-size:16px">{@input.title}</h1>
        <div :if={@input.body != ""} class="post-body md" style="margin-top:6px">
          {raw(Ooll.Markdown.to_html(@input.body))}
        </div>
        <div :if={@input.changes != []} class="diffbox">
          <div :for={c <- @input.changes}>
            <span class={if c["sign"] == "-", do: "m", else: "p"}>{if c["sign"] == "-",
              do: "−",
              else: "+"}</span><span class="t">{c["text"]}</span>
          </div>
        </div>
        <.media images={@input.images} id={"input-#{@input.id}"} mode={:lightbox} />
        <div class="tagrow"><.genre_tags genres={@project.genres} /></div>
        <div class="post-foot" style="margin-top:14px">
          <.react
            type="input"
            id={@input.id}
            likes={@input.likes_count}
            dislikes={@input.dislikes_count}
            mine={@input.my_reaction}
            size="lg"
          />
          <span class="mono muted hide-m" style="font-size:11px">one reaction per account</span>
          <span class="counts" style="margin-left:auto">
            <.ico name="message" class="icon-14" /><b data-comments={"input:#{@input.id}"}>{@input.comments_count}</b><span class="hide-m"> comments</span>
          </span>
          <button
            :if={@current_scope}
            type="button"
            class={["foot-act", @input.saved && "on"]}
            phx-click="bookmark"
            phx-value-id={@input.id}
            aria-label="Save"
          >
            <.ico name="bookmark" class="icon-14" />
          </button>
        </div>
        <.share_row url={short_url(@input.short_id)} title={@input.title} />
        <div
          :if={@can_edit || @current_scope}
          class="row gap8"
          style="margin-top:10px;justify-content:flex-end"
        >
          <button
            :if={@can_edit}
            type="button"
            class="btn btn-ghost"
            style="height:28px"
            phx-click="toggle-delete"
          ><.ico name="trash" class="icon-12" /> Delete</button>
          <button
            :if={@current_scope && !@can_edit}
            type="button"
            class="btn btn-ghost"
            style="height:28px"
            phx-click="toggle-report"
          ><.ico name="flag" class="icon-12" /> Report</button>
        </div>
      </article>

      <section class="card thread-card" id="thread" style="padding:16px 20px 18px">
        <div class="sortbar">
          <.hlabel icon="message">Thread</.hlabel>
          <div :if={!@focus} class="seg">
            <button type="button" phx-click="sort" phx-value-s="top" class={@sort == "top" && "on"}><.ico
              name="chart"
              class="icon-14"
            /> Top</button>
            <button type="button" phx-click="sort" phx-value-s="new" class={@sort == "new" && "on"}><.ico
              name="clock"
              class="icon-14"
            /> New</button>
            <button
              type="button"
              phx-click="sort"
              phx-value-s="contributors"
              class={@sort == "contributors" && "on"}
            ><.ico name="users" class="icon-14" /> Contributors</button>
          </div>
        </div>

        <%= if @focus do %>
          <div class="row gap8" style="margin:6px 0 12px">
            <.link class="more-link" navigate={"/" <> @input.short_id}><.ico
              name="back"
              class="icon-12"
            /> Back to the full thread</.link>
            <.link
              :if={@focus.parent_id}
              class="more-link"
              navigate={"/#{@input.short_id}/c/#{@focus.parent_id}"}
            >Parent comment</.link>
          </div>
          <.live_component
            module={CommentTree}
            id="ct-focus"
            comment={@focus}
            input={@input}
            user={@current_scope && @current_scope.user}
            roles={@roles}
            base_depth={@focus.depth}
          />
        <% else %>
          <form
            :if={@current_scope}
            id="thread-composer"
            class="composer2"
            phx-submit="comment"
            phx-hook="Composer"
          >
            <.av user={@current_scope.user} />
            <div class="box">
              <textarea
                name="body"
                rows="1"
                placeholder="Add to the thread…"
                maxlength="5000"
                aria-label="Add to the thread"
              ></textarea>
              <button class="btn btn-primary" style="height:28px" phx-disable-with="…">Reply</button>
            </div>
          </form>
          <p :if={@reply_error} class="field-error">{@reply_error}</p>
          <.link :if={!@current_scope} class="composer2" navigate={~p"/users/log-in"}>
            <span class="av av-c0">?</span><div class="box">
              <span>Log in to add to the thread…</span>
            </div>
          </.link>
          <div id="comments" phx-update="stream" phx-viewport-bottom={@more && "load-more"}>
            <div :for={{dom_id, c} <- @streams.comments} id={dom_id}>
              <.live_component
                module={CommentTree}
                id={"ct-#{c.id}"}
                comment={c}
                input={@input}
                user={@current_scope && @current_scope.user}
                roles={@roles}
                base_depth={0}
              />
            </div>
          </div>
          <.endless
            more={@more}
            kind={:comment}
            label="Loading more comments…"
            empty={@empty}
            empty_text="No comments yet. Start the thread."
          />
        <% end %>
      </section>

      <:rail>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="layers">This project</.hlabel>
          </div>
          <.link navigate={~p"/p/#{@project.slug}"} class="post-head" style="margin-bottom:6px">
            <.pj_av name={@project.title} color={@project.avatar_color} /><span
              class="name"
              style="font-size:15px"
            >{@project.title}</span><.vb kind={project_badge(@project)} /><.stage_tag stage={
              @project.stage
            } />
          </.link>
          <p class="t-sm fg2">{@project.pitch}</p>
          <div class="big-counts" style="margin-top:12px;padding-top:12px">
            <div class="bc">
              <div class="n">{num(@project.inputs_count)}</div><div class="l">Inputs</div>
            </div>
            <div class="bc">
              <div class="n">{num(@project.threads_count)}</div><div class="l">Threads</div>
            </div>
          </div>
          <%= cond do %>
            <% @project.viewer_role -> %>
            <% @pending -> %>
              <span class="btn btn-soft btn-lg" style="width:100%;margin-top:12px">Request pending</span>
            <% true -> %>
              <.link
                navigate={~p"/p/#{@project.slug}?join=1"}
                class="btn btn-primary btn-lg"
                style="width:100%;margin-top:12px"
              >Request to join</.link>
          <% end %>
        </section>
        <section :if={@live_meetings != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="video">Live meetings</.hlabel>
          </div>
          <p class="t-xs muted" style="margin-bottom:8px">
            Share this Input into a live meeting in your Spaces.
          </p>
          <div
            :for={m <- @live_meetings}
            class="row between gap8"
            style="margin:6px 0;align-items:center"
          >
            <div style="min-width:0">
              <.link navigate={~p"/m/#{m.code}"} class="t-sm semi truncate">{m.title}</.link>
              <div class="t-xs muted truncate">{m.space.name}</div>
            </div>
            <button
              type="button"
              class="btn btn-soft"
              style="height:28px"
              phx-click="share-to-meeting"
              phx-value-code={m.code}
            ><.ico name="pin" class="icon-12" /> Share</button>
          </div>
        </section>
        <section :if={@more_from != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="history">More from {@project.title}</.hlabel>
          </div>
          <.link :for={m <- @more_from} class="rail-link" navigate={"/" <> m.short_id}>
            <div>
              <div class="t">{m.title}</div><div class="s">
                <span class="hash">{m.short_id}</span>
                · {m.author.name} · Day {Inputs.day_number(m, @project)}
              </div>
            </div>
          </.link>
        </section>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="link">Short link</.hlabel>
          </div>
          <p class="t-sm fg2">
            Every input has its own link. Share it on WhatsApp and the whole thread comes with it.
          </p>
          <div style="margin-top:10px"><.idlink short_id={@input.short_id} /></div>
        </section>
      </:rail>
    </Layouts.app>

    <div :if={@confirm_delete} class="modal-root">
      <div class="modal-backdrop" phx-click="toggle-delete"></div>
      <div class="modal" role="dialog" aria-modal="true">
        <div class="modal-head">
          <h2 class="h-label">
            <.ico name="trash" class="icon-14" /><span>Delete this input?</span>
          </h2>
        </div>
        <p class="t-sm fg2">
          The input, its images and its thread will be removed. This can't be undone.
        </p>
        <div class="row gap8" style="justify-content:flex-end;margin-top:14px">
          <button type="button" class="btn btn-ghost" phx-click="toggle-delete">Cancel</button>
          <button type="button" class="btn btn-danger" phx-click="delete">Delete</button>
        </div>
      </div>
    </div>

    <div :if={@report_open} class="modal-root">
      <div class="modal-backdrop" phx-click="toggle-report"></div>
      <div class="modal" role="dialog" aria-modal="true">
        <div class="modal-head">
          <h2 class="h-label"><.ico name="flag" class="icon-14" /><span>Report this input</span></h2>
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
