defmodule Ooll.Messages do
  @moduledoc "1:1 direct messages, real-time, with read state."
  import Ecto.Query
  alias Ooll.{Repo, Notifications}
  alias Ooll.Accounts.User
  alias Ooll.Messages.{Conversation, DirectMessage}

  def topic(conversation_id), do: "dm:#{conversation_id}"
  def inbox_topic(user_id), do: "inbox:#{user_id}"

  def get_or_create_conversation(%User{id: a}, %User{id: b}) when a != b do
    {x, y} = if a < b, do: {a, b}, else: {b, a}

    Repo.insert(%Conversation{user_a_id: x, user_b_id: y},
      on_conflict: :nothing,
      conflict_target: [:user_a_id, :user_b_id]
    )

    {:ok, Repo.get_by!(Conversation, user_a_id: x, user_b_id: y)}
  end

  def get_conversation(id, %User{id: uid}) do
    Repo.one(
      from c in Conversation,
        where: c.id == ^id and (c.user_a_id == ^uid or c.user_b_id == ^uid),
        preload: [:user_a, :user_b]
    )
    |> case do
      nil -> nil
      c -> %{c | other: if(c.user_a_id == uid, do: c.user_b, else: c.user_a)}
    end
  end

  def list_conversations(%User{id: uid}) do
    convs =
      Repo.all(
        from c in Conversation,
          where: (c.user_a_id == ^uid or c.user_b_id == ^uid) and not is_nil(c.last_message_at),
          order_by: [desc: c.last_message_at],
          limit: 50,
          preload: [:user_a, :user_b]
      )

    ids = Enum.map(convs, & &1.id)

    unread =
      Repo.all(
        from m in DirectMessage,
          where: m.conversation_id in ^ids and m.sender_id != ^uid and is_nil(m.read_at),
          group_by: m.conversation_id,
          select: {m.conversation_id, count(m.id)}
      )
      |> Map.new()

    Enum.map(convs, fn c ->
      %{
        c
        | other: if(c.user_a_id == uid, do: c.user_b, else: c.user_a),
          unread: Map.get(unread, c.id, 0)
      }
    end)
  end

  def unread_total(nil), do: 0

  def unread_total(uid) do
    Repo.aggregate(
      from(m in DirectMessage,
        join: c in Conversation,
        on: c.id == m.conversation_id,
        where:
          (c.user_a_id == ^uid or c.user_b_id == ^uid) and m.sender_id != ^uid and
            is_nil(m.read_at)
      ),
      :count
    )
  end

  def list_messages(conversation_id, before \\ nil, limit \\ 30) do
    q =
      from m in DirectMessage,
        where: m.conversation_id == ^conversation_id,
        order_by: [desc: m.inserted_at, desc: m.id],
        limit: ^(limit + 1),
        preload: [:sender, shared_input: [:project]]

    q = if before, do: where(q, [m], m.id < ^before), else: q
    rows = Repo.all(q)
    {Enum.take(rows, limit) |> Enum.reverse(), length(rows) > limit}
  end

  def send_message(%Conversation{} = conv, %User{} = sender, body, shared_input_id \\ nil) do
    body = String.trim(body || "")
    shared_input_id = shared_input_id || Ooll.Inputs.detect_short_link(body)

    cond do
      sender.id not in [conv.user_a_id, conv.user_b_id] ->
        {:error, :not_participant}

      body == "" and is_nil(shared_input_id) ->
        {:error, :empty}

      true ->
        {:ok, msg} =
          Repo.insert(%DirectMessage{
            conversation_id: conv.id,
            sender_id: sender.id,
            body: String.slice(body, 0, 4000),
            shared_input_id: shared_input_id
          })

        preview = if body == "", do: "Shared an input", else: String.slice(body, 0, 120)

        Repo.update_all(from(c in Conversation, where: c.id == ^conv.id),
          set: [last_message_at: msg.inserted_at, last_message_preview: preview]
        )

        msg = Repo.preload(msg, [:sender, shared_input: [:project]])
        recipient = if conv.user_a_id == sender.id, do: conv.user_b_id, else: conv.user_a_id
        Phoenix.PubSub.broadcast(Ooll.PubSub, topic(conv.id), {:new_dm, msg})
        Phoenix.PubSub.broadcast(Ooll.PubSub, inbox_topic(recipient), {:inbox, conv.id})
        Phoenix.PubSub.broadcast(Ooll.PubSub, inbox_topic(sender.id), {:inbox, conv.id})

        Notifications.notify(recipient, "dm", sender, %{
          "conversation_id" => conv.id,
          "body" => preview
        })

        {:ok, msg}
    end
  end

  def mark_read(%Conversation{id: cid}, %User{id: uid}) do
    {n, _} =
      Repo.update_all(
        from(m in DirectMessage,
          where: m.conversation_id == ^cid and m.sender_id != ^uid and is_nil(m.read_at)
        ),
        set: [read_at: DateTime.utc_now(:second)]
      )

    if n > 0 do
      Phoenix.PubSub.broadcast(Ooll.PubSub, topic(cid), {:read, uid})
      Phoenix.PubSub.broadcast(Ooll.PubSub, inbox_topic(uid), {:inbox, cid})
    end

    :ok
  end
end
