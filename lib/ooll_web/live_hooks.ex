defmodule OollWeb.LiveHooks do
  @moduledoc """
  Shared LiveView behaviour, mounted on every live session:
    * nav counts (unread notifications / DMs, spaces) kept live via PubSub
    * the +/- reaction event, rate-limited, for every page
    * live counter updates for reacted items (subscribe via `track/3`)
    * bookmark toggling and current path for meta tags
  """
  import Phoenix.LiveView
  import Phoenix.Component
  alias Ooll.{Notifications, Messages, Reactions, RateLimit, Meetings}

  # Pages that need a logged-in user. They live in the :public live_session,
  # so this hook enforces the same rule as UserAuth.require_authenticated.
  @authenticated_views [
    OollWeb.UserLive.Settings,
    OollWeb.ValuationLive,
    OollWeb.CompareLive,
    OollWeb.InputLive.New,
    OollWeb.ProjectLive.Form,
    OollWeb.MessagesLive,
    OollWeb.NotificationsLive,
    OollWeb.SavedLive,
    OollWeb.TeamLive.Index,
    OollWeb.TeamLive.Show,
    OollWeb.SpaceLive.Settings
  ]

  def on_mount(:default, _params, _session, socket) do
    user = current_user(socket)

    if is_nil(user) && protected_view?(socket) do
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:error, "You must log in to access this page.")
       |> Phoenix.LiveView.redirect(to: "/users/log-in")}
    else
      mount_public(socket, user)
    end
  end

  defp protected_view?(socket) do
    socket.view in @authenticated_views ||
      (socket.view == OollWeb.SpaceLive.Index && socket.assigns[:live_action] == :new)
  end

  defp mount_public(socket, user) do
    if connected?(socket) && user do
      Notifications.subscribe(user.id)
      Phoenix.PubSub.subscribe(Ooll.PubSub, Messages.inbox_topic(user.id))
      Phoenix.PubSub.subscribe(Ooll.PubSub, Meetings.user_topic(user.id))
    end

    socket =
      socket
      |> assign(:tracked, MapSet.new())
      |> assign_nav()
      |> attach_hook(:ooll_events, :handle_event, &handle_event/3)
      |> attach_hook(:ooll_info, :handle_info, &handle_info/2)
      |> attach_hook(:ooll_params, :handle_params, fn _params, url, socket ->
        {:cont, assign(socket, :current_path, URI.parse(url).path)}
      end)

    {:cont, socket}
  end

  def current_user(socket) do
    case socket.assigns[:current_scope] do
      %{user: u} -> u
      _ -> nil
    end
  end

  def assign_nav(socket) do
    user = current_user(socket)

    nav =
      if user do
        %{
          notifications: Notifications.unread_count(user.id),
          dms: Messages.unread_total(user.id),
          spaces: length(Ooll.Spaces.list_for_user(user))
        }
      else
        %{}
      end

    assign(socket, :nav, nav)
  end

  @doc "Subscribe to live counters for items shown on the page."
  def track(socket, type, ids) do
    if connected?(socket) do
      new =
        ids |> Enum.map(&{type, &1}) |> Enum.reject(&MapSet.member?(socket.assigns.tracked, &1))

      Enum.each(new, fn {t, id} -> Reactions.subscribe(t, id) end)
      assign(socket, :tracked, Enum.into(new, socket.assigns.tracked))
    else
      socket
    end
  end

  defp handle_event("react", %{"type" => type, "id" => id, "v" => v}, socket) do
    case current_user(socket) do
      nil ->
        {:halt,
         socket
         |> put_flash(:info, "Log in to like or dislike")
         |> push_navigate(to: "/users/log-in")}

      user ->
        with :ok <- RateLimit.check(:react, user.id),
             {:ok, res} <- Reactions.toggle(user, type, id, String.to_integer(v)) do
          {:halt,
           push_event(socket, "counts", %{
             key: "#{type}:#{id}",
             likes: res.likes,
             dislikes: res.dislikes,
             state: res.state
           })}
        else
          {:error, :rate_limited} -> {:halt, put_flash(socket, :error, "Slow down a little")}
          _ -> {:halt, socket}
        end
    end
  end

  defp handle_event("bookmark", %{"id" => id}, socket) do
    case current_user(socket) do
      nil ->
        {:halt, push_navigate(socket, to: "/users/log-in")}

      user ->
        saved = Ooll.Inputs.toggle_bookmark(user, String.to_integer(id))
        {:halt, put_flash(socket, :info, if(saved, do: "Saved", else: "Removed from saved"))}
    end
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  defp handle_info({:counts, type, id, counts}, socket) do
    {:halt, push_event(socket, "counts", Map.put(counts, :key, "#{type}:#{id}"))}
  end

  defp handle_info({kind, _} = _msg, socket) when kind in [:notification, :inbox] do
    pass(assign_nav(socket))
  end

  defp handle_info({:incoming_meeting, data}, socket) do
    {:halt, push_event(socket, "meeting:incoming", data)}
  end

  defp handle_info({:meeting_call_ended, code}, socket) do
    {:halt, push_event(socket, "meeting:force_end", %{"code" => code})}
  end

  defp handle_info({:meeting_mute_self, code}, socket) do
    {:halt, push_event(socket, "meeting:mute_self", %{"code" => code})}
  end

  defp handle_info({:meeting_unmute_self, code}, socket) do
    {:halt, push_event(socket, "meeting:unmute_self", %{"code" => code})}
  end

  defp handle_info({:meeting_removed, code}, socket) do
    {:halt, push_event(socket, "meeting:removed", %{"code" => code})}
  end

  defp handle_info(_msg, socket), do: pass(socket)

  # Let the LiveView see the message only if it implements handle_info/2
  # (every LiveView that does keeps a catch-all clause).
  defp pass(socket) do
    if function_exported?(socket.view, :handle_info, 2),
      do: {:cont, socket},
      else: {:halt, socket}
  end
end
