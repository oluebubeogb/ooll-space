defmodule Ooll.Spaces do
  @moduledoc "Spaces: groups with members, channels and real-time chat."
  import Ecto.Query
  alias Ooll.{Repo, Feeds, Notifications}
  alias Ooll.Accounts.User
  alias Ooll.Spaces.{Space, SpaceMember, Channel, Message}

  def channel_topic(channel_id), do: "channel:#{channel_id}"
  def space_topic(space_id), do: "space:#{space_id}"

  def change_space(space \\ %Space{}, attrs \\ %{}), do: Space.changeset(space, attrs)

  def create_space(%User{} = owner, attrs) do
    Repo.transaction(fn ->
      with {:ok, space} <-
             %Space{
               owner_id: owner.id,
               avatar_color: User.random_avatar_color(),
               members_count: 1
             }
             |> Space.changeset(attrs)
             |> Repo.insert() do
        Repo.insert!(%SpaceMember{space_id: space.id, user_id: owner.id, role: "admin"})

        for {name, i} <- Enum.with_index(~w(general show-your-inputs)) do
          Repo.insert!(%Channel{space_id: space.id, name: name, position: i})
        end

        space
      else
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
  end

  @doc "Space admins update the Space profile: name, description, visibility and kind."
  def update_space(%Space{} = space, %User{} = user, attrs) do
    if admin?(space, user) do
      attrs =
        attrs
        |> stringify()
        |> Map.drop(["slug", "id", "owner_id"])

      case space |> Space.changeset(attrs) |> Repo.update() do
        {:ok, updated} ->
          updated = Repo.preload(updated, :channels)
          Phoenix.PubSub.broadcast(Ooll.PubSub, space_topic(updated.id), {:space_updated, updated})
          {:ok, updated}

        other ->
          other
      end
    else
      {:error, :forbidden}
    end
  end

  defp stringify(nil), do: %{}
  defp stringify(attrs) when is_map(attrs), do: Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
  defp stringify(_), do: %{}

  def get_space_by_slug(slug) do
    Repo.one(
      from s in Space, where: s.slug == ^slug and is_nil(s.hidden_at), preload: [:channels]
    )
  end

  def list_for_user(nil), do: list_public(6)

  def list_for_user(%User{id: uid}) do
    Repo.all(
      from s in Space,
        join: m in SpaceMember,
        on: m.space_id == s.id and m.user_id == ^uid and m.status == "active",
        where: is_nil(s.hidden_at),
        order_by: [desc: s.members_count]
    )
  end

  def list_public(limit \\ 20) do
    Repo.all(
      from s in Space,
        where: s.visibility == "public" and is_nil(s.hidden_at),
        order_by: [desc: s.members_count],
        limit: ^limit
    )
  end

  def membership(%Space{id: sid}, %User{id: uid}),
    do: Repo.get_by(SpaceMember, space_id: sid, user_id: uid)

  def membership(_, _), do: nil

  def member?(space, user), do: match?(%SpaceMember{status: "active"}, membership(space, user))

  def can_read?(%Space{visibility: "public"}, _), do: true
  def can_read?(space, user), do: member?(space, user)

  def admin?(space, user),
    do:
      match?(
        %SpaceMember{status: "active", role: r} when r in ~w(admin moderator),
        membership(space, user)
      )

  @doc "Public Spaces join directly; private Spaces create a pending request."
  def join(%Space{} = space, %User{} = user) do
    status = if space.visibility == "public", do: "active", else: "pending"

    case membership(space, user) do
      %SpaceMember{} = m ->
        {:ok, m}

      nil ->
        {:ok, m} = Repo.insert(%SpaceMember{space_id: space.id, user_id: user.id, status: status})

        if status == "active" do
          recount(space.id)
        else
          admins =
            Repo.all(
              from m in SpaceMember,
                where: m.space_id == ^space.id and m.role == "admin",
                select: m.user_id
            )

          Enum.each(
            admins,
            &Notifications.notify(&1, "space_request", user, %{
              "space" => space.name,
              "space_slug" => space.slug
            })
          )
        end

        {:ok, m}
    end
  end

  def leave(%Space{} = space, %User{id: uid}) do
    Repo.delete_all(
      from m in SpaceMember,
        where: m.space_id == ^space.id and m.user_id == ^uid and m.role != "admin"
    )

    recount(space.id)
  end

  def approve(%Space{} = space, user_id) do
    Repo.update_all(
      from(m in SpaceMember, where: m.space_id == ^space.id and m.user_id == ^user_id),
      set: [status: "active"]
    )

    recount(space.id)
  end

  def pending_members(%Space{id: sid}) do
    Repo.all(
      from m in SpaceMember, where: m.space_id == ^sid and m.status == "pending", preload: [:user]
    )
  end

  defp recount(space_id) do
    n =
      Repo.aggregate(
        from(m in SpaceMember, where: m.space_id == ^space_id and m.status == "active"),
        :count
      )

    Repo.update_all(from(s in Space, where: s.id == ^space_id), set: [members_count: n])
    :ok
  end

  def members(%Space{id: sid}, limit \\ 50) do
    Repo.all(
      from m in SpaceMember,
        where: m.space_id == ^sid and m.status == "active",
        join: u in assoc(m, :user),
        order_by: [
          asc:
            fragment(
              "CASE ? WHEN 'admin' THEN 0 WHEN 'partner' THEN 1 WHEN 'moderator' THEN 2 ELSE 3 END",
              m.role
            ),
          asc: m.inserted_at
        ],
        limit: ^limit,
        preload: [user: u]
    )
  end

  def channels(%Space{id: sid}, user) do
    chans = Repo.all(from c in Channel, where: c.space_id == ^sid, order_by: c.position)

    case membership(%Space{id: sid}, user) do
      %SpaceMember{last_read_at: lr} ->
        Enum.map(chans, fn c ->
          unread =
            case lr[to_string(c.id)] do
              nil ->
                0

              iso ->
                {:ok, seen, _} = DateTime.from_iso8601(iso)

                Repo.aggregate(
                  from(m in Message, where: m.channel_id == ^c.id and m.inserted_at > ^seen),
                  :count
                )
            end

          %{c | unread: min(unread, 99)}
        end)

      _ ->
        chans
    end
  end

  def mark_read(%Space{id: sid}, %User{id: uid}, channel_id) do
    case Repo.get_by(SpaceMember, space_id: sid, user_id: uid) do
      nil ->
        :ok

      m ->
        lr =
          Map.put(
            m.last_read_at || %{},
            to_string(channel_id),
            DateTime.utc_now() |> DateTime.to_iso8601()
          )

        m |> Ecto.Changeset.change(last_read_at: lr) |> Repo.update()
    end
  end

  def create_channel(%Space{} = space, attrs) do
    pos = Repo.aggregate(from(c in Channel, where: c.space_id == ^space.id), :count)
    %Channel{space_id: space.id, position: pos} |> Channel.changeset(attrs) |> Repo.insert()
  end

  def update_channel(%Channel{} = c, attrs), do: c |> Channel.changeset(attrs) |> Repo.update()

  @doc "Messages before a cursor (newest page first, returned oldest->newest)."
  def list_messages(channel_id, before \\ nil, limit \\ 30) do
    q =
      from m in Message,
        where: m.channel_id == ^channel_id and is_nil(m.hidden_at),
        order_by: [desc: m.inserted_at, desc: m.id],
        limit: ^(limit + 1),
        preload: [:author, shared_input: [:project]]

    q = if before, do: where(q, [m], m.id < ^before), else: q
    rows = Repo.all(q)
    {Enum.take(rows, limit) |> Enum.reverse(), length(rows) > limit}
  end

  @short_link ~r"(?:https?://)?(?:www\.)?ooll\.space/([a-z0-9]{8})\b"

  def post_message(
        %Space{} = space,
        %Channel{} = channel,
        %User{} = user,
        body,
        shared_input_id \\ nil
      ) do
    body = String.trim(body || "")

    shared_input_id =
      shared_input_id ||
        case Regex.run(@short_link, body) do
          [_, sid] -> (i = Ooll.Inputs.get_by_short_id(sid)) && i.id
          _ -> nil
        end

    cond do
      not member?(space, user) ->
        {:error, :not_member}

      body == "" and is_nil(shared_input_id) ->
        {:error, :empty}

      true ->
        {:ok, msg} =
          Repo.insert(%Message{
            channel_id: channel.id,
            author_id: user.id,
            body: String.slice(body, 0, 4000),
            shared_input_id: shared_input_id
          })

        now = DateTime.utc_now(:second)

        Repo.update_all(from(c in Channel, where: c.id == ^channel.id),
          set: [last_message_at: now]
        )

        if shared_input_id,
          do:
            Repo.update_all(from(s in Space, where: s.id == ^space.id),
              inc: [inputs_shared_count: 1]
            )

        Feeds.bump(user.id, "space", space.id, :space_message)
        msg = Repo.preload(msg, [:author, shared_input: [:project]])
        Phoenix.PubSub.broadcast(Ooll.PubSub, channel_topic(channel.id), {:new_message, msg})

        Phoenix.PubSub.broadcast(
          Ooll.PubSub,
          space_topic(space.id),
          {:channel_activity, channel.id}
        )

        {:ok, msg}
    end
  end

  def search(term, limit \\ 5) do
    like = "%#{String.replace(term, ~r/[%_\\]/, "")}%"

    Repo.all(
      from s in Space,
        where: is_nil(s.hidden_at) and s.visibility == "public" and ilike(s.name, ^like),
        order_by: [desc: s.members_count],
        limit: ^limit
    )
  end

  def set_verified(%Space{} = s, v), do: s |> Ecto.Changeset.change(verified: v) |> Repo.update()
end
