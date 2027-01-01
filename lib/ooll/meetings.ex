defmodule Ooll.Meetings do
  @moduledoc """
  Space meetings: instant and scheduled audio meetings, permissions, status
  changes, Presence, notifications and Input sharing.
  """
  import Ecto.Query
  alias Ooll.{Repo, Spaces, Notifications, LiveKit, ShortId}
  alias Ooll.Accounts.User
  alias Ooll.Projects.Project
  alias Ooll.Spaces.{Space, SpaceMember, Channel}
  alias Ooll.Meetings.{Meeting, Share, Event}
  alias Ooll.Inputs.Input
  alias OollWeb.Presence

  @starter_roles ~w(admin partner moderator member)
  @default_roles ~w(admin partner moderator)
  @active_statuses ~w(live waiting)
  @code_alphabet ~c"abcdefghijklmnopqrstuvwxyz0123456789"
  @code_length 9

  @default_settings %{
    "default_start_mode" => "manual",
    "allow_screenshare" => true,
    "allow_video" => false,
    "max_participants" => 50
  }

  @doc "Meetings are on when the server env allows them and the platform admin switch is on."
  def enabled? do
    Application.get_env(:ooll, :meetings_enabled, true) != false and
      Ooll.GitHub.Settings.get("meetings_enabled") != false
  end

  def set_enabled(enabled?) when is_boolean(enabled?) do
    Ooll.GitHub.Settings.put("meetings_enabled", enabled?)
  end

  @doc "Platform admin switch for camera video. Space admins cannot change it."
  def video_enabled?, do: Ooll.GitHub.Settings.get("meetings_video_enabled") == true

  def set_video_enabled(enabled?) when is_boolean(enabled?) do
    Ooll.GitHub.Settings.put("meetings_video_enabled", enabled?)
  end

  def topic(meeting_id), do: "meeting:#{meeting_id}"
  def presence_topic(meeting_id), do: "presence:meeting:#{meeting_id}"
  def user_topic(user_id), do: "meetings:user:#{user_id}"

  @doc "Tells Space members that a meeting just went live, so their page can ring."
  def ring_members(%Meeting{} = meeting, actor_id \\ nil) do
    if enabled?() do
      space = space_of(meeting)
      actor = actor_id && Repo.get(User, actor_id)

      data = %{
        "code" => meeting.code,
        "title" => meeting.title,
        "space" => space && space.name,
        "space_slug" => space && space.slug,
        "actor" => (actor && (actor.name || actor.username)) || "A member"
      }

      Repo.all(
        from m in SpaceMember,
          where: m.space_id == ^meeting.space_id and m.status == "active",
          select: m.user_id
      )
      |> Enum.reject(&(&1 == actor_id))
      |> Enum.each(fn uid ->
        Phoenix.PubSub.broadcast(Ooll.PubSub, user_topic(uid), {:incoming_meeting, data})
      end)
    end

    :ok
  end

  ## Settings and permissions ------------------------------------------------

  def starter_roles(%Space{} = space), do: space.meeting_starter_roles || @default_roles

  def settings(%Space{} = space) do
    Map.merge(@default_settings, space.meeting_settings || %{})
    |> Map.put("allow_video", video_enabled?())
  end

  def can_start_meeting?(%Space{} = space, %User{} = user) do
    case Spaces.membership(space, user) do
      %SpaceMember{status: "active", role: role} -> role in starter_roles(space)
      _ -> false
    end
  end

  def can_start_meeting?(_, _), do: false

  def can_join_meeting?(%Meeting{} = meeting, %User{} = user) do
    case space_of(meeting) do
      nil -> false
      space -> Spaces.member?(space, user)
    end
  end

  def can_join_meeting?(_, _), do: false

  def can_manage_meeting?(%Meeting{created_by_id: cid}, %User{id: uid}) when cid == uid, do: true

  def can_manage_meeting?(%Meeting{} = meeting, %User{} = user) do
    case space_of(meeting) do
      nil ->
        false

      space ->
        case Spaces.membership(space, user) do
          %SpaceMember{status: "active", role: role} ->
            role in ~w(admin moderator) or role in starter_roles(space)

          _ ->
            false
        end
    end
  end

  def can_manage_meeting?(_, _), do: false

  def can_share_input?(%Meeting{status: "live"} = meeting, %User{} = user),
    do: can_join_meeting?(meeting, user)

  def can_share_input?(_, _), do: false

  def can_focus_share?(%Meeting{} = meeting, %Share{} = share, %User{} = user) do
    share.shared_by_id == user.id or can_manage_meeting?(meeting, user)
  end

  def can_focus_share?(_, _, _), do: false

  ## Reads -------------------------------------------------------------------

  def get(id) when is_integer(id) do
    Repo.get(Meeting, id)
    |> case do
      nil -> nil
      m -> Repo.preload(m, [:creator, :started_by, :channel, :space])
    end
  end

  def get(_), do: nil

  def get!(id) do
    Repo.get!(Meeting, id)
    |> Repo.preload([:creator, :started_by, :channel, :space])
  end

  @doc "Looks up a meeting by its short URL code. Falls back to the numeric id."
  def get_by_code(code) when is_binary(code) do
    code = code |> String.trim() |> String.downcase()

    case Repo.get_by(Meeting, code: code) do
      nil ->
        case Integer.parse(code) do
          {n, ""} -> get(n)
          _ -> nil
        end

      meeting ->
        Repo.preload(meeting, [:creator, :started_by, :channel, :space])
    end
  end

  def get_by_code(_), do: nil

  @doc "Short URL-safe meeting code, e.g. `7yt68nn13`. Unique in the database."
  def generate_code do
    id =
      for <<b <- :crypto.strong_rand_bytes(@code_length)>>, into: "" do
        <<Enum.at(@code_alphabet, rem(b, 36))>>
      end

    cond do
      not (String.match?(id, ~r/[0-9]/) and String.match?(id, ~r/[a-z]/)) -> generate_code()
      Repo.exists?(from m in Meeting, where: m.code == ^id) -> generate_code()
      true -> id
    end
  end

  def active_for_space(%Space{id: sid}) do
    Repo.all(
      from m in Meeting,
        where: m.space_id == ^sid and m.status in ^@active_statuses,
        order_by: [desc: m.started_at, desc: m.inserted_at]
    )
  end

  def upcoming_for_space(%Space{id: sid}, limit \\ 5) do
    now = DateTime.utc_now(:second)

    Repo.all(
      from m in Meeting,
        where: m.space_id == ^sid and m.status == "scheduled" and m.scheduled_at >= ^now,
        order_by: [asc: m.scheduled_at],
        limit: ^limit,
        preload: [:creator, :channel]
    )
  end

  def past_for_space(%Space{id: sid}, limit \\ 10) do
    Repo.all(
      from m in Meeting,
        where: m.space_id == ^sid and m.status in ["ended", "cancelled"],
        order_by: [desc: m.updated_at],
        limit: ^limit,
        preload: [:creator, :channel]
    )
  end

  ## Create instant ----------------------------------------------------------

  def create_instant(%Space{} = space, %User{} = user, attrs \\ %{}) do
    attrs = stringify(attrs)

    cond do
      not enabled?() ->
        {:error, :disabled}

      not can_start_meeting?(space, user) ->
        {:error, :forbidden}

      true ->
        settings = settings(space)
        now = DateTime.utc_now(:second)
        channel = resolve_channel(space, attrs["channel_id"])

        %Meeting{}
        |> Meeting.changeset(%{
          space_id: space.id,
          channel_id: channel && channel.id,
          title: title_for(attrs["title"], space),
          description: description(attrs["description"]),
          status: "live",
          start_mode: "manual",
          started_at: now,
          started_by_id: user.id,
          created_by_id: user.id,
          livekit_room_name: LiveKit.room_name(space.id, ShortId.generate()),
          code: generate_code(),
          locked: false,
          max_participants: setting_integer(settings["max_participants"], 2, 500, 50),
          settings: %{
            "allow_screenshare" => settings["allow_screenshare"] != false,
            "allow_video" => video_enabled?()
          }
        })
        |> Repo.insert()
        |> case do
          {:ok, meeting} ->
            meeting = get!(meeting.id)
            log_event(meeting, user, "started")
            broadcast(meeting, {:meeting_started, meeting})
            ring_members(meeting, user.id)
            notify_members(meeting, "meeting_started", user, meeting_data(meeting, space))
            {:ok, meeting}

          error ->
            error
        end
    end
  end

  ## Schedule -----------------------------------------------------------------

  def schedule(%Space{} = space, %User{} = user, attrs) do
    attrs = stringify(attrs)

    with true <- enabled?() || {:error, :disabled},
         true <- can_start_meeting?(space, user) || {:error, :forbidden},
         {:ok, scheduled_at} <- parse_datetime(attrs["scheduled_at"]),
         :ok <- validate_future(scheduled_at),
         {:ok, meeting} <- insert_scheduled(space, user, attrs, scheduled_at) do
      enqueue_start(meeting)
      enqueue_reminder(meeting)
      meeting = get!(meeting.id)
      log_event(meeting, user, "scheduled", %{"scheduled_at" => DateTime.to_iso8601(meeting.scheduled_at)})
      broadcast(meeting, {:meeting_created, meeting})
      {:ok, meeting}
    end
  end

  defp insert_scheduled(space, user, attrs, scheduled_at) do
    settings = settings(space)
    channel = resolve_channel(space, attrs["channel_id"])

    mode =
      if attrs["start_mode"] in ~w(auto manual) do
        attrs["start_mode"]
      else
        settings["default_start_mode"] || "manual"
      end

    %Meeting{}
    |> Meeting.changeset(%{
      space_id: space.id,
      channel_id: channel && channel.id,
      title: title_for(attrs["title"], space),
      description: description(attrs["description"]),
      status: "scheduled",
      start_mode: mode,
      scheduled_at: scheduled_at,
      created_by_id: user.id,
      livekit_room_name: LiveKit.room_name(space.id, ShortId.generate()),
      code: generate_code(),
      locked: false,
      max_participants: setting_integer(settings["max_participants"], 2, 500, 50),
      settings: %{
        "allow_screenshare" => settings["allow_screenshare"] != false,
        "allow_video" => video_enabled?()
      }
    })
    |> Repo.insert()
  end

  defp enqueue_start(%Meeting{scheduled_at: at, id: id}) do
    delay = max(DateTime.diff(at, DateTime.utc_now(:second), :second), 0)

    %{meeting_id: id}
    |> Ooll.Workers.MeetingStarter.new(schedule_in: delay)
    |> Oban.insert()
  end

  defp enqueue_reminder(%Meeting{scheduled_at: at, id: id}) do
    remind_at = DateTime.add(at, -15 * 60, :second)
    delay = max(DateTime.diff(remind_at, DateTime.utc_now(:second), :second), 0)

    %{meeting_id: id}
    |> Ooll.Workers.MeetingReminder.new(schedule_in: delay)
    |> Oban.insert()
  end

  ## Status changes -----------------------------------------------------------

  @doc "Permitted user starts a waiting or scheduled meeting now."
  def start_meeting(%Meeting{} = meeting, %User{} = user) do
    meeting = get!(meeting.id)
    space = meeting.space

    cond do
      not enabled?() ->
        {:error, :disabled}

      meeting.status not in ~w(scheduled waiting) ->
        {:error, :not_startable}

      not can_start_meeting?(space, user) ->
        {:error, :forbidden}

      true ->
        now = DateTime.utc_now(:second)

        {:ok, updated} =
          meeting
          |> Ecto.Changeset.change(
            status: "live",
            started_at: meeting.started_at || now,
            started_by_id: user.id
          )
          |> Repo.update()

        updated = get!(updated.id)
        log_event(updated, user, "started")
        broadcast(updated, {:meeting_started, updated})
        ring_members(updated, user.id)
        notify_members(updated, "meeting_started", user, meeting_data(updated, space))
        {:ok, updated}
    end
  end

  @doc "Called by the scheduler at scheduled_at. Auto goes live, manual waits."
  def scheduled_tick(%Meeting{} = meeting) do
    meeting = get!(meeting.id)

    if meeting.status == "scheduled" do
      if meeting.start_mode == "auto" do
        now = DateTime.utc_now(:second)

        {:ok, updated} =
          meeting
          |> Ecto.Changeset.change(
            status: "live",
            started_at: now,
            started_by_id: meeting.created_by_id
          )
          |> Repo.update()

        updated = get!(updated.id)
        log_event(updated, updated.creator, "auto_started")
        broadcast(updated, {:meeting_started, updated})
        ring_members(updated, nil)
        notify_members(updated, "meeting_started", updated.creator, meeting_data(updated, updated.space))
        :ok
      else
        {:ok, updated} =
          meeting |> Ecto.Changeset.change(status: "waiting") |> Repo.update()

        updated = get!(updated.id)
        log_event(updated, updated.creator, "waiting")
        broadcast(updated, {:meeting_waiting, updated})
        notify_members(updated, "meeting_waiting", updated.creator, meeting_data(updated, updated.space))
        :ok
      end
    else
      :ok
    end
  end

  def end_meeting(%Meeting{} = meeting, %User{} = user) do
    meeting = get!(meeting.id)

    if can_manage_meeting?(meeting, user) do
      now = DateTime.utc_now(:second)

      {:ok, updated} =
        meeting
        |> Ecto.Changeset.change(status: "ended", ended_at: meeting.ended_at || now)
        |> Repo.update()

      updated = get!(updated.id)
      log_event(updated, user, "ended")
      broadcast(updated, {:meeting_ended, updated})
      Ooll.Meetings.Participant.leave_all(updated.id)
      tell_members_call_ended(updated)
      {:ok, updated}
    else
      {:error, :forbidden}
    end
  end

  def cancel_meeting(%Meeting{} = meeting, %User{} = user) do
    meeting = get!(meeting.id)

    cond do
      not can_manage_meeting?(meeting, user) ->
        {:error, :forbidden}

      meeting.status not in ~w(scheduled waiting) ->
        {:error, :not_cancellable}

      true ->
        {:ok, updated} =
          meeting |> Ecto.Changeset.change(status: "cancelled") |> Repo.update()

        updated = get!(updated.id)
        log_event(updated, user, "cancelled")
        broadcast(updated, {:meeting_cancelled, updated})
        notify_members(updated, "meeting_cancelled", user, meeting_data(updated, updated.space))
        {:ok, updated}
    end
  end

  def token(%Meeting{} = meeting, %User{} = user) do
    host = can_manage_meeting?(meeting, user)

    cond do
      not enabled?() ->
        {:error, :disabled}

      not can_join_meeting?(meeting, user) ->
        {:error, :forbidden}

      meeting.status not in @active_statuses ->
        {:error, :not_live}

      meeting.locked and not host ->
        {:error, :locked}

      not host and participant_count(meeting) > meeting.max_participants ->
        {:error, :full}

      true ->
        LiveKit.create_token(user, meeting, host: host)
    end
  end

  @doc "Number of people currently in the room, from Presence."
  def participant_count(%Meeting{id: id}), do: map_size(Presence.list(presence_topic(id)))

  ## Host controls ----------------------------------------------------------

  def set_locked(%Meeting{} = meeting, %User{} = user, locked?) when is_boolean(locked?) do
    meeting = get!(meeting.id)

    if can_manage_meeting?(meeting, user) and meeting.status in ~w(scheduled waiting live) do
      {:ok, updated} = meeting |> Ecto.Changeset.change(locked: locked?) |> Repo.update()
      updated = get!(updated.id)
      log_event(updated, user, if(locked?, do: "locked", else: "unlocked"))
      broadcast(updated, {:meeting_locked, updated})
      {:ok, updated}
    else
      {:error, :forbidden}
    end
  end

  def mute_all(%Meeting{} = meeting, %User{} = user) do
    meeting = get!(meeting.id)

    cond do
      meeting.status != "live" ->
        {:error, :not_live}

      not can_manage_meeting?(meeting, user) ->
        {:error, :forbidden}

      true ->
        log_event(meeting, user, "mute_all")
        broadcast(meeting, {:meeting_mute_all, meeting})
        :ok
    end
  end

  @doc "Manager mutes one participant's microphone."
  def mute_participant(%Meeting{} = meeting, %User{} = user, target_id) do
    meeting = get!(meeting.id)

    with true <- can_manage_meeting?(meeting, user) || {:error, :forbidden},
         {:ok, uid} <- participant_id(meeting, target_id) do
      if uid != user.id do
        Ooll.Meetings.Participant.update(meeting.id, uid, %{muted: true})
        Phoenix.PubSub.broadcast(Ooll.PubSub, user_topic(uid), {:meeting_mute_self, meeting.code})
        log_event(meeting, user, "muted_participant", %{"user_id" => uid})
      end

      :ok
    end
  end

  @doc "Manager unmutes one participant's microphone."
  def unmute_participant(%Meeting{} = meeting, %User{} = user, target_id) do
    meeting = get!(meeting.id)

    with true <- can_manage_meeting?(meeting, user) || {:error, :forbidden},
         {:ok, uid} <- participant_id(meeting, target_id) do
      if uid != user.id do
        Ooll.Meetings.Participant.update(meeting.id, uid, %{muted: false})
        Phoenix.PubSub.broadcast(Ooll.PubSub, user_topic(uid), {:meeting_unmute_self, meeting.code})
        log_event(meeting, user, "unmuted_participant", %{"user_id" => uid})
      end

      :ok
    end
  end

  @doc "Manager removes one participant from the meeting."
  def eject_participant(%Meeting{} = meeting, %User{} = user, target_id) do
    meeting = get!(meeting.id)

    with true <- can_manage_meeting?(meeting, user) || {:error, :forbidden},
         {:ok, uid} <- participant_id(meeting, target_id),
         true <- uid != user.id || {:error, :forbidden} do
      Ooll.Meetings.Participant.leave(meeting.id, uid)
      Phoenix.PubSub.broadcast(Ooll.PubSub, user_topic(uid), {:meeting_removed, meeting.code})
      log_event(meeting, user, "ejected_participant", %{"user_id" => uid})
      :ok
    end
  end

  defp participant_id(%Meeting{id: mid}, target_id) do
    case Integer.parse(to_string(target_id)) do
      {uid, _} ->
        case Registry.lookup(Ooll.MeetingParticipants, {mid, uid}) do
          [{_pid, _}] -> {:ok, uid}
          [] -> {:error, :not_found}
        end

      :error ->
        {:error, :not_found}
    end
  end

  def send_reminder(%Meeting{} = meeting) do
    meeting = get!(meeting.id)

    if meeting.status in ~w(scheduled waiting) do
      notify_members(meeting, "meeting_reminder", nil, meeting_data(meeting, meeting.space))
    end

    :ok
  end

  @doc "Live meetings in Spaces where this user is an active member."
  def live_for_user(%User{id: uid}) do
    if enabled?() do
      Repo.all(
        from m in Meeting,
          join: sm in SpaceMember,
          on: sm.space_id == m.space_id and sm.user_id == ^uid and sm.status == "active",
          where: m.status == "live",
          order_by: [desc: m.started_at, desc: m.id],
          preload: [:space, :channel]
      )
    else
      []
    end
  end

  def live_for_user(_), do: []

  @doc "Space ids that have at least one live meeting."
  def live_space_ids do
    Repo.all(from m in Meeting, where: m.status == "live", select: m.space_id)
    |> MapSet.new()
  end

  @doc "Audit trail for a meeting, newest first."
  def list_events(%Meeting{id: mid}, limit \\ 50) do
    Repo.all(
      from e in Event,
        where: e.meeting_id == ^mid,
        order_by: [desc: e.inserted_at, desc: e.id],
        limit: ^limit,
        preload: [:user]
    )
  end

  ## Space meeting settings ---------------------------------------------------

  def update_space_settings(%Space{} = space, %User{} = user, attrs) do
    if Spaces.admin?(space, user) do
      attrs = stringify(attrs)

      roles =
        attrs["starter_roles"]
        |> List.wrap()
        |> List.flatten()
        |> Enum.filter(&(&1 in @starter_roles))
        |> Enum.uniq()

      roles = if roles == [], do: @default_roles, else: roles

      settings = %{
        "default_start_mode" =>
          if(attrs["default_start_mode"] in ~w(auto manual),
            do: attrs["default_start_mode"],
            else: "manual"
          ),
        "allow_screenshare" => truthy?(attrs["allow_screenshare"]),
        "allow_video" => video_enabled?(),
        "max_participants" => setting_integer(attrs["max_participants"], 2, 200, 50)
      }

      space
      |> Ecto.Changeset.change(meeting_starter_roles: roles, meeting_settings: settings)
      |> Repo.update()
    else
      {:error, :forbidden}
    end
  end

  ## Input sharing ------------------------------------------------------------

  def list_shares(%Meeting{id: mid}) do
    Repo.all(
      from s in Share,
        where: s.meeting_id == ^mid,
        order_by: [asc: s.position, asc: s.inserted_at],
        preload: [input: [:author, :project], shared_by: []]
    )
    |> Enum.map(&load_share_subject/1)
  end

  defp load_share_subject(%Share{subject_type: "input"} = s), do: %{s | subject: s.input}

  defp load_share_subject(%Share{subject_type: type, subject_id: sid} = s) do
    %{s | subject: find_subject(type, sid)}
  end

  def share_input(%Meeting{} = meeting, %User{} = user, input_id) do
    meeting = get!(meeting.id)

    with true <- can_share_input?(meeting, user) || {:error, :forbidden},
         %Input{} = input <- find_input(input_id) || {:error, :not_found} do
      case Repo.get_by(Share, meeting_id: meeting.id, input_id: input.id) do
        %Share{} = share ->
          {:ok, share, input}

        nil ->
          pos =
            Repo.aggregate(from(s in Share, where: s.meeting_id == ^meeting.id), :count)

          attrs = %{
            meeting_id: meeting.id,
            input_id: input.id,
            subject_type: "input",
            subject_id: input.id,
            shared_by_id: user.id,
            focused: false,
            position: pos + 1
          }

          %Share{}
          |> Share.changeset(attrs)
          |> Repo.insert()
          |> case do
            {:ok, share} ->
              share = Repo.preload(share, [input: [:author, :project], shared_by: []])
              log_event(meeting, user, "input_shared", %{"input_id" => input.id})
              broadcast(meeting, {:input_shared, share, share.input})
              notify_shared(meeting, user, share.input)
              {:ok, share, share.input}

            {:error, _cs} ->
              {:error, :failed}
          end
      end
    end
  end

  @doc "Pins a person, project, Space or Input into a live meeting."
  def share_subject(%Meeting{} = meeting, %User{} = user, "input", id),
    do: share_input(meeting, user, id)

  def share_subject(%Meeting{} = meeting, %User{} = user, type, id)
      when type in ~w(user project space) do
    meeting = get!(meeting.id)

    with true <- can_share_input?(meeting, user) || {:error, :forbidden},
         %{} = subject <- find_subject(type, id) || {:error, :not_found} do
      case Repo.get_by(Share, meeting_id: meeting.id, subject_type: type, subject_id: subject.id) do
        %Share{} = share ->
          {:ok, share, subject}

        nil ->
          pos =
            Repo.aggregate(from(s in Share, where: s.meeting_id == ^meeting.id), :count)

          attrs = %{
            meeting_id: meeting.id,
            subject_type: type,
            subject_id: subject.id,
            shared_by_id: user.id,
            focused: false,
            position: pos + 1
          }

          %Share{}
          |> Share.changeset(attrs)
          |> Repo.insert()
          |> case do
            {:ok, share} ->
              share = Repo.preload(share, shared_by: [])
              share = load_share_subject(share)
              log_event(meeting, user, "input_shared", %{"subject_type" => type, "subject_id" => subject.id})
              broadcast(meeting, {:input_shared, share, share.subject})
              {:ok, share, share.subject}

            {:error, _cs} ->
              {:error, :failed}
          end
      end
    end
  end

  def share_subject(_, _, _, _), do: {:error, :not_found}

  def unshare_input(%Meeting{} = meeting, %User{} = user, share_id) do
    meeting = get!(meeting.id)

    with %Share{} = share <- find_share(meeting, share_id) || {:error, :not_found},
         true <- can_focus_share?(meeting, share, user) || {:error, :forbidden} do
      Repo.delete(share)
      log_event(meeting, user, "input_unshared", %{"input_id" => share.input_id})
      broadcast(meeting, {:input_unshared, share.id})
      :ok
    end
  end

  def focus_input(%Meeting{} = meeting, %User{} = user, share_id) do
    meeting = get!(meeting.id)

    with true <- meeting.status == "live" || {:error, :not_live},
         %Share{} = share <- find_share(meeting, share_id) || {:error, :not_found},
         true <- can_focus_share?(meeting, share, user) || {:error, :forbidden} do
      new_value = not share.focused

      {:ok, updated} =
        Repo.transaction(fn ->
          if new_value do
            Repo.update_all(from(s in Share, where: s.meeting_id == ^meeting.id),
              set: [focused: false]
            )
          end

          share
          |> Ecto.Changeset.change(focused: new_value)
          |> Repo.update!()
        end)

      updated =
        updated
        |> Repo.preload([input: [:author, :project], shared_by: []])
        |> load_share_subject()

      log_event(meeting, user, "input_focused", %{"input_id" => updated.input_id, "focused" => updated.focused})
      broadcast(meeting, {:input_focused, updated})
      {:ok, updated}
    end
  end

  @doc "Search Inputs, people, projects and Spaces to pin into a meeting."
  def search_results(term, limit \\ 4)
  def search_results(nil, limit), do: search_results("", limit)

  def search_results(term, limit) when is_binary(term) do
    term = String.trim(term)

    if term == "" do
      search_inputs("", 8) |> Enum.map(&input_result/1)
    else
      inputs = Ooll.Inputs.search(term, limit) |> Enum.map(&input_result/1)
      projects = Ooll.Projects.search(term, limit) |> Enum.map(&project_result/1)
      spaces = Ooll.Spaces.search(term, limit) |> Enum.map(&space_result/1)
      users = Ooll.Accounts.search_users(term, limit) |> Enum.map(&user_result/1)
      inputs ++ projects ++ spaces ++ users
    end
  end

  defp input_result(i) do
    %{type: "input", id: i.id, title: i.title, sub: "#{i.project.title} · #{i.short_id}"}
  end

  defp project_result(p), do: %{type: "project", id: p.id, title: p.title, sub: "Project"}
  defp space_result(s), do: %{type: "space", id: s.id, title: s.name, sub: "Space"}

  defp user_result(u) do
    %{type: "user", id: u.id, title: u.name || u.username, sub: "@#{u.username}"}
  end

  def search_inputs(term, limit \\ 8)
  def search_inputs(nil, limit), do: search_inputs("", limit)

  def search_inputs(term, limit) when is_binary(term) do
    term = String.trim(term)

    if term == "" do
      ids =
        Repo.all(
          from i in Input,
            where: is_nil(i.hidden_at),
            order_by: [desc: i.inserted_at, desc: i.id],
            limit: ^limit,
            select: i.id
        )

      Ooll.Inputs.get_many(ids, nil) |> Ooll.Inputs.order_as(ids)
    else
      Ooll.Inputs.search(term, limit)
    end
  end

  ## Helpers -----------------------------------------------------------------

  defp find_subject("user", id) when is_integer(id), do: Repo.get(User, id)

  defp find_subject("project", id) when is_integer(id) do
    case Repo.get(Project, id) do
      nil -> nil
      project -> Repo.preload(project, :owner)
    end
  end

  defp find_subject("space", id) when is_integer(id), do: Repo.get(Space, id)
  defp find_subject(_, _), do: nil

  defp find_input(id) when is_integer(id), do: Repo.get(Input, id)
  defp find_input(id) when is_binary(id) do
    case Integer.parse(id) do
      {n, _} -> Repo.get(Input, n)
      :error -> nil
    end
  end
  defp find_input(_), do: nil

  defp find_share(%Meeting{id: mid}, share_id) do
    case Integer.parse(to_string(share_id)) do
      {n, _} ->
        Repo.get(Share, n)
        |> case do
          %Share{meeting_id: ^mid} = s -> s
          _ -> nil
        end

      :error ->
        nil
    end
  end

  defp space_of(%Meeting{space: %Space{} = space}), do: space

  defp space_of(%Meeting{space_id: sid}) when is_integer(sid) do
    case Repo.get(Space, sid) do
      nil -> nil
      space -> Repo.preload(space, :channels)
    end
  end

  defp space_of(_), do: nil

  defp resolve_channel(_space, nil), do: nil
  defp resolve_channel(_space, ""), do: nil

  defp resolve_channel(%Space{id: sid}, channel_id) do
    case Integer.parse(to_string(channel_id)) do
      {n, _} -> Repo.one(from c in Channel, where: c.id == ^n and c.space_id == ^sid)
      :error -> nil
    end
  end

  defp broadcast(%Meeting{id: id, space_id: sid}, event) do
    Phoenix.PubSub.broadcast(Ooll.PubSub, topic(id), event)
    Phoenix.PubSub.broadcast(Ooll.PubSub, Spaces.space_topic(sid), event)
    :ok
  end

  defp tell_members_call_ended(%Meeting{code: code, space_id: sid}) do
    Repo.all(
      from m in SpaceMember,
        where: m.space_id == ^sid and m.status == "active",
        select: m.user_id
    )
    |> Enum.each(fn uid ->
      Phoenix.PubSub.broadcast(Ooll.PubSub, user_topic(uid), {:meeting_call_ended, code})
    end)

    :ok
  end

  defp notify_members(%Meeting{space_id: sid}, kind, actor, data) do
    Repo.all(
      from m in SpaceMember,
        where: m.space_id == ^sid and m.status == "active",
        select: m.user_id
    )
    |> Enum.each(fn uid -> Notifications.notify(uid, kind, actor, data) end)

    :ok
  end

  defp notify_shared(%Meeting{} = meeting, user, input) do
    data =
      meeting_data(meeting, meeting.space)
      |> Map.merge(%{"short_id" => input.short_id, "input_title" => input.title})

    notify_members(meeting, "meeting_input_shared", user, data)
  end

  defp meeting_data(meeting, space) do
    %{
      "meeting_id" => meeting.id,
      "meeting_code" => meeting.code,
      "title" => meeting.title,
      "space" => space.name,
      "space_slug" => space.slug
    }
  end

  defp log_event(%Meeting{} = meeting, user, kind, data \\ %{}) do
    Repo.insert(%Event{
      meeting_id: meeting.id,
      space_id: meeting.space_id,
      user_id: user && user.id,
      kind: kind,
      data: data
    })

    :ok
  end

  defp parse_datetime(value) when is_binary(value) do
    value = String.trim(value)

    case NaiveDateTime.from_iso8601(value) do
      {:ok, naive} ->
        # Meeting forms use GMT+1 wall-clock time. Store the matching UTC time.
        {:ok, DateTime.add(DateTime.from_naive!(naive, "Etc/UTC"), -3600, :second)}

      _ ->
        case DateTime.from_iso8601(value) do
          {:ok, dt, _} -> {:ok, DateTime.truncate(dt, :second)}
          _ -> {:error, :invalid_datetime}
        end
    end
  end

  defp parse_datetime(%DateTime{} = dt), do: {:ok, DateTime.truncate(dt, :second)}
  defp parse_datetime(_), do: {:error, :invalid_datetime}

  defp validate_future(at) do
    if DateTime.compare(at, DateTime.utc_now()) == :gt, do: :ok, else: {:error, :in_past}
  end

  defp title_for(title, space) do
    title = title |> to_string() |> String.trim() |> String.slice(0, 120)
    if title == "", do: String.slice("#{space.name} meeting", 0, 120), else: title
  end

  defp description(nil), do: nil

  defp description(text) do
    text = text |> to_string() |> String.trim() |> String.slice(0, 2000)
    if text == "", do: nil, else: text
  end

  defp truthy?(v), do: v in [true, "true", "1", "on", 1]

  defp setting_integer(value, min, max, default) do
    n =
      case value do
        v when is_integer(v) -> v
        v when is_binary(v) -> case Integer.parse(v) do
          {i, _} -> i
          :error -> default
        end
        _ -> default
      end

    n |> max(min) |> min(max)
  end

  defp stringify(nil), do: %{}

  defp stringify(attrs) when is_map(attrs) do
    Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
  end

  defp stringify(_), do: %{}
end
