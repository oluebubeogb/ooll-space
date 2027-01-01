defmodule Ooll.Meetings.Participant do
  @moduledoc """
  Keeps one user in a meeting's Presence while their audio stays connected.

  Audio continues when the user moves to other pages, so Presence cannot live in
  the MeetingLive page process. One supervised process tracks each user.
  """
  use GenServer
  alias Ooll.{Meetings}
  alias OollWeb.Presence

  @ttl :timer.hours(2)

  def start_link({meeting_id, user, meta}) do
    GenServer.start_link(__MODULE__, {meeting_id, user, meta}, name: via(meeting_id, user.id))
  end

  @doc "Starts or updates the Presence entry for a user in a meeting."
  def join(meeting_id, user, meta \\ %{}) do
    case Registry.lookup(Ooll.MeetingParticipants, {meeting_id, user.id}) do
      [{pid, _}] ->
        GenServer.cast(pid, {:update, meta})
        {:ok, pid}

      [] ->
        DynamicSupervisor.start_child(
          Ooll.MeetingParticipantsSupervisor,
          {__MODULE__, {meeting_id, user, meta}}
        )
    end
  end

  @doc "Updates Presence flags for a user (muted, screensharing, hand)."
  def update(meeting_id, user_id, changes) do
    case Registry.lookup(Ooll.MeetingParticipants, {meeting_id, user_id}) do
      [{pid, _} ] -> GenServer.cast(pid, {:update, changes})
      [] -> :ok
    end

    :ok
  end

  @doc "Removes a user from the meeting Presence."
  def leave(meeting_id, user_id) do
    case Registry.lookup(Ooll.MeetingParticipants, {meeting_id, user_id}) do
      [{pid, _}] ->
        try do
          GenServer.stop(pid, :normal)
        catch
          :exit, _ -> :ok
        end

      [] ->
        :ok
    end
  end

  @doc "Removes everyone from a meeting Presence, for example when the meeting ends."
  def leave_all(meeting_id) do
    Ooll.MeetingParticipants
    |> Registry.select([{{{meeting_id, :_}, :"$1", :_}, [], [:"$1"]}])
    |> Enum.each(fn pid ->
      try do
        GenServer.stop(pid, :normal)
      catch
        :exit, _ -> :ok
      end
    end)

    :ok
  end

  @impl true
  def init({meeting_id, user, meta}) do
    base = %{
      name: user.name || user.username || "Member",
      username: user.username,
      avatar_key: user.avatar_key,
      avatar_color: user.avatar_color,
      role: "member",
      muted: false,
      screensharing: false,
      hand: false
    }

    data = Map.merge(base, atomize(meta))
    Presence.track(self(), Meetings.presence_topic(meeting_id), to_string(user.id), data)
    Process.send_after(self(), :expire, @ttl)
    {:ok, %{meeting_id: meeting_id, user_id: user.id, meta: data}}
  end

  @impl true
  def handle_cast({:update, changes}, state) do
    meta = Map.merge(state.meta, atomize(changes))

    Presence.update(
      self(),
      Meetings.presence_topic(state.meeting_id),
      to_string(state.user_id),
      meta
    )

    {:noreply, %{state | meta: meta}}
  end

  @impl true
  def handle_info(:expire, state) do
    {:stop, :normal, state}
  end

  def handle_info(_, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state) do
    Presence.untrack(self(), Meetings.presence_topic(state.meeting_id), to_string(state.user_id))
    :ok
  rescue
    _ -> :ok
  end

  defp via(meeting_id, user_id),
    do: {:via, Registry, {Ooll.MeetingParticipants, {meeting_id, user_id}}}

  defp atomize(map) when is_map(map), do: Map.new(map, fn {k, v} -> {to_atom_key(k), v} end)
  defp atomize(_), do: %{}

  defp to_atom_key(k) when is_atom(k), do: k
  defp to_atom_key("muted"), do: :muted
  defp to_atom_key("screensharing"), do: :screensharing
  defp to_atom_key("hand"), do: :hand
  defp to_atom_key("name"), do: :name
  defp to_atom_key("username"), do: :username
  defp to_atom_key("avatar_key"), do: :avatar_key
  defp to_atom_key("avatar_color"), do: :avatar_color
  defp to_atom_key("role"), do: :role
  defp to_atom_key(_), do: :unknown
end
