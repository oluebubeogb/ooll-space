defmodule OollWeb.MeetingLive do
  @moduledoc "Meeting room: audio via LiveKit, native screen share, Presence and Input sharing."
  use OollWeb, :live_view

  alias Ooll.{Meetings, LiveKit}
  alias OollWeb.{LiveHooks, Presence, UI}
  alias Ooll.Meetings.Meeting

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = LiveHooks.current_user(socket)
    meeting = Meetings.get(parse_id(id))

    if meeting do
      member = Meetings.can_join_meeting?(meeting, user)

      if connected?(socket) do
        Phoenix.PubSub.subscribe(Ooll.PubSub, Meetings.topic(meeting.id))
        Phoenix.PubSub.subscribe(Ooll.PubSub, Meetings.presence_topic(meeting.id))

        if member do
          Presence.track(self(), Meetings.presence_topic(meeting.id), to_string(user.id), %{
            name: user.name || user.username,
            muted: false,
            screensharing: false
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
         token: nil,
         shares: [],
         focused: nil,
         inputs: [],
         query: "",
         participants: []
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
    else
      {:ok,
       socket
       |> put_flash(:error, "Meeting not found")
       |> push_navigate(to: ~p"/spaces")}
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

    token =
      if socket.assigns.member && meeting.status == "live" && LiveKit.configured?() do
        case Meetings.token(meeting, user) do
          {:ok, token} -> token
          _ -> nil
        end
      else
        nil
      end

    assign(socket, token: token)
  end

  defp load_shares(socket) do
    shares = Meetings.list_shares(socket.assigns.meeting)
    focused = Enum.find(shares, & &1.focused)
    assign(socket, shares: shares, focused: focused)
  end

  defp load_inputs(socket) do
    assign(socket, inputs: Meetings.search_inputs(socket.assigns.query, 8))
  end

  defp sync_participants(socket) do
    list =
      Presence.list(Meetings.presence_topic(socket.assigns.meeting.id))
      |> Enum.map(fn {_key, %{metas: metas}} ->
        meta = List.first(metas) || %{}

        %{
          name: Map.get(meta, :name) || "Member",
          muted: Map.get(meta, :muted) == true,
          screensharing: Map.get(meta, :screensharing) == true
        }
      end)
      |> Enum.sort_by(& &1.name)

    assign(socket, participants: list)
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
      Presence.update(
        self(),
        Meetings.presence_topic(socket.assigns.meeting.id),
        to_string(user.id),
        %{
          name: user.name || user.username,
          muted: params["muted"] == true,
          screensharing: params["screensharing"] == true
        }
      )
    end

    {:noreply, socket}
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

  @impl true
  def handle_info({event, %Meeting{id: id}}, socket)
      when event in [:meeting_started, :meeting_waiting, :meeting_ended, :meeting_cancelled] do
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
          <div style="min-width:0">
            <.link navigate={~p"/s/#{@space.slug}"} class="t-xs muted">
              <.ico name="back" class="icon-12" /> {@space.name}
            </.link>
            <h1 class="h-label" style="font-size:18px;margin-top:4px">
              <.ico name="video" class="icon-14" /><span>{@meeting.title}</span>
            </h1>
            <div class="t-xs muted" style="margin-top:2px">
              <span class={"tag #{status_class(@meeting.status)}"}>{status_label(@meeting.status)}</span>
              <span :if={@meeting.channel}> · {@meeting.channel.name}</span>
              <span :if={@meeting.description}> · {@meeting.description}</span>
            </div>
          </div>
          <div class="row gap8" style="flex-wrap:wrap">
            <button
              :if={@can_start && @meeting.status in ~w(scheduled waiting)}
              type="button"
              class="btn btn-primary"
              phx-click="start-meeting"
            ><.ico name="mic" class="icon-14" /> Start now</button>
            <button
              :if={@can_manage && @meeting.status == "live"}
              type="button"
              class="btn btn-ghost"
              phx-click="end-meeting"
              data-confirm="End this meeting for everyone?"
            ><.ico name="phone-off" class="icon-14" /> End meeting</button>
            <button
              :if={@can_manage && @meeting.status in ~w(scheduled waiting)}
              type="button"
              class="btn btn-ghost"
              phx-click="cancel-meeting"
              data-confirm="Cancel this meeting?"
            >Cancel meeting</button>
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
                >{Calendar.strftime(@meeting.scheduled_at, "%d %b %Y %H:%M")} UTC</time>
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
            <div class="fgrid two" style="margin-top:12px;align-items:start">
              <section class="panel" style="padding:14px">
                <div class="rail-head" style="padding:0 0 8px">
                  <.hlabel icon="mic">Audio meeting</.hlabel>
                  <span class="t-xs muted">{length(@participants)} in room</span>
                </div>
                <div
                  :if={@token}
                  id="meeting-stage"
                  phx-hook="LiveKitMeeting"
                  data-token={@token}
                  data-url={@livekit_url}
                  data-allow-screenshare={to_string((@meeting.settings["allow_screenshare"]) != false)}
                  data-allow-video={to_string((@meeting.settings["allow_video"]) == true)}
                >
                  <div id="lk-tiles" class="lk-grid"></div>
                  <div id="lk-status" class="t-xs muted mt8">Connecting…</div>
                  <div class="row gap8 mt8" style="flex-wrap:wrap">
                    <button type="button" class="btn btn-soft" data-lk-mic>
                      <.ico name="mic" class="icon-14" /> <span>Mute</span>
                    </button>
                    <button
                      :if={(@meeting.settings["allow_screenshare"]) != false}
                      type="button"
                      class="btn btn-soft"
                      data-lk-screen
                    >
                      <.ico name="screen" class="icon-14" /> <span>Share screen</span>
                    </button>
                    <button
                      :if={(@meeting.settings["allow_video"]) == true}
                      type="button"
                      class="btn btn-soft"
                      data-lk-cam
                    >
                      <.ico name="video" class="icon-14" /> <span>Camera on</span>
                    </button>
                    <button type="button" class="btn btn-ghost" data-lk-leave>
                      <.ico name="phone-off" class="icon-14" /> <span>Leave audio</span>
                    </button>
                  </div>
                </div>
                <p :if={!@livekit_configured} class="hint">
                  Live media is not set up. Add LIVEKIT_URL, LIVEKIT_API_KEY and LIVEKIT_API_SECRET on the server.
                </p>
                <p :if={@livekit_configured && !@token} class="hint">
                  Could not get a media token for this meeting.
                </p>

                <div class="rail-head" style="padding:14px 0 8px">
                  <.hlabel icon="users">In the room</.hlabel>
                </div>
                <div :for={p <- @participants} class="member">
                  <.pj_av name={p.name} />
                  <span class="nm">{p.name}</span>
                  <span :if={p.muted} class="t-xs muted">muted</span>
                  <span :if={p.screensharing} class="tag tag-live">sharing screen</span>
                </div>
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
                      class="btn btn-ghost"
                      style="height:26px"
                      phx-click="focus-input"
                      phx-value-id={@focused.id}
                    >Unfocus</button>
                  </div>
                  <.embed input={@focused.input} />
                </div>

                <div :for={s <- @shares} class="member" style="justify-content:space-between;gap:8px">
                  <div style="min-width:0;flex:1">
                    <.embed input={s.input} compact />
                  </div>
                  <div class="row gap6">
                    <button
                      type="button"
                      class="btn btn-ghost"
                      style="height:28px"
                      phx-click="focus-input"
                      phx-value-id={s.id}
                    >{if s.focused, do: "Unfocus", else: "Focus"}</button>
                    <button
                      type="button"
                      class="btn btn-ghost"
                      style="height:28px"
                      phx-click="unshare-input"
                      phx-value-id={s.id}
                    >Unpin</button>
                  </div>
                </div>
                <p :if={@shares == []} class="t-xs muted">No Inputs are pinned. Find one below.</p>

                <div class="rail-head" style="padding:14px 0 8px">
                  <.hlabel icon="search">Pin an Input</.hlabel>
                </div>
                <form phx-change="search" phx-submit="search" style="margin-bottom:8px">
                  <input
                    type="search"
                    name="q"
                    value={@query}
                    class="input"
                    placeholder="Search Inputs by title, body or short id…"
                    phx-debounce="300"
                  />
                </form>
                <div :for={i <- @inputs} class="member" style="justify-content:space-between;gap:8px">
                  <div style="min-width:0">
                    <div class="t-sm semi truncate">{i.title}</div>
                    <div class="t-xs muted truncate">{i.project.title} · {UI.display_host()}/{i.short_id}</div>
                  </div>
                  <button
                    type="button"
                    class="btn btn-soft"
                    style="height:28px"
                    phx-click="share-input"
                    phx-value-id={i.id}
                  ><.ico name="pin" class="icon-12" /> Pin</button>
                </div>
                <p :if={@inputs == []} class="t-xs muted">No Inputs match that search.</p>
              </section>
            </div>
        <% end %>
      </div>
    </Layouts.app>
    """
  end
end
