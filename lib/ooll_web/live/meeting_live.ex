defmodule OollWeb.MeetingLive do
  @moduledoc "Meeting room: audio via LiveKit, native screen share, Presence, host controls and Input sharing."
  use OollWeb, :live_view

  alias Ooll.{Meetings, LiveKit, Spaces}
  alias OollWeb.{LiveHooks, Presence}
  alias Ooll.Meetings.{Meeting, Participant}

  @impl true
  def mount(%{"code" => code}, _session, socket) do
    user = LiveHooks.current_user(socket)
    meeting = Meetings.get_by_code(code)

    cond do
      is_nil(user) ->
        {:ok, redirect(socket, to: ~p"/users/log-in")}

      meeting ->
        mount_meeting(socket, meeting, user)

      true ->
        {:ok,
         socket
         |> put_flash(:error, "Meeting not found")
         |> push_navigate(to: ~p"/spaces")}
    end
  end

  defp mount_meeting(socket, meeting, user) do
    if meeting do
      member = Meetings.can_join_meeting?(meeting, user)

      if connected?(socket) do
        Phoenix.PubSub.subscribe(Ooll.PubSub, Meetings.topic(meeting.id))
        Phoenix.PubSub.subscribe(Ooll.PubSub, Meetings.presence_topic(meeting.id))

        if member do
          Participant.join(meeting.id, user, %{
            muted: false,
            screensharing: false,
            hand: false,
            role: member_role(meeting.space, user)
          })
        end
      end

      {:ok,
       socket
       |> assign(
         page_title: meeting.title,
         meeting: meeting,
         space: meeting.space,
         member: member,
         can_manage: member && Meetings.can_manage_meeting?(meeting, user),
         can_start: member && Meetings.can_start_meeting?(meeting.space, user),
         livekit_configured: LiveKit.configured?(),
         livekit_url: LiveKit.url(),
         turn_url: LiveKit.turn_url(),
         turn_username: LiveKit.turn_username(),
         turn_credential: LiveKit.turn_credential(),
         member_id: user.id,
         speaking: MapSet.new(),
         token: nil,
         token_error: nil,
         shares: [],
         focused: nil,
         results: [],
         query: "",
         participants: [],
         hand_up: false,
         chat_href: chat_href(meeting)
       )
       |> assign(
         meta: %{
           title: "#{meeting.title} · #{meeting.space.name}",
           description: meeting.description || "Live audio meeting in #{meeting.space.name} on ooll.space"
         }
       )
       |> load_token(user)
       |> load_shares()
       |> load_inputs()
       |> sync_participants()}
    end
  end

  defp chat_href(meeting) do
    case meeting.channel do
      %{name: name} when is_binary(name) -> ~p"/s/#{meeting.space.slug}/#{name}"
      _ -> ~p"/s/#{meeting.space.slug}"
    end
  end

  defp parse_id(id) do
    case Integer.parse(to_string(id)) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp load_token(socket, user) do
    meeting = socket.assigns.meeting

    {token, token_error} =
      cond do
        not socket.assigns.member ->
          {nil, nil}

        meeting.status != "live" ->
          {nil, nil}

        not LiveKit.configured?() ->
          {nil, nil}

        true ->
          case Meetings.token(meeting, user) do
            {:ok, token} -> {token, nil}
            {:error, reason} -> {nil, reason}
          end
      end

    assign(socket, token: token, token_error: token_error)
  end

  defp load_shares(socket) do
    shares = Meetings.list_shares(socket.assigns.meeting)
    focused = Enum.find(shares, & &1.focused)
    assign(socket, shares: shares, focused: focused)
  end

  defp load_inputs(socket) do
    assign(socket, results: Meetings.search_results(socket.assigns.query, 4))
  end

  defp sync_participants(socket) do
    list =
      Presence.list(Meetings.presence_topic(socket.assigns.meeting.id))
      |> Enum.map(fn {key, %{metas: metas}} ->
        meta = List.first(metas) || %{}

        %{
          id: key,
          name: Map.get(meta, :name) || "Member",
          username: Map.get(meta, :username),
          avatar_key: Map.get(meta, :avatar_key),
          avatar_color: Map.get(meta, :avatar_color) || "c0",
          role: Map.get(meta, :role) || "member",
          muted: Map.get(meta, :muted) == true,
          screensharing: Map.get(meta, :screensharing) == true,
          hand: Map.get(meta, :hand) == true,
          speaking: MapSet.member?(socket.assigns.speaking, key)
        }
      end)
      |> Enum.sort_by(fn p ->
        {role_rank(p.role), if(p.speaking, do: 0, else: 1), String.downcase(p.name || "")}
      end)

    user = LiveHooks.current_user(socket)
    meta = if user, do: presence_meta(socket, user), else: %{}
    assign(socket, participants: list, hand_up: Map.get(meta, :hand) == true)
  end

  defp member_role(space, user) do
    case Spaces.membership(space, user) do
      %{status: "active", role: role} when is_binary(role) -> role
      _ -> "member"
    end
  end

  defp role_rank("admin"), do: 0
  defp role_rank("partner"), do: 1
  defp role_rank("moderator"), do: 2
  defp role_rank("member"), do: 4
  defp role_rank(_), do: 3

  defp role_class("admin"), do: "role-owner"
  defp role_class("member"), do: "role-comm"
  defp role_class(_), do: "role-contrib"

  defp presence_meta(socket, user) do
    Presence.list(Meetings.presence_topic(socket.assigns.meeting.id))
    |> Map.get(to_string(user.id), %{metas: []})
    |> Map.get(:metas, [])
    |> List.first()
    |> case do
      nil -> %{}
      meta -> meta
    end
  end

  defp update_presence(socket, user, changes) do
    Participant.update(socket.assigns.meeting.id, user.id, changes)
  end

  defp reload(socket, user) do
    case Meetings.get(socket.assigns.meeting.id) do
      nil ->
        socket

      meeting ->
        socket
        |> assign(
          meeting: meeting,
          space: meeting.space,
          can_manage: user && Meetings.can_manage_meeting?(meeting, user),
          can_start: user && Meetings.can_start_meeting?(meeting.space, user)
        )
        |> load_token(user)
        |> load_shares()
        |> sync_participants()
    end
  end

  @impl true
  def handle_event("media-state", params, socket) do
    user = LiveHooks.current_user(socket)

    if user && socket.assigns.member do
      update_presence(socket, user, %{
        muted: params["muted"] == true,
        screensharing: params["screensharing"] == true
      })
    end

    {:noreply, socket}
  end

  def handle_event("raise-hand", _, socket) do
    user = LiveHooks.current_user(socket)

    if user && socket.assigns.member && socket.assigns.meeting.status == "live" do
      meta = presence_meta(socket, user)
      update_presence(socket, user, %{hand: not (Map.get(meta, :hand) == true)})
    end

    {:noreply, socket}
  end

  def handle_event("toggle-lock", _, socket) do
    user = LiveHooks.current_user(socket)
    locked? = !socket.assigns.meeting.locked

    case user && Meetings.set_locked(socket.assigns.meeting, user, locked?) do
      {:ok, _meeting} ->
        message = if locked?, do: "Meeting locked", else: "Meeting unlocked"
        {:noreply, socket |> reload(user) |> put_flash(:info, message)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_text(reason))}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("speaking", %{"ids" => ids}, socket) when is_list(ids) do
    {:noreply, assign(socket, speaking: MapSet.new(ids))}
  end

  def handle_event("mute-participant", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.mute_participant(socket.assigns.meeting, user, id) do
      :ok -> {:noreply, put_flash(socket, :info, "Microphone muted")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_text(reason))}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("unmute-participant", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.unmute_participant(socket.assigns.meeting, user, id) do
      :ok -> {:noreply, put_flash(socket, :info, "Microphone unmuted")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_text(reason))}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("eject-participant", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.eject_participant(socket.assigns.meeting, user, id) do
      :ok -> {:noreply, put_flash(socket, :info, "Person removed from the meeting")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_text(reason))}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("mute-all", _, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.mute_all(socket.assigns.meeting, user) do
      :ok -> {:noreply, put_flash(socket, :info, "Asked everyone to mute")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_text(reason))}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("start-meeting", _, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.start_meeting(socket.assigns.meeting, user) do
      {:ok, _meeting} ->
        {:noreply, socket |> reload(user) |> put_flash(:info, "Meeting started")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_text(reason))}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("end-meeting", _, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.end_meeting(socket.assigns.meeting, user) do
      {:ok, _meeting} ->
        {:noreply, socket |> reload(user) |> put_flash(:info, "Meeting ended")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_text(reason))}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("cancel-meeting", _, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.cancel_meeting(socket.assigns.meeting, user) do
      {:ok, meeting} ->
        {:noreply,
         socket
         |> put_flash(:info, "Meeting cancelled")
         |> push_navigate(to: ~p"/s/#{meeting.space.slug}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_text(reason))}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("share-input", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.share_input(socket.assigns.meeting, user, parse_id(id)) do
      {:ok, _share, _input} ->
        {:noreply, socket |> load_shares() |> put_flash(:info, "Input pinned to the meeting")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_text(reason))}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("share-item", %{"type" => type, "id" => id}, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.share_subject(socket.assigns.meeting, user, type, parse_id(id)) do
      {:ok, _share, _subject} ->
        {:noreply, socket |> load_shares() |> put_flash(:info, "Pinned to the meeting")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_text(reason))}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("unshare-input", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.unshare_input(socket.assigns.meeting, user, parse_id(id)) do
      :ok -> {:noreply, socket |> load_shares() |> put_flash(:info, "Input removed")}
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_text(reason))}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("focus-input", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)

    case user && Meetings.focus_input(socket.assigns.meeting, user, parse_id(id)) do
      {:ok, _share} -> {:noreply, load_shares(socket)}
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_text(reason))}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, socket |> assign(query: q) |> load_inputs()}
  end

  def handle_event("leave-call", _, socket) do
    user = LiveHooks.current_user(socket)

    if user do
      Participant.leave(socket.assigns.meeting.id, user.id)
    end

    {:noreply, socket}
  end

  @impl true
  def handle_info({:meeting_mute_all, _meeting}, socket) do
    {:noreply, push_event(socket, "meeting:mute_all", %{})}
  end

  def handle_info({:meeting_ended, %Meeting{id: id}}, socket) do
    if id == socket.assigns.meeting.id do
      socket = push_event(socket, "meeting:force_end", %{})
      {:noreply, reload(socket, LiveHooks.current_user(socket))}
    else
      {:noreply, socket}
    end
  end

  def handle_info({event, %Meeting{id: id}}, socket)
      when event in [
             :meeting_started,
             :meeting_waiting,
             :meeting_cancelled,
             :meeting_locked
           ] do
    if id == socket.assigns.meeting.id do
      {:noreply, reload(socket, LiveHooks.current_user(socket))}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:input_shared, _share, _input}, socket), do: {:noreply, load_shares(socket)}
  def handle_info({:input_unshared, _id}, socket), do: {:noreply, load_shares(socket)}
  def handle_info({:input_focused, _share}, socket), do: {:noreply, load_shares(socket)}

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket),
    do: {:noreply, sync_participants(socket)}

  def handle_info(_, socket), do: {:noreply, socket}

  defp error_text(:disabled), do: "Meetings are turned off."
  defp error_text(:forbidden), do: "You do not have permission to do that."
  defp error_text(:not_startable), do: "This meeting can no longer be started."
  defp error_text(:not_cancellable), do: "This meeting can no longer be cancelled."
  defp error_text(:not_live), do: "This meeting is not live."
  defp error_text(:locked), do: "This meeting is locked. Only a host can join."
  defp error_text(:full), do: "This meeting is full."
  defp error_text(:not_found), do: "That item was not found."
  defp error_text(:invalid_datetime), do: "Enter a valid date and time."
  defp error_text(:in_past), do: "Pick a time in the future."
  defp error_text(_), do: "Something went wrong. Try again."

  defp status_label("scheduled"), do: "Scheduled"
  defp status_label("waiting"), do: "Waiting for host"
  defp status_label("live"), do: "Live"
  defp status_label("ended"), do: "Ended"
  defp status_label("cancelled"), do: "Cancelled"
  defp status_label(other), do: to_string(other)

  defp status_class("live"), do: "tag-live"
  defp status_class("waiting"), do: "tag-open"
  defp status_class("scheduled"), do: "tag-early"
  defp status_class(_), do: "tag-early"

  attr :share, :any, required: true
  attr :compact, :boolean, default: false

  def share_subject(assigns) do
    ~H"""
    <%= case @share.subject_type do %>
      <% "input" -> %>
        <.embed :if={@share.subject} input={@share.subject} compact={@compact} />
      <% "user" -> %>
        <div :if={@share.subject} class="embed">
          <div class="e-top"><span class="kind">Person</span></div>
          <div class="row gap8" style="margin-top:6px;align-items:center">
            <.av user={@share.subject} size="av-sm" />
            <div style="min-width:0">
              <div class="e-title">
                <.link navigate={~p"/u/#{@share.subject.username}"}>
                  {@share.subject.name || @share.subject.username}
                </.link>
              </div>
              <div class="t-xs muted truncate">@{@share.subject.username}</div>
            </div>
          </div>
        </div>
      <% "project" -> %>
        <div :if={@share.subject} class="embed">
          <div class="e-top"><span class="kind">Project</span></div>
          <div class="e-title">
            <.link navigate={~p"/p/#{@share.subject.slug}"}>{@share.subject.title}</.link>
          </div>
          <div :if={!@compact && @share.subject.pitch not in [nil, ""]} class="e-body">
            {@share.subject.pitch}
          </div>
        </div>
      <% "space" -> %>
        <div :if={@share.subject} class="embed">
          <div class="e-top"><span class="kind">Space</span></div>
          <div class="e-title">
            <.link navigate={~p"/s/#{@share.subject.slug}"}>{@share.subject.name}</.link>
          </div>
          <div
            :if={!@compact && @share.subject.description not in [nil, ""]}
            class="e-body"
          >
            {@share.subject.description}
          </div>
        </div>
    <% end %>
    """
  end

  defp avatar_user(p) do
    %Ooll.Accounts.User{
      name: p.name,
      username: p.username,
      avatar_key: p.avatar_key,
      avatar_color: p.avatar_color
    }
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active="spaces"
      shell={:page}
    >
      <div class="page-mid">
        <div class="row between" style="flex-wrap:wrap;gap:10px">
          <div style="min-width:0;flex:1">
            <div class="row gap8" style="align-items:center;flex-wrap:wrap">
              <.link
                navigate={~p"/s/#{@space.slug}"}
                aria-label="Back to #{@space.name}"
                class="row"
                style="align-items:center"
              >
                <.ico name="back" class="icon-14" />
              </.link>
              <.link navigate={~p"/s/#{@space.slug}"} class="t-sm" style="color:var(--link)">
                {@space.name}
              </.link>
              <span :if={@meeting.channel} class="t-xs muted" aria-hidden="true">|</span>
              <.link
                :if={@meeting.channel}
                navigate={@chat_href}
                class="t-sm row gap4"
                style="align-items:center;color:var(--fg-2)"
              >
                <.ico name="hash" class="icon-12" />{@meeting.channel.name}
              </.link>
              <span
                :if={@meeting.status == "live"}
                class="live-badge"
                title="Live"
                aria-label="Live"
              >
                <.ico name="phone" class="icon-12" />
              </span>
            </div>
            <div class="row between" style="align-items:center;gap:8px;margin-top:4px;flex-wrap:wrap">
              <h1 class="h-label" style="font-size:18px;min-width:0;flex:1">
                <.ico name="video" class="icon-14" /><span class="truncate">{@meeting.title}</span>
              </h1>
              <div class="meet-acts">
                <.link
                  navigate={@chat_href}
                  class="meet-act"
                  aria-label="Space chat"
                  data-tip="Space chat"
                >
                  <.ico name="chat" class="icon-16" />
                </.link>
                <button
                  :if={@can_start && @meeting.status in ~w(scheduled waiting)}
                  type="button"
                  class="meet-act"
                  aria-label="Start now"
                  data-tip="Start now"
                  phx-click="start-meeting"
                ><.ico name="phone" class="icon-16" /></button>
                <button
                  :if={@can_manage && @meeting.status in ~w(scheduled waiting)}
                  type="button"
                  class="meet-act danger"
                  aria-label="Cancel meeting"
                  data-tip="Cancel meeting"
                  phx-click="cancel-meeting"
                  data-confirm="Cancel this meeting?"
                ><.ico name="x" class="icon-16" /></button>
                <button
                  :if={@can_manage && @meeting.status in ~w(scheduled waiting live)}
                  type="button"
                  class={["meet-act", @meeting.locked && "on"]}
                  aria-label={if @meeting.locked, do: "Unlock", else: "Lock"}
                  data-tip={if @meeting.locked, do: "Unlock", else: "Lock"}
                  phx-click="toggle-lock"
                ><.ico name="lock" class="icon-16" /></button>
                <button
                  :if={@can_manage && @meeting.status == "live"}
                  type="button"
                  class="meet-act"
                  aria-label="Mute all"
                  data-tip="Mute all"
                  phx-click="mute-all"
                ><.ico name="mic-off" class="icon-16" /></button>
                <%= if @meeting.status == "live" && @token do %>
                  <button
                    type="button"
                    class="meet-act"
                    data-lk-mic
                    aria-label="Mute"
                    data-tip="Mute"
                  >
                    <.ico name="mic" class="icon-16 lk-mic-on" />
                    <.ico name="mic-off" class="icon-16 lk-mic-off" />
                  </button>
                  <button
                    :if={(@meeting.settings["allow_screenshare"]) != false}
                    type="button"
                    class="meet-act"
                    data-lk-screen
                    aria-label="Share screen"
                    data-tip="Share screen"
                  ><.ico name="screen" class="icon-16" /></button>
                  <button
                    :if={(@meeting.settings["allow_video"]) == true}
                    type="button"
                    class="meet-act"
                    data-lk-cam
                    aria-label="Camera on"
                    data-tip="Camera on"
                  ><.ico name="video" class="icon-16" /></button>
                  <button
                    type="button"
                    class={["meet-act", @hand_up && "on"]}
                    phx-click="raise-hand"
                    aria-label={if @hand_up, do: "Lower hand", else: "Raise hand"}
                    data-tip={if @hand_up, do: "Lower hand", else: "Raise hand"}
                  ><.ico name="hand" class="icon-16" /></button>
                  <button
                    :if={!@can_manage}
                    type="button"
                    class="meet-act danger"
                    data-lk-leave
                    aria-label="Leave audio"
                    data-tip="Leave audio"
                  ><.ico name="phone" class="icon-16" /></button>
                <% end %>
                <button
                  :if={@can_manage && @meeting.status == "live"}
                  type="button"
                  class="meet-act danger"
                  aria-label="End meeting"
                  data-tip="End meeting"
                  phx-click="end-meeting"
                  data-confirm="End this meeting for everyone?"
                ><.ico name="phone" class="icon-16" /></button>
              </div>
            </div>
            <div class="t-xs muted row gap8" style="margin-top:2px;align-items:center;flex-wrap:wrap">
              <span :if={@meeting.status != "live"} class={"tag #{status_class(@meeting.status)}"}>{status_label(@meeting.status)}</span>
              <span :if={@meeting.locked} class="tag tag-trend">locked</span>
              <span :if={@meeting.description}>{@meeting.description}</span>
            </div>
          </div>
        </div>

        <%= cond do %>
          <% @meeting.status in ~w(ended cancelled) -> %>
            <section class="card" style="padding:28px;text-align:center;margin-top:12px">
              <.ico name="video" class="icon-24" />
              <h2 class="h-label" style="justify-content:center;margin-top:8px">
                {if @meeting.status == "ended", do: "Meeting ended", else: "Meeting cancelled"}
              </h2>
              <p class="t-sm muted mt8">{@meeting.title}</p>
              <.link navigate={~p"/s/#{@space.slug}"} class="btn btn-soft mt12">
                Back to {@space.name}
              </.link>
            </section>
          <% !@member -> %>
            <section class="card" style="padding:28px;text-align:center;margin-top:12px">
              <.ico name="lock" class="icon-24" />
              <h2 class="h-label" style="justify-content:center;margin-top:8px">
                Members only
              </h2>
              <p class="t-sm muted mt8">Join {@space.name} to take part in this meeting.</p>
              <.link navigate={~p"/s/#{@space.slug}"} class="btn btn-primary mt12">
                Open {@space.name}
              </.link>
            </section>
          <% @meeting.status == "scheduled" -> %>
            <section class="card" style="padding:28px;text-align:center;margin-top:12px">
              <.ico name="calendar" class="icon-24" />
              <h2 class="h-label" style="justify-content:center;margin-top:8px">
                Scheduled meeting
              </h2>
              <p class="t-sm muted mt8">
                Starts at
                <time
                  id="meeting-scheduled"
                  phx-hook="LocalTime"
                  datetime={DateTime.to_iso8601(@meeting.scheduled_at)}
                >{gmt1(@meeting.scheduled_at, "%d %b %Y %H:%M")} GMT+1</time>
              </p>
              <p class="t-xs muted mt8">
                {if @meeting.start_mode == "auto",
                  do: "This meeting starts by itself at the scheduled time.",
                  else: "A host starts this meeting. You will get a notice when it waits for a host."}
              </p>
            </section>
          <% @meeting.status == "waiting" -> %>
            <section class="card" style="padding:28px;text-align:center;margin-top:12px">
              <.ico name="clock" class="icon-24" />
              <h2 class="h-label" style="justify-content:center;margin-top:8px">
                Waiting for a host
              </h2>
              <p class="t-sm muted mt8">
                {if @can_start,
                  do: "Press Start now to open the room for everyone.",
                  else: "A permitted role must start this meeting. Stay on this page."}
              </p>
            </section>
          <% @meeting.status == "live" -> %>
            <div
              id="meeting-live"
              phx-hook="AutoCollapseNav"
              class="meet-grid"
              style="margin-top:12px"
            >
              <section class="panel" style="padding:14px">
                <div class="rail-head" style="padding:0 0 8px">
                  <.hlabel icon="mic">Audio meeting</.hlabel>
                  <span class="t-xs muted">{length(@participants)} in room</span>
                </div>
                <div
                  :if={@token}
                  id="meeting-stage"
                  phx-hook="LiveKitMeeting"
                  data-code={@meeting.code}
                  data-title={@meeting.title}
                  data-space={@space.name}
                  data-chat-href={@chat_href}
                  data-token={@token}
                  data-url={@livekit_url}
                  data-allow-screenshare={to_string((@meeting.settings["allow_screenshare"]) != false)}
                  data-allow-video={to_string((@meeting.settings["allow_video"]) == true)}
                  data-turn-url={@turn_url}
                  data-turn-username={@turn_username}
                  data-turn-credential={@turn_credential}
                >
                  <div id="lk-tiles" class="lk-grid"></div>
                  <div id="lk-status" class="t-xs muted mt8">Connecting…</div>
                </div>
                <p :if={!@livekit_configured} class="hint">
                  Live media is not set up. Add LIVEKIT_URL, LIVEKIT_API_KEY and LIVEKIT_API_SECRET on the server.
                </p>
                <p :if={@livekit_configured && !@token && @token_error} class="hint">
                  {error_text(@token_error)}
                </p>
                <p :if={@meeting.locked && !@can_manage} class="hint">
                  This meeting is locked. Only a host can join.
                </p>

                <div class="rail-head" style="padding:14px 0 8px">
                  <.hlabel icon="users">In the room</.hlabel>
                </div>
                <%= for p <- @participants do %>
                  <div class="member meet-row">
                    <.link
                      :if={p.username}
                      navigate={~p"/u/#{p.username}"}
                      class="meet-who meet-person"
                    >
                      <.av user={avatar_user(p)} size="av-sm" />
                      <span class="nm truncate">{p.name}</span>
                    </.link>
                    <div :if={!p.username} class="meet-who">
                      <.av user={avatar_user(p)} size="av-sm" />
                      <span class="nm truncate">{p.name}</span>
                    </div>
                    <span class={["role-tag", role_class(p.role)]}>{p.role}</span>
                    <span :if={p.screensharing} class="tag tag-live">sharing screen</span>
                    <span :if={p.hand} class="tag tag-open">hand up</span>
                    <span class="meet-spacer"></span>
                    <.ico :if={p.speaking} name="wave" class="icon-14 meet-wave" />
                    <button
                      :if={@can_manage && to_string(@member_id) != p.id}
                      type="button"
                      class={["meet-mic", "meet-mic-act", p.muted && "muted"]}
                      aria-label={(if p.muted, do: "Unmute ", else: "Mute ") <> p.name}
                      data-tip={if p.muted, do: "Unmute", else: "Mute"}
                      phx-click={if p.muted, do: "unmute-participant", else: "mute-participant"}
                      phx-value-id={p.id}
                    >
                      <.ico name={if p.muted, do: "mic-off", else: "mic"} class="icon-14" />
                    </button>
                    <span
                      :if={!@can_manage || to_string(@member_id) == p.id}
                      class={["meet-mic", p.muted && "muted"]}
                      data-tip={if p.muted, do: "Muted", else: "Mic on"}
                      aria-label={if p.muted, do: "Muted", else: "Mic on"}
                    >
                      <.ico name={if p.muted, do: "mic-off", else: "mic"} class="icon-14" />
                    </span>
                    <span
                      :if={@can_manage && to_string(@member_id) != p.id}
                      class="meet-row-acts"
                    >
                      <button
                        type="button"
                        class="meet-row-act danger"
                        aria-label={"Remove " <> p.name <> " from the meeting"}
                        data-tip="Remove from meeting"
                        phx-click="eject-participant"
                        phx-value-id={p.id}
                        data-confirm={"Remove " <> p.name <> " from the meeting?"}
                      ><.ico name="phone" class="icon-12" /></button>
                    </span>
                  </div>
                <% end %>
                <p :if={@participants == []} class="t-xs muted">No one is in the room yet.</p>
              </section>

              <section class="panel" style="padding:14px">
                <div class="rail-head" style="padding:0 0 8px">
                  <.hlabel icon="pin">Shared Inputs</.hlabel>
                  <span class="t-xs muted">{length(@shares)} pinned</span>
                </div>

                <div :if={@focused} class="card" style="padding:12px;margin-bottom:10px">
                  <div class="row between" style="margin-bottom:6px">
                    <span class="t-xs semi">Focused for everyone</span>
                    <button
                      type="button"
                      class="share-act"
                      aria-label="Unfocus"
                      title="Unfocus"
                      phx-click="focus-input"
                      phx-value-id={@focused.id}
                    ><.ico name="eye-off" class="icon-12" /></button>
                  </div>
                  <.share_subject share={@focused} />
                </div>

                <div :for={s <- @shares} class="member" style="justify-content:space-between;gap:8px">
                  <div style="min-width:0;flex:1">
                    <.share_subject share={s} compact />
                  </div>
                  <div class="share-acts">
                    <button
                      type="button"
                      class={["share-act", s.focused && "on"]}
                      aria-label={if s.focused, do: "Unfocus", else: "Focus"}
                      title={if s.focused, do: "Unfocus", else: "Focus"}
                      phx-click="focus-input"
                      phx-value-id={s.id}
                    ><.ico name={if s.focused, do: "eye-off", else: "target"} class="icon-12" /></button>
                    <button
                      type="button"
                      class="share-act"
                      aria-label="Unpin"
                      title="Unpin"
                      phx-click="unshare-input"
                      phx-value-id={s.id}
                    ><.ico name="x" class="icon-12" /></button>
                  </div>
                </div>
                <p :if={@shares == []} class="t-xs muted">No Inputs are pinned. Find one below.</p>

                <div class="rail-head" style="padding:14px 0 8px">
                  <.hlabel icon="search">Pin something</.hlabel>
                </div>
                <form phx-change="search" phx-submit="search" style="margin-bottom:8px">
                  <input
                    type="search"
                    name="q"
                    value={@query}
                    class="input"
                    placeholder="Search Inputs, people, projects or Spaces…"
                    phx-debounce="300"
                  />
                </form>
                <div :for={r <- @results} class="member" style="justify-content:space-between;gap:8px">
                  <div style="min-width:0">
                    <div class="t-sm semi truncate">
                      {r.title} <span class="tag tag-early">{r.type}</span>
                    </div>
                    <div class="t-xs muted truncate">{r.sub}</div>
                  </div>
                  <button
                    type="button"
                    class="btn btn-soft"
                    style="height:28px"
                    phx-click="share-item"
                    phx-value-type={r.type}
                    phx-value-id={r.id}
                  ><.ico name="pin" class="icon-12" /> Pin</button>
                </div>
                <p :if={@results == []} class="t-xs muted">No matches.</p>
              </section>
            </div>
        <% end %>
      </div>
    </Layouts.app>
    """
  end
end
