defmodule Ooll.Notifications do
  @moduledoc """
  In-app notifications (live) plus email for important kinds (DMs, join
  requests), rate-limited per user and kind via unique Oban jobs.
  """
  import Ecto.Query
  alias Ooll.Repo
  alias Ooll.Notifications.Notification

  @email_kinds ~w(dm join_request join_accepted meeting_started meeting_waiting meeting_reminder meeting_input_shared)
  # at most one email per user per kind in this window
  @email_window 15 * 60

  def topic(user_id), do: "user:#{user_id}"
  def subscribe(user_id), do: Phoenix.PubSub.subscribe(Ooll.PubSub, topic(user_id))

  def notify(user_id, kind, actor, data \\ %{})
  def notify(nil, _kind, _actor, _data), do: :ok
  def notify(user_id, _kind, %{id: user_id}, _data), do: :ok

  def notify(user_id, kind, actor, data) do
    {:ok, n} =
      Repo.insert(%Notification{
        user_id: user_id,
        actor_id: actor && actor.id,
        kind: kind,
        data: data,
        url: url_for(kind, data)
      })

    Phoenix.PubSub.broadcast(Ooll.PubSub, topic(user_id), {:notification, n.id})

    if kind in @email_kinds do
      %{user_id: user_id, kind: kind}
      |> Ooll.Workers.NotificationEmail.new(
        schedule_in: 30,
        unique: [period: @email_window, fields: [:args, :worker], keys: [:user_id, :kind]]
      )
      |> Oban.insert()
    end

    {:ok, n}
  end

  @doc "Notifies every admin once per profile for admin-only GitHub discovery events."
  def notify_admins_once(kind, data) when is_map(data) do
    admins =
      Repo.all(
        from u in Ooll.Accounts.User,
          where: u.is_admin == true and is_nil(u.banned_at),
          select: u.id
      )

    profile_id = to_string(data["profile_id"] || "")

    Enum.each(admins, fn admin_id ->
      exists =
        profile_id != "" and
          Repo.exists?(
            from n in Notification,
              where:
                n.user_id == ^admin_id and n.kind == ^kind and
                  fragment("?->>'profile_id' = ?", n.data, ^profile_id)
          )

      if not exists do
        notify(admin_id, kind, nil, data)
      end
    end)

    :ok
  end

  def url_for("dm", %{"conversation_id" => id}), do: "/messages/#{id}"
  def url_for(_k, %{"meeting_code" => code}), do: "/m/#{code}"
  def url_for(_k, %{"meeting_id" => id}), do: "/m/#{id}"

  def url_for(k, %{"profile_id" => id})
      when k in ~w(github_profile_linked github_profile_conflict),
      do: "/admin/developer-discovery?section=profile&id=#{id}"

  def url_for(k, %{"project_slug" => s}) when k in ~w(join_request join_accepted join_declined),
    do: "/p/#{s}"

  def url_for(_k, %{"short_id" => sid, "comment_id" => cid}), do: "/#{sid}#c-#{cid}"
  def url_for(_k, %{"short_id" => sid}), do: "/#{sid}"
  def url_for(_, %{"space_slug" => s}), do: "/s/#{s}"
  def url_for(_, _), do: "/notifications"

  def list(user_id, offset \\ 0, limit \\ 20) do
    Repo.all(
      from n in Notification,
        where: n.user_id == ^user_id,
        order_by: [desc: n.inserted_at, desc: n.id],
        offset: ^offset,
        limit: ^limit,
        preload: [:actor]
    )
  end

  def unread_count(nil), do: 0

  def unread_count(user_id) do
    Repo.aggregate(
      from(n in Notification, where: n.user_id == ^user_id and is_nil(n.read_at)),
      :count
    )
  end

  def mark_all_read(user_id) do
    Repo.update_all(from(n in Notification, where: n.user_id == ^user_id and is_nil(n.read_at)),
      set: [read_at: DateTime.utc_now(:second)]
    )

    Phoenix.PubSub.broadcast(Ooll.PubSub, topic(user_id), {:notification, nil})
  end

  def unemailed_since(user_id, kind) do
    Repo.all(
      from n in Notification,
        where:
          n.user_id == ^user_id and n.kind == ^kind and is_nil(n.read_at) and is_nil(n.emailed_at),
        order_by: [desc: n.inserted_at],
        limit: 10,
        preload: [:actor]
    )
  end

  def mark_emailed(ids) do
    Repo.update_all(from(n in Notification, where: n.id in ^ids),
      set: [emailed_at: DateTime.utc_now(:second)]
    )
  end

  def text(%Notification{kind: kind, data: d} = n) do
    who = (n.actor && (n.actor.name || n.actor.username)) || "Someone"

    case kind do
      "dm" -> "#{who} sent you a message"
      "join_request" -> "#{who} asked to join #{d["project"]}"
      "join_accepted" -> "#{who} accepted you on #{d["project"]}"
      "join_declined" -> "#{who} declined your request on #{d["project"]}"
      "comment" -> "#{who} commented on \"#{d["title"]}\""
      "reply" -> "#{who} replied in \"#{d["title"]}\""
      "new_input" -> "#{who} posted an input to #{d["project"]}: #{d["title"]}"
      "space_request" -> "#{who} asked to join #{d["space"]}"
      "meeting_started" -> "#{who} started \"#{d["title"]}\" in #{d["space"]}"
      "meeting_waiting" -> "\"#{d["title"]}\" in #{d["space"]} is waiting for a host"
      "meeting_reminder" -> "\"#{d["title"]}\" in #{d["space"]} starts soon"
      "meeting_cancelled" -> "#{who} cancelled \"#{d["title"]}\" in #{d["space"]}"
      "meeting_input_shared" -> "#{who} pinned \"#{d["input_title"]}\" in \"#{d["title"]}\""
      "verified" -> "You've been verified"
      "github_profile_linked" -> d["message"] || "A GitHub profile was auto-linked to an account"
      "github_profile_conflict" -> d["message"] || "A GitHub profile conflicts with an account"
      _ -> "#{who} did something"
    end
  end
end
