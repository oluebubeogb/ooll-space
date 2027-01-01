defmodule OollWeb.SpaceLive.Meetings do
  @moduledoc "Meeting history page for a Space: live, upcoming and past meetings."
  use OollWeb, :live_view

  alias Ooll.{Spaces, Meetings}
  alias OollWeb.LiveHooks

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    user = LiveHooks.current_user(socket)
    space = Spaces.get_space_by_slug(slug) || raise OollWeb.NotFound

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Ooll.PubSub, Spaces.space_topic(space.id))
    end

    member = user && Spaces.member?(space, user)

    {:ok,
     socket
     |> assign(
       space: space,
       member: member,
       meetings_enabled: Meetings.enabled?(),
       can_start: member && Meetings.enabled?() && Meetings.can_start_meeting?(space, user),
       page_title: "Meetings · #{space.name}",
       meta: %{
         title: "Meetings · #{space.name} · Space on ooll.space",
         description: "Scheduled, live and past meetings in #{space.name}."
       }
     )
     |> load_lists()}
  end

  defp load_lists(socket) do
    space = socket.assigns.space

    if socket.assigns.member do
      active = Meetings.active_for_space(space)

      assign(socket,
        active_meetings: active,
        upcoming_meetings: Meetings.upcoming_for_space(space, 20),
        past_meetings: Meetings.past_for_space(space, 50)
      )
    else
      assign(socket, active_meetings: [], upcoming_meetings: [], past_meetings: [])
    end
  end

  defp parse_id(id) do
    case Integer.parse(to_string(id)) do
      {n, _} -> n
      :error -> nil
    end
  end

  @impl true
  def handle_event("start-now", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)
    meeting = Meetings.get(parse_id(id))

    with %{} <- meeting,
         true <- meeting.space_id == socket.assigns.space.id,
         {:ok, started} <- Meetings.start_meeting(meeting, user) do
      {:noreply, push_navigate(socket, to: ~p"/m/#{started.code}")}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not start this meeting.")}
    end
  end

  def handle_event("cancel-meeting", %{"id" => id}, socket) do
    user = LiveHooks.current_user(socket)
    meeting = Meetings.get(parse_id(id))

    if meeting && meeting.space_id == socket.assigns.space.id do
      case Meetings.cancel_meeting(meeting, user) do
        {:ok, _} -> {:noreply, socket |> put_flash(:info, "Meeting cancelled") |> load_lists()}
        {:error, _} -> {:noreply, put_flash(socket, :error, "Could not cancel this meeting.")}
      end
    else
      {:noreply, put_flash(socket, :error, "Meeting not found.")}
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
      do: {:noreply, load_lists(socket)}

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="spaces" shell={:page}>
      <div class="page-mid">
        <div class="row between" style="flex-wrap:wrap;gap:10px">
          <div>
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
            </div>
            <h1 class="h-label" style="font-size:18px;margin-top:4px">
              <.ico name="video" class="icon-14" /><span>Meetings</span>
            </h1>
            <p class="t-xs muted" style="margin-top:2px">
              Live, upcoming and past meetings in {@space.name}.
            </p>
          </div>
        </div>

        <section :if={!@member} class="card" style="padding:28px;text-align:center;margin-top:12px">
          <.ico name="lock" class="icon-24" />
          <h2 class="h-label" style="justify-content:center;margin-top:8px">Members only</h2>
          <p class="t-sm muted mt8">Join {@space.name} to see its meetings.</p>
          <.link navigate={~p"/s/#{@space.slug}"} class="btn btn-primary mt12">
            Open {@space.name}
          </.link>
        </section>

        <section :if={@member && !@meetings_enabled} class="card" style="padding:20px;margin-top:12px">
          <p class="t-sm muted">Meetings are turned off on this server.</p>
        </section>

        <div :if={@member && @meetings_enabled} class="fgrid" style="margin-top:12px;gap:12px">
          <section :if={@active_meetings != []} class="panel" style="padding:14px">
            <div class="rail-head" style="padding:0 0 8px">
              <.hlabel icon="mic">Happening now</.hlabel>
            </div>
            <div :for={m <- @active_meetings} class="row between gap8" style="margin:6px 0">
              <div style="min-width:0">
                <.link navigate={~p"/m/#{m.code}"} class="nm">{m.title}</.link>
                <div class="t-xs muted">{m.status}</div>
              </div>
              <div class="row gap6">
                <button
                  :if={m.status == "waiting" && @can_start}
                  type="button"
                  class="btn btn-primary"
                  style="height:28px"
                  phx-click="start-now"
                  phx-value-id={m.id}
                >Start now</button>
                <button
                  :if={@can_start}
                  type="button"
                  class="btn btn-ghost"
                  style="height:28px"
                  phx-click="cancel-meeting"
                  phx-value-id={m.id}
                  data-confirm="Cancel this meeting?"
                >Cancel</button>
                <.link
                  :if={m.status == "live"}
                  navigate={~p"/m/#{m.code}"}
                  class="btn btn-primary"
                  style="height:28px"
                >Join</.link>
              </div>
            </div>
          </section>

          <section class="panel" style="padding:14px">
            <div class="rail-head" style="padding:0 0 8px">
              <.hlabel icon="calendar">Upcoming</.hlabel>
            </div>
            <p :if={@upcoming_meetings == []} class="t-xs muted">No scheduled meetings.</p>
            <div :for={m <- @upcoming_meetings} class="row between gap8" style="margin:6px 0">
              <div style="min-width:0">
                <.link navigate={~p"/m/#{m.code}"} class="nm">{m.title}</.link>
                <div class="t-xs muted">
                  {gmt1(m.scheduled_at, "%d %b %Y %H:%M")} GMT+1 · {m.start_mode}
                </div>
              </div>
              <button
                :if={@can_start}
                type="button"
                class="btn btn-ghost"
                style="height:28px"
                phx-click="cancel-meeting"
                phx-value-id={m.id}
                data-confirm="Cancel this meeting?"
              >Cancel</button>
            </div>
          </section>

          <section class="panel" style="padding:14px">
            <div class="rail-head" style="padding:0 0 8px">
              <.hlabel icon="history">Past meetings</.hlabel>
            </div>
            <p :if={@past_meetings == []} class="t-xs muted">No past meetings yet.</p>
            <div :for={m <- @past_meetings} class="row between gap8" style="margin:6px 0">
              <div style="min-width:0">
                <.link navigate={~p"/m/#{m.code}"} class="nm">{m.title}</.link>
                <div class="t-xs muted">
                  {gmt1(m.updated_at, "%d %b %Y %H:%M")} GMT+1
                </div>
              </div>
              <span class="tag tag-early">{m.status}</span>
            </div>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
