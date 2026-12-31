defmodule OollWeb.AdminMeetingsLive do
  @moduledoc """
  Admin: Space meetings. The platform admin turns video (camera) on or off for
  every Space, checks the LiveKit connection and sees TURN status. Space admins
  do not see a video switch.
  """
  use OollWeb, :live_view

  alias Ooll.{Meetings, LiveKit}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Meetings admin",
       health: nil,
       health_ok: false
     )
     |> load()}
  end

  defp load(socket) do
    assign(socket,
      video_enabled: Meetings.video_enabled?(),
      meetings_enabled: Meetings.enabled?(),
      livekit_configured: LiveKit.configured?(),
      livekit_url: LiveKit.url(),
      turn_url: LiveKit.turn_url()
    )
  end

  @impl true
  def handle_event("toggle_meetings", _params, socket) do
    enabled = not Meetings.enabled?()

    case Meetings.set_enabled(enabled) do
      {:ok, _} ->
        message =
          if enabled,
            do: "Meetings are on. Members can start and schedule meetings.",
            else: "Meetings are off. Meeting buttons and rooms are hidden everywhere."

        {:noreply, socket |> load() |> put_flash(:info, message)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not change the meetings setting.")}
    end
  end

  def handle_event("toggle_video", _params, socket) do
    enabled = not Meetings.video_enabled?()

    case Meetings.set_video_enabled(enabled) do
      {:ok, _} ->
        message =
          if enabled,
            do: "Video is on. Meetings now show the camera button in every Space.",
            else: "Video is off. Meetings use audio and screen share only."

        {:noreply, socket |> load() |> put_flash(:info, message)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not change the video setting.")}
    end
  end

  def handle_event("check_livekit", _params, socket) do
    case LiveKit.health() do
      {:ok, url} ->
        {:noreply, assign(socket, health: "LiveKit answered at #{url}", health_ok: true)}

      {:error, reason} ->
        {:noreply, assign(socket, health: reason, health_ok: false)}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="admin" shell={:page}>
      <div class="page-mid" style="max-width:960px">
        <div class="row between" style="flex-wrap:wrap;gap:10px">
          <div>
            <.link navigate={~p"/admin"} class="t-xs muted row gap6" style="align-items:center">
              <.ico name="back" class="icon-12" /> Admin
            </.link>
            <.hlabel icon="video" tag="h1" class="disc-title">Space meetings</.hlabel>
            <p class="t-sm muted" style="margin-top:2px">
              Platform controls for audio meetings, screen share and video. Space admins cannot change video.
            </p>
          </div>
        </div>

        <section class="card disc-panel" style="margin-top:14px;padding:14px">
          <div class="rail-head">
            <.hlabel icon="video">Space meetings</.hlabel>
            <span class={["tag", !@meetings_enabled && "tag-trend"]}>
              {if @meetings_enabled, do: "Meetings on", else: "Meetings off"}
            </span>
          </div>
          <p class="t-sm fg2" style="margin-top:6px">
            Turn all Space meetings on or off. The server env MEETINGS_ENABLED ({if @meetings_enabled,
              do: "on",
              else: "off or forced off by env"}) is checked too.
          </p>
          <div class="row gap6" style="margin-top:10px;flex-wrap:wrap;align-items:center">
            <button
              type="button"
              class="btn btn-soft"
              phx-click="toggle_meetings"
              phx-disable-with="Saving…"
            >
              <.ico name="video" class="icon-14" />
              {if @meetings_enabled, do: "Turn meetings off", else: "Turn meetings on"}
            </button>
            <span class="t-xs muted">Space admins do not see this switch.</span>
          </div>
        </section>

        <section class="card disc-panel" style="margin-top:14px;padding:14px">
          <div class="rail-head">
            <.hlabel icon="video">Video meetings</.hlabel>
            <span class={["tag", !@video_enabled && "tag-live"]}>
              {if @video_enabled, do: "Video on", else: "Video off"}
            </span>
          </div>
          <p class="t-sm fg2" style="margin-top:6px">
            {if @video_enabled,
              do: "Every live meeting shows the camera button. Members can turn their camera on. Screen share stays available.",
              else: "Meetings are audio-first with screen share only. No camera button is shown in meetings."}
          </p>
          <div class="row gap6" style="margin-top:10px;flex-wrap:wrap;align-items:center">
            <button
              type="button"
              class="btn btn-soft"
              phx-click="toggle_video"
              phx-disable-with="Saving…"
            >
              <.ico name="video" class="icon-14" />
              {if @video_enabled, do: "Turn video off", else: "Turn video on"}
            </button>
            <span class="t-xs muted">Space admins do not see this switch or a camera checkbox.</span>
          </div>
        </section>

        <section class="card disc-panel" style="margin-top:14px;padding:14px">
          <div class="rail-head">
            <.hlabel icon="pulse">Media server</.hlabel>
            <span class={["tag", !@livekit_configured && "tag-trend"]}>
              {if @livekit_configured, do: "Configured", else: "Missing env vars"}
            </span>
          </div>
          <p class="t-sm fg2" style="margin-top:6px">
            LiveKit URL: {if @livekit_url, do: @livekit_url, else: "not set"}
          </p>
          <p class="t-sm fg2" style="margin-top:4px">
            TURN relay: {if @turn_url,
              do: @turn_url,
              else: "not set. Meetings still work on most networks; set TURN_URL to help strict networks."}
          </p>
          <div class="row gap6" style="margin-top:10px;flex-wrap:wrap;align-items:center">
            <button type="button" class="btn btn-soft" phx-click="check_livekit" phx-disable-with="Checking…">
              <.ico name="pulse" class="icon-14" /> Check LiveKit
            </button>
            <span :if={@health} class={["tag", @health_ok && "tag-live"]}>{@health}</span>
          </div>
          <p class="t-xs muted" style="margin-top:8px">
            Without LIVEKIT_URL, LIVEKIT_API_KEY and LIVEKIT_API_SECRET, the meeting page shows a setup notice and no media connects.
          </p>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
