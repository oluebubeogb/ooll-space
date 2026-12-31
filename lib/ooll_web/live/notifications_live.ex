defmodule OollWeb.NotificationsLive do
  @moduledoc "In-app notifications, live, with endless scroll."
  use OollWeb, :live_view

  alias Ooll.Notifications
  alias OollWeb.LiveHooks

  @page 25

  @impl true
  def mount(_params, _session, socket) do
    user = LiveHooks.current_user(socket)

    {:ok,
     socket
     |> assign(page_title: "Notifications", offset: 0, more: true, uid: user.id)
     |> stream(:items, [])
     |> load()
     |> then(fn s ->
       if connected?(s), do: Notifications.mark_all_read(user.id)
       s
     end)}
  end

  defp load(%{assigns: %{more: false}} = socket), do: socket

  defp load(socket) do
    items = Notifications.list(socket.assigns.uid, socket.assigns.offset, @page)

    socket
    |> stream(:items, items)
    |> assign(
      offset: socket.assigns.offset + length(items),
      more: length(items) == @page,
      empty: socket.assigns.offset == 0 and items == []
    )
  end

  @impl true
  def handle_event("load-more", _, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_info({:notification, id}, socket) when is_integer(id) do
    case Ooll.Repo.get(Ooll.Notifications.Notification, id) do
      nil ->
        {:noreply, socket}

      n ->
        Notifications.mark_all_read(socket.assigns.uid)
        {:noreply, stream_insert(socket, :items, Ooll.Repo.preload(n, :actor), at: 0)}
    end
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp kind_icon("dm"), do: "message"

  defp kind_icon(k) when k in ~w(join_request join_accepted join_declined space_request),
    do: "userplus"

  defp kind_icon(k) when k in ~w(comment reply), do: "reply"
  defp kind_icon("verified"), do: "shield"
  defp kind_icon(k) when k in ~w(github_profile_linked github_profile_conflict), do: "gh"

  defp kind_icon(k)
       when k in ~w(meeting_started meeting_waiting meeting_cancelled meeting_reminder meeting_input_shared),
       do: "video"
  defp kind_icon(_), do: "bell"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active="notifications"
      shell={:page}
    >
      <div class="page-narrow">
        <.header icon="bell">
          Notifications<:subtitle>
            Replies, join requests, messages. Emails go out at most every 15 minutes, and you can turn them off in settings.
          </:subtitle>
        </.header>
        <div
          id="notifs"
          class="card"
          style="padding:4px 0"
          phx-update="stream"
          phx-viewport-bottom={@more && "load-more"}
        >
          <.link
            :for={{dom_id, n} <- @streams.items}
            id={dom_id}
            navigate={n.url || Notifications.url_for(n.kind, n.data)}
            class={["notif", is_nil(n.read_at) && "unread"]}
          >
            <span class="notif-ico"><.ico name={kind_icon(n.kind)} class="icon-14" /></span>
            <.av :if={n.actor} user={n.actor} size="av-sm" />
            <div style="min-width:0" class="grow">
              <div class="t-sm">{Notifications.text(n)}</div>
              <div :if={n.data["body"]} class="t-xs muted truncate">{n.data["body"]}</div>
            </div>
            <span class="t-xs muted mono">{ago(n.inserted_at)}</span>
          </.link>
        </div>
        <p :if={@empty} class="empty">You're all caught up.</p>
      </div>
    </Layouts.app>
    """
  end
end
