defmodule OollWeb.SpaceLive.Show do
  @moduledoc "A Space: channels, real-time chat with shared inputs, members and presence."
  use OollWeb, :live_view

  alias Ooll.{Spaces, Meetings, RateLimit}
  alias OollWeb.{LiveHooks, Presence}

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    user = LiveHooks.current_user(socket)
    space = Spaces.get_space_by_slug(slug) || raise OollWeb.NotFound

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Ooll.PubSub, Spaces.space_topic(space.id))
      Phoenix.PubSub.subscribe(Ooll.PubSub, presence_topic(space))

      if user && Spaces.member?(space, user) do
        Presence.track(self(), presence_topic(space), to_string(user.id), %{name: user.name})
        Ooll.Feeds.bump(user.id, "space", space.id, :space_visit)
      end
    end

    {:ok,
     socket
     |> assign(
       space: space,
       page_title: space.name,
       channel: nil,
       typing: %{},
       online: MapSet.new(),
       new_channel: false,
       edit_pin: false,
       schedule_meeting: false,
       meeting_settings_open: false,
       past_meetings: [],
       live_meeting: nil,
       live_space_ids: MapSet.new()
     )
     |> assign(
       meta: %{title: "#{space.name} · Space on ooll.space", description: space.description}
     )
     |> load_membership()
     |> sync_presence()}
  end

  defp presence_topic(space), do: "presence:space:#{space.id}"

  defp load_membership(socket) do
    user = LiveHooks.current_user(socket)
    space = socket.assigns.space
    m = Spaces.membership(space, user)
    member = match?(%{status: "active"}, m)
    admin = Spaces.admin?(space, user)
    active_member = user && match?(%{status: "active"}, m)
    active_meetings = if active_member, do: Meetings.active_for_space(space), else: []

    assign(socket,
      membership: m,
      member: member,
      admin: admin,
      can_read: Spaces.can_read?(space, user),
      my_spaces: if(user, do: Spaces.list_for_user(user), else: Spaces.list_public(8)),
      members: Spaces.members(space, 30),
      pending: if(admin, do: Spaces.pending_members(space), else: []),
      channels: Spaces.channels(space, user),
      can_start_meeting: user && Meetings.enabled?() && Meetings.can_start_meeting?(space, user),
      meetings_enabled: Meetings.enabled?(),
      active_meetings: active_meetings,
      live_meeting: Enum.find(active_meetings, &(&1.status == "live")),
      upcoming_meetings: if(active_member, do: Meetings.upcoming_for_space(space), else: []),
      past_meetings: if(active_member, do: Meetings.past_for_space(space, 5), else: []),
      live_space_ids: if(user, do: Meetings.live_space_ids(), else: MapSet.new()),
      meeting_settings: Meetings.settings(space)
    )
  end

  defp sync_presence(socket) do
    online = Presence.list(presence_topic(socket.assigns.space)) |> Map.keys() |> MapSet.new()
    assign(socket, online: online)
  end

  @impl true
  def handle_params(params, _url, socket) do
    if socket.assigns.can_read do
      chans = socket.assigns.channels
      channel = Enum.find(chans, &(&1.name == params["channel"])) || List.first(chans)

      if params["channel"] && channel && channel.name != params["channel"],
        do: raise(OollWeb.NotFound)

      {:noreply, open_channel(socket, channel)}
    else
      {:noreply, socket}
    end
  end

  defp open_channel(socket, nil), do: socket

  defp open_channel(socket, channel) do
    user = LiveHooks.current_user(socket)
    old = socket.assigns.channel

    if connected?(socket) do
      if old, do: Phoenix.PubSub.unsubscribe(Ooll.PubSub, Spaces.channel_topic(old.id))
      Phoenix.PubSub.subscribe(Ooll.PubSub, Spaces.channel_topic(channel.id))

      if user && socket.assigns.member,
        do: Spaces.mark_read(socket.assigns.space, user, channel.id)
    end

    {msgs, more} = Spaces.list_messages(channel.id)

    socket
    |> assign(
      channel: channel,
      more: more,
      oldest: msgs |> List.first() |> then(&(&1 && &1.id)),
      typing: %{},
      edit_pin: false
    )
    |> assign(
      channels:
        Enum.map(
          socket.assigns.channels,
          &if(&1.id == channel.id, do: %{&1 | unread: 0}, else: &1)
        )
    )
    |> LiveHooks.track("input", for(m <- msgs, m.shared_input_id, do: m.shared_input_id))
    |> stream(:messages, msgs, reset: true)
  end

  @impl true
  def handle_event("send", %{"body" => body}, socket) do
    user = LiveHooks.current_user(socket)

    with true <- socket.assigns.member,
         :ok <- RateLimit.check(:post, user.id),
         {:ok, _msg} <-
           Spaces.post_message(socket.assigns.space, socket.assigns.channel, user, body) do
      {:noreply, push_event(socket, "composer:reset", %{id: "chat-composer"})}
    else
      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :error, "You're sending fast. Wait a few seconds.")}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("typing", _, socket) do
    user = LiveHooks.current_user(socket)

    if user && socket.assigns.member && socket.assigns.channel do
      Phoenix.PubSub.broadcast_from(
        Ooll.PubSub,
        self(),
        Spaces.channel_topic(socket.assigns.channel.id),
        {:typing, user.id, user.name}
      )
    end

    {:noreply, socket}
  end

  def handle_event("load-older", _, socket) do
    if socket.assigns.more and socket.assigns.oldest do
      {msgs, more} = Spaces.list_messages(socket.assigns.channel.id, socket.assigns.oldest)

      {:reply, %{},
       socket
       |> assign(more: more, oldest: (List.first(msgs) || %{id: socket.assigns.oldest}).id)
       |> stream(:messages, Enum.reverse(msgs), at: 0)}
    else
      {:reply, %{}, socket}
    end
  end

  def handle_event("join", _, socket) do
    case LiveHooks.current_user(socket) do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      user ->
        {:ok, m} = Spaces.join(socket.assigns.space, user)

        if m.status == "active",
          do:
            Presence.track(self(), presence_topic(socket.assigns.space), to_string(user.id), %{
              name: user.name
            })

        msg =
          if m.status == "active",
            do: "Welcome to #{socket.assigns.space.name}",
            else: "Request sent to the Space admins"

        {:noreply,
         socket
         |> load_membership()
         |> put_flash(:info, msg)
         |> then(&open_channel(&1, &1.assigns.channel || List.first(&1.assigns.channels)))}
    end
  end

  def handle_event("leave", _, socket) do
    Spaces.leave(socket.assigns.space, LiveHooks.current_user(socket))

    {:noreply,
     socket
     |> put_flash(:info, "You left #{socket.assigns.space.name}")
     |> push_navigate(to: ~p"/spaces")}
  end

  def handle_event("approve", %{"id" => id}, socket) do
    if socket.assigns.admin, do: Spaces.approve(socket.assigns.space, String.to_integer(id))
    {:noreply, load_membership(socket)}
  end

  def handle_event("toggle-new-channel", _, socket),
    do: {:noreply, update(socket, :new_channel, &(!&1))}

  def handle_event("toggle-pin", _, socket), do: {:noreply, update(socket, :edit_pin, &(!&1))}

  def handle_event("create-channel", %{"channel" => attrs}, socket) do
    with true <- socket.assigns.admin,
         {:ok, c} <- Spaces.create_channel(socket.assigns.space, attrs) do
      {:noreply,
       socket
       |> assign(
         new_channel: false,
         channels: Spaces.channels(socket.assigns.space, LiveHooks.current_user(socket))
       )
       |> push_patch(to: ~p"/s/#{socket.assigns.space.slug}/#{c.name}")}
    else
      _ ->
        {:noreply,
         put_flash(socket, :error, "Channel names use lowercase letters, numbers and -")}
    end
  end

  def handle_event("save-pin", %{"pinned" => text}, socket) do
    if socket.assigns.admin do
      {:ok, c} =
        Spaces.update_channel(socket.assigns.channel, %{pinned: String.slice(text, 0, 500)})

      {:noreply, assign(socket, channel: c, edit_pin: false)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("start-meeting", _, socket) do
    user = LiveHooks.current_user(socket)

    with true <- socket.assigns.can_start_meeting,
         :ok <- RateLimit.check(:meeting, user.id),
         {:ok, meeting} <-
           Meetings.create_instant(socket.assigns.space, user, %{
             "channel_id" => socket.assigns.channel && socket.assigns.channel.id,
             "title" => "#{socket.assigns.space.name} meeting"
           }) do
      {:noreply, push_navigate(socket, to: ~p"/m/#{meeting.code}")}
    else
      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :error, "You're starting meetings fast. Wait a few seconds.")}

      _ ->
        {:noreply, put_flash(socket, :error, "You cannot start a meeting here.")}
    end
  end

  def handle_event("start-meeting-now", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)

    with true <- socket.assigns.member,
         meeting when not is_nil(meeting) <- Meetings.get(parse_id(id)),
         true <- meeting.space_id == socket.assigns.space.id,
         {:ok, meeting} <- Meetings.start_meeting(meeting, user) do
      {:noreply, push_navigate(socket, to: ~p"/m/#{meeting.code}")}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not start this meeting.")}
    end
  end

  def handle_event("cancel-meeting", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)
    meeting = Meetings.get(parse_id(id))

    if meeting && user && meeting.space_id == socket.assigns.space.id do
      case Meetings.cancel_meeting(meeting, user) do
        {:ok, _} -> {:noreply, socket |> put_flash(:info, "Meeting cancelled") |> reload_meetings()}
        {:error, _} -> {:noreply, put_flash(socket, :error, "Could not cancel this meeting.")}
      end
    else
      {:noreply, put_flash(socket, :error, "Could not cancel this meeting.")}
    end
  end

  def handle_event("toggle-schedule", _, socket),
    do: {:noreply, update(socket, :schedule_meeting, &(!&1))}

  def handle_event("schedule-meeting", %{"meeting" => attrs}, socket) do
    user = LiveHooks.current_user(socket)

    with true <- socket.assigns.can_start_meeting,
         :ok <- RateLimit.check(:meeting, user.id),
         {:ok, meeting} <- Meetings.schedule(socket.assigns.space, user, attrs) do
      {:noreply,
       socket
       |> assign(schedule_meeting: false)
       |> reload_meetings()
       |> put_flash(
         :info,
         "Meeting scheduled for #{Calendar.strftime(meeting.scheduled_at, "%d %b %Y %H:%M")} UTC"
       )}
    else
      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :error, "You're sending fast. Wait a few seconds.")}

      {:error, :invalid_datetime} ->
        {:noreply, put_flash(socket, :error, "Enter a valid date and time.")}

      {:error, :in_past} ->
        {:noreply, put_flash(socket, :error, "Pick a time in the future.")}

      _ ->
        {:noreply, put_flash(socket, :error, "Could not schedule this meeting.")}
    end
  end

  def handle_event("toggle-meeting-settings", _, socket),
    do: {:noreply, update(socket, :meeting_settings_open, &(!&1))}

  def handle_event("save-meeting-settings", %{"settings" => attrs}, socket) do
    user = LiveHooks.current_user(socket)

    case Meetings.update_space_settings(socket.assigns.space, user, attrs) do
      {:ok, _space} ->
        space = Spaces.get_space_by_slug(socket.assigns.space.slug) || socket.assigns.space

        {:noreply,
         socket
         |> assign(space: space)
         |> load_membership()
         |> put_flash(:info, "Meeting settings saved")}

      _ ->
        {:noreply, put_flash(socket, :error, "Could not save meeting settings.")}
    end
  end

  def handle_event("pin-to-meeting", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)

    case socket.assigns.live_meeting do
      nil ->
        {:noreply, put_flash(socket, :error, "No live meeting in this Space.")}

      meeting ->
        case user && Meetings.share_input(meeting, user, parse_id(id)) do
          {:ok, _share, _input} ->
            {:noreply, put_flash(socket, :info, "Input pinned to the live meeting")}

          _ ->
            {:noreply, put_flash(socket, :error, "Could not pin to the meeting.")}
        end
    end
  end

  defp parse_id(id) do
    case Integer.parse(to_string(id)) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp reload_meetings(socket) do
    space = socket.assigns.space
    user = LiveHooks.current_user(socket)

    if user && socket.assigns.member do
      active = Meetings.active_for_space(space)

      assign(socket,
        active_meetings: active,
        live_meeting: Enum.find(active, &(&1.status == "live")),
        upcoming_meetings: Meetings.upcoming_for_space(space),
        past_meetings: Meetings.past_for_space(space, 5),
        live_space_ids: Meetings.live_space_ids()
      )
    else
      socket
    end
  end

  @impl true
  def handle_info({event, _meeting}, socket)
      when event in [
             :meeting_created,
             :meeting_started,
             :meeting_waiting,
             :meeting_ended,
             :meeting_cancelled,
             :meeting_locked
           ],
      do: {:noreply, reload_meetings(socket)}

  @impl true
  def handle_info({:new_message, msg}, socket) do
    user = LiveHooks.current_user(socket)

    if user && socket.assigns.member,
      do: Spaces.mark_read(socket.assigns.space, user, msg.channel_id)

    {:noreply,
     socket
     |> assign(typing: Map.delete(socket.assigns.typing, msg.author_id))
     |> LiveHooks.track("input", List.wrap(msg.shared_input_id))
     |> stream_insert(:messages, msg)}
  end

  def handle_info({:typing, uid, name}, socket) do
    Process.send_after(self(), {:typing_done, uid}, 3500)
    {:noreply, assign(socket, typing: Map.put(socket.assigns.typing, uid, name))}
  end

  def handle_info({:typing_done, uid}, socket),
    do: {:noreply, assign(socket, typing: Map.delete(socket.assigns.typing, uid))}

  def handle_info({:channel_activity, cid}, socket) do
    if socket.assigns.channel && cid == socket.assigns.channel.id do
      {:noreply, socket}
    else
      {:noreply,
       assign(socket,
         channels:
           Enum.map(
             socket.assigns.channels,
             &if(&1.id == cid, do: %{&1 | unread: min(&1.unread + 1, 99)}, else: &1)
           )
       )}
    end
  end

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket),
    do: {:noreply, sync_presence(socket)}

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active="spaces"
      shell={:space}
      side_class="sp-side"
      hide_botnav={@member}
    >
      <:side>
        <div class="panel" style="padding:12px">
          <div class="rail-head" style="padding:2px 4px 6px">
            <.hlabel icon="spaces">{if @current_scope, do: "Your Spaces", else: "Spaces"}</.hlabel>
            <.link
              :if={@current_scope}
              navigate={~p"/spaces/new"}
              class="btn-icon"
              style="width:24px;height:24px"
              aria-label="New Space"
            ><.ico name="plus" class="icon-14" /></.link>
          </div>
          <.link
            :for={s <- @my_spaces}
            navigate={~p"/s/#{s.slug}"}
            class={["space-item", s.id == @space.id && "active"]}
          >
            <.pj_av name={s.name} color={s.avatar_color} class="sp-ico" />
            <div style="min-width:0">
              <div class="sp-name">
                {s.name}<.vb :if={s.verified} kind="org" /><span
                  :if={MapSet.member?(@live_space_ids, s.id)}
                  class="tag tag-live"
                >live</span><.ico
                  :if={s.visibility == "private"}
                  name="lock"
                  class="icon-12"
                />
              </div><div class="sp-sub">
                {num(s.members_count)} members{if s.kind == "team", do: " · team"}
              </div>
            </div>
          </.link>
          <.link
            :if={!Enum.any?(@my_spaces, &(&1.id == @space.id))}
            navigate={~p"/s/#{@space.slug}"}
            class="space-item active"
          >
            <.pj_av name={@space.name} color={@space.avatar_color} class="sp-ico" />
            <div>
              <div class="sp-name">{@space.name}</div><div class="sp-sub">
                {num(@space.members_count)} members
              </div>
            </div>
          </.link>
        </div>
        <div :if={@can_read} class="panel" style="padding:12px;margin-top:12px">
          <div class="rail-head" style="padding:2px 4px 6px">
            <.hlabel icon="chanhash">Channels</.hlabel>
            <button
              :if={@admin}
              type="button"
              class="btn-icon"
              style="width:24px;height:24px"
              phx-click="toggle-new-channel"
              aria-label="New channel"
            ><.ico name="plus" class="icon-14" /></button>
          </div>
          <form
            :if={@new_channel}
            phx-submit="create-channel"
            class="row gap6"
            style="margin:0 4px 8px"
          >
            <input
              name="channel[name]"
              class="input"
              placeholder="channel-name"
              style="height:30px"
              phx-mounted={JS.focus()}
            />
            <button class="btn btn-primary" style="height:30px">Add</button>
          </form>
          <.link
            :for={c <- @channels}
            patch={~p"/s/#{@space.slug}/#{c.name}"}
            class={["chan", @channel && c.id == @channel.id && "active"]}
          >
            <.ico name="chanhash" class="icon-14" /> {c.name}<span
              :if={Enum.any?(@active_meetings, &(&1.status == "live" && &1.channel_id == c.id))}
              class="tag tag-live"
            >live</span><span :if={c.unread > 0} class="unread">{c.unread}</span>
          </.link>
        </div>
      </:side>

      <%= cond do %>
        <% @can_read && @channel -> %>
          <section class="panel chat">
            <div class="chat-head">
              <div style="min-width:0">
                <div class="h-label" style="font-size:15px">
                  <.link navigate={~p"/spaces"} class="show-m" aria-label="Back"><.ico
                    name="back"
                    class="icon-14"
                  /></.link><.ico name="chanhash" class="icon-14" /><span>{@channel.name}</span>
                </div>
                <div class="t-xs muted truncate" style="margin-top:2px">
                  {@space.name}{if @channel.topic,
                    do: " · #{@channel.topic}",
                    else: " · #{MapSet.size(@online)} online"}
                </div>
              </div>
              <div class="row gap8">
                <button
                  :if={@can_start_meeting && @channel}
                  type="button"
                  class="btn btn-primary"
                  style="height:28px"
                  phx-click="start-meeting"
                ><.ico name="video" class="icon-14" /> Start meeting</button>
                <button
                  :if={@can_start_meeting}
                  type="button"
                  class="btn btn-soft"
                  style="height:28px"
                  phx-click="toggle-schedule"
                ><.ico name="calendar" class="icon-14" /> Schedule</button>
                <span :if={@channel.pinned} class="hint hide-m"><.ico name="pin" class="icon-12" />
                1 pinned</span>
                <button
                  :if={@admin}
                  type="button"
                  class="btn-icon"
                  phx-click="toggle-pin"
                  aria-label="Edit pinned"
                ><.ico name="pin" /></button>
                <button :if={!@member} type="button" class="btn btn-primary" phx-click="join">Join Space</button>
              </div>
            </div>
            <div :if={@active_meetings != []} class="card" style="margin:10px;padding:10px 12px">
              <div :for={m <- @active_meetings} class="row between gap8" style="margin:4px 0">
                <div class="row gap8" style="min-width:0">
                  <span class={if m.status == "live", do: "dot-on", else: "dot-off"}></span>
                  <b class="truncate">{m.title}</b>
                  <span class={"tag #{if m.status == "live", do: "tag-live", else: "tag-open"}"}>{m.status}</span>
                </div>
                <div class="row gap6">
                  <button
                    :if={m.status == "waiting" && @can_start_meeting}
                    type="button"
                    class="btn btn-primary"
                    style="height:28px"
                    phx-click="start-meeting-now"
                    phx-value-id={m.id}
                  >Start now</button>
                  <.link
                    :if={m.status == "live"}
                    navigate={~p"/m/#{m.code}"}
                    class="btn btn-primary"
                    style="height:28px"
                  >Join</.link>
                </div>
              </div>
            </div>
            <form
              :if={@schedule_meeting && @can_start_meeting}
              phx-submit="schedule-meeting"
              class="card"
              style="margin:10px;padding:12px"
            >
              <div class="row between" style="margin-bottom:8px">
                <b class="semi t-sm">Schedule a meeting</b>
                <button type="button" class="btn-icon" phx-click="toggle-schedule" aria-label="Close">
                  <.ico name="close" class="icon-14" />
                </button>
              </div>
              <div class="fgrid" style="gap:8px">
                <input
                  name="meeting[title]"
                  class="input"
                  maxlength="120"
                  placeholder="Meeting title"
                  required
                />
                <div class="fgrid two" style="gap:8px">
                  <div>
                    <label class="t-xs muted" for="meeting-at">Start time (UTC)</label>
                    <input
                      id="meeting-at"
                      type="datetime-local"
                      name="meeting[scheduled_at]"
                      class="input"
                      required
                    />
                  </div>
                  <div>
                    <label class="t-xs muted" for="meeting-mode">Start mode</label>
                    <select id="meeting-mode" name="meeting[start_mode]" class="select">
                      <option value="manual">Manual, host presses start</option>
                      <option value="auto">Auto, starts at the time</option>
                    </select>
                  </div>
                </div>
                <div class="fgrid two" style="gap:8px">
                  <div>
                    <label class="t-xs muted" for="meeting-channel">Channel (optional)</label>
                    <select id="meeting-channel" name="meeting[channel_id]" class="select">
                      <option value="">Whole Space</option>
                      <option :for={c <- @channels} value={c.id}>{c.name}</option>
                    </select>
                  </div>
                  <div>
                    <label class="t-xs muted" for="meeting-desc">Notes (optional)</label>
                    <input
                      id="meeting-desc"
                      name="meeting[description]"
                      class="input"
                      maxlength="2000"
                      placeholder="What is this meeting about?"
                    />
                  </div>
                </div>
                <div class="row gap8" style="justify-content:flex-end">
                  <button type="button" class="btn btn-ghost" phx-click="toggle-schedule">Cancel</button>
                  <button class="btn btn-primary"><.ico name="calendar" class="icon-14" /> Schedule meeting</button>
                </div>
              </div>
            </form>
            <div id="chat-body" class="chat-body" phx-hook="Chat" data-more={to_string(@more)}>
              <form :if={@edit_pin} phx-submit="save-pin" class="pin" style="display:block">
                <textarea
                  name="pinned"
                  class="textarea"
                  rows="2"
                  placeholder="Pinned note for this channel"
                >{@channel.pinned}</textarea>
                <div class="row gap6 mt6" style="justify-content:flex-end">
                  <button
                    type="button"
                    class="btn btn-ghost"
                    style="height:28px"
                    phx-click="toggle-pin"
                  >Cancel</button><button class="btn btn-primary" style="height:28px">Save</button>
                </div>
              </form>
              <div :if={@channel.pinned && !@edit_pin} class="pin">
                <.ico name="pin" class="icon-14" /><div><b>Pinned.</b> {@channel.pinned}</div>
              </div>
              <div :if={!@more} class="time-sep">Start of #{@channel.name}</div>
              <div id="messages" phx-update="stream">
                <div :for={{dom_id, m} <- @streams.messages} id={dom_id} class="msg">
                  <.link navigate={~p"/u/#{m.author.username}"}><.av user={m.author} /></.link>
                  <div style="min-width:0">
                    <div class="m-head">
                      <.uname user={m.author} /><time
                        id={"t-#{dom_id}"}
                        phx-hook="LocalTime"
                        datetime={DateTime.to_iso8601(m.inserted_at)}
                      >{Calendar.strftime(m.inserted_at, "%H:%M")}</time>
                    </div>
                    <div :if={m.body != ""} class="m-text">{linkify(m.body)}</div>
                    <.embed :if={m.shared_input} input={m.shared_input} />
                    <button
                      :if={m.shared_input && @live_meeting}
                      type="button"
                      class="btn btn-ghost"
                      style="height:26px;margin-top:4px"
                      phx-click="pin-to-meeting"
                      phx-value-id={m.shared_input.id}
                    ><.ico name="pin" class="icon-12" /> Pin to live meeting</button>
                  </div>
                </div>
              </div>
              <div :if={@typing != %{}} class="msg typing-row">
                <span class="typing"><i></i><i></i><i></i></span>
                <span class="muted t-sm">{@typing |> Map.values() |> Enum.join(", ")} typing…</span>
              </div>
            </div>
            <%= cond do %>
              <% @member -> %>
                <form
                  id="chat-composer"
                  class="composer-bar"
                  phx-submit="send"
                  phx-hook="Composer"
                  data-enter-sends
                >
                  <div class="box" style="padding:0">
                    <textarea
                      name="body"
                      rows="1"
                      maxlength="4000"
                      placeholder={"Message ##{@channel.name}, or paste an ooll.space link…"}
                      phx-keydown="typing"
                      phx-throttle="2500"
                      aria-label="Message"
                    ></textarea>
                  </div>
                  <button class="send" aria-label="Send"><.ico name="send" class="icon-14" /></button>
                </form>
              <% match?(%{status: "pending"}, @membership) -> %>
                <div class="composer-bar">
                  <div class="box">Your request to join is waiting for an admin.</div>
                </div>
              <% true -> %>
                <div class="composer-bar">
                  <div class="box">Join {@space.name} to post here.</div><button
                    type="button"
                    class="btn btn-primary"
                    phx-click="join"
                  >Join</button>
                </div>
            <% end %>
          </section>
        <% true -> %>
          <section class="card" style="padding:28px;text-align:center">
            <.pj_av name={@space.name} color={@space.avatar_color} class="sp-ico" />
            <h1 class="h-label" style="justify-content:center;margin-top:10px">
              <.ico name="lock" class="icon-14" /><span>{@space.name}</span>
            </h1>
            <p class="t-sm fg2 mt8">{@space.description || "A private Space."}</p>
            <p class="t-xs muted mt8">{num(@space.members_count)} members · private</p>
            <%= if match?(%{status: "pending"}, @membership) do %>
              <span class="btn btn-soft mt12">Request pending</span>
            <% else %>
              <button type="button" class="btn btn-primary mt12" phx-click="join">Request to join</button>
            <% end %>
          </section>
      <% end %>

      <:rail>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="info">About</.hlabel><.vb :if={@space.verified} kind="org" />
          </div>
          <p class="t-sm fg2">{@space.description}</p>
          <div class="big-counts" style="margin-top:12px;padding-top:12px">
            <div class="bc">
              <div class="n">{num(@space.members_count)}</div><div class="l">Members</div>
            </div>
            <div class="bc">
              <div class="n">{MapSet.size(@online)}</div><div class="l">Online</div>
            </div>
            <div class="bc">
              <div class="n">{num(@space.inputs_shared_count)}</div><div class="l">Inputs shared</div>
            </div>
          </div>
          <div class="row gap8 mt12">
            <.share_row
              url={"#{base_url()}/s/#{@space.slug}"}
              title={@space.name}
              class="share-row compact"
            />
          </div>
          <button
            :if={@member && @membership.role != "admin"}
            type="button"
            class="btn btn-ghost mt8"
            style="height:28px"
            phx-click="leave"
            data-confirm="Leave this Space?"
          >Leave Space</button>
        </section>
        <section :if={@member && @meetings_enabled} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="video">Meetings</.hlabel>
          </div>
          <p :if={@active_meetings == [] && @upcoming_meetings == []} class="t-xs muted">
            No meetings yet.
          </p>
          <div
            :for={m <- @active_meetings}
            class="member"
            style="justify-content:space-between"
          >
            <.link navigate={~p"/m/#{m.code}"} class="nm">{m.title}</.link>
            <span class={"tag #{if m.status == "live", do: "tag-live", else: "tag-open"}"}>{m.status}</span>
          </div>
          <div
            :for={m <- @upcoming_meetings}
            class="member"
            style="justify-content:space-between;gap:6px"
          >
            <.link navigate={~p"/m/#{m.code}"} class="nm">{m.title}</.link>
            <span class="row gap6" style="align-items:center">
              <span class="t-xs muted">{Calendar.strftime(m.scheduled_at, "%d %b %H:%M")} UTC</span>
              <button
                :if={@can_start_meeting}
                type="button"
                class="btn btn-ghost"
                style="height:24px;padding:0 6px"
                phx-click="cancel-meeting"
                phx-value-id={m.id}
                data-confirm="Cancel this meeting?"
              >Cancel</button>
            </span>
          </div>
          <div :if={@past_meetings != []} class="t-xs muted" style="margin-top:8px">Past</div>
          <div
            :for={m <- @past_meetings}
            class="member"
            style="justify-content:space-between"
          >
            <.link navigate={~p"/m/#{m.code}"} class="nm">{m.title}</.link>
            <span class="t-xs muted">{m.status}</span>
          </div>
          <.link navigate={~p"/s/#{@space.slug}/meetings"} class="t-xs" style="display:inline-block;margin-top:8px">
            All meetings
          </.link>
          <button
            :if={@admin}
            type="button"
            class="btn btn-ghost mt8"
            style="height:28px"
            phx-click="toggle-meeting-settings"
          ><.ico name="settings" class="icon-14" /> Meeting settings</button>
        </section>
        <section :if={@admin && @meeting_settings_open} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="settings">Meeting settings</.hlabel>
          </div>
          <form phx-submit="save-meeting-settings" class="fgrid" style="gap:8px">
            <div>
              <div class="t-xs muted">Roles that can start meetings</div>
              <label
                :for={r <- ~w(admin partner moderator member)}
                class="row gap6 t-sm"
                style="display:flex"
              >
                <input
                  type="checkbox"
                  name="settings[starter_roles][]"
                  value={r}
                  checked={r in (@space.meeting_starter_roles || ~w(admin partner moderator))}
                /> {r}
              </label>
            </div>
            <div>
              <label for="meet-mode" class="t-xs muted">Default start mode</label>
              <select id="meet-mode" name="settings[default_start_mode]" class="select">
                <option
                  value="manual"
                  selected={(@meeting_settings["default_start_mode"]) == "manual"}
                >Manual, host presses start</option>
                <option value="auto" selected={(@meeting_settings["default_start_mode"]) == "auto"}>
                  Auto, starts at the time
                </option>
              </select>
            </div>
            <label class="row gap6 t-sm" style="display:flex">
              <input
                type="checkbox"
                name="settings[allow_screenshare]"
                value="true"
                checked={(@meeting_settings["allow_screenshare"]) != false}
              /> Allow screen share
            </label>
            <div>
              <label for="meet-max" class="t-xs muted">Max participants</label>
              <input
                id="meet-max"
                type="number"
                min="2"
                max="200"
                name="settings[max_participants]"
                value={(@meeting_settings["max_participants"])}
                class="input"
              />
            </div>
            <button class="btn btn-primary" style="height:28px">Save settings</button>
          </form>
        </section>
        <section :if={@pending != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="userplus">Join requests</.hlabel><span class="tag tag-open">{length(
              @pending
            )}</span>
          </div>
          <div :for={m <- @pending} class="member" style="justify-content:space-between">
            <div class="row gap8">
              <.av user={m.user} size="av-sm" /><span class="nm">{m.user.name}</span>
            </div>
            <button
              type="button"
              class="btn btn-primary"
              style="height:28px"
              phx-click="approve"
              phx-value-id={m.user_id}
            >Approve</button>
          </div>
        </section>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="users">Members</.hlabel><span class="mono muted">{MapSet.size(@online)} online</span>
          </div>
          <.link
            :for={m <- Enum.sort_by(@members, &(!MapSet.member?(@online, to_string(&1.user_id))))}
            navigate={~p"/u/#{m.user.username}"}
            class="member"
          >
            <.av user={m.user} size="av-sm" />
            <div>
              <div class="nm">{m.user.name}<.vb kind={user_badge(m.user)} /></div><div class="rl2">
                {m.role}
              </div>
            </div>
            <span class={
              if MapSet.member?(@online, to_string(m.user_id)), do: "dot-on", else: "dot-off"
            }></span>
          </.link>
        </section>
        <section :if={@space.topics != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="hash">Topics this week</.hlabel>
          </div>
          <div class="taglist" style="gap:4px 0">
            <.link
              :for={{t, i} <- Enum.with_index(@space.topics)}
              class={"tl c-#{Enum.at(~w(terra green teal ochre plum olive), rem(i, 6))}"}
              navigate={~p"/search?#{[q: t]}"}
            >{t}</.link>
          </div>
        </section>
      </:rail>
    </Layouts.app>
    """
  end
end
