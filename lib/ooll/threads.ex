defmodule Ooll.Threads do
  @moduledoc """
  Comments as endless threads. Top-level comments page with a keyset cursor;
  replies are nested (parent_id / root_id), preloaded a few per level, with
  "load more replies" and "continue this thread" beyond `max_depth/0`.
  """
  import Ecto.Query
  alias Ooll.{Repo, Feeds, Ranking, Notifications}
  alias Ooll.Accounts.User
  alias Ooll.Threads.Comment
  alias Ooll.Inputs.Input
  alias Ooll.Projects.Project

  @max_depth 4
  @replies_per_level 3

  def max_depth, do: @max_depth
  def topic(input_id), do: "thread:#{input_id}"
  def subscribe(input_id), do: Phoenix.PubSub.subscribe(Ooll.PubSub, topic(input_id))

  def get_comment!(id), do: Repo.get!(Comment, id) |> Repo.preload(:author)

  def create_comment(%User{} = author, %Input{} = input, parent_id, attrs) do
    parent = parent_id && Repo.get(Comment, parent_id)

    if parent && parent.input_id != input.id do
      {:error, :bad_parent}
    else
      cs =
        %Comment{
          input_id: input.id,
          author_id: author.id,
          parent_id: parent && parent.id,
          root_id: parent && (parent.root_id || parent.id),
          depth: if(parent, do: parent.depth + 1, else: 0)
        }
        |> Comment.changeset(attrs)

      Repo.transaction(fn ->
        with {:ok, c} <- Repo.insert(cs) do
          {1, [i]} =
            Repo.update_all(from(i in Input, where: i.id == ^input.id, select: i),
              inc: [comments_count: 1]
            )

          Repo.update_all(from(i in Input, where: i.id == ^input.id),
            set: [
              hot: Ranking.hot(i.likes_count, i.dislikes_count, i.comments_count, i.inserted_at)
            ]
          )

          Repo.update_all(from(p in Project, where: p.id == ^input.project_id),
            inc: [threads_count: 1]
          )

          Repo.update_all(from(u in User, where: u.id == ^author.id), inc: [threads_count: 1])

          if parent,
            do:
              Repo.update_all(from(x in Comment, where: x.id == ^parent.id),
                inc: [replies_count: 1]
              )

          {c, i}
        else
          {:error, cs} -> Repo.rollback(cs)
        end
      end)
      |> case do
        {:ok, {c, i}} ->
          c = %{Repo.preload(c, :author) | my_reaction: nil, replies: []}
          Feeds.bump_project(author.id, input.project_id, :comment)
          Ooll.Genres.schedule_classification(input.project_id, 300)

          Phoenix.PubSub.broadcast(Ooll.PubSub, topic(input.id), {:new_comment, c})

          Ooll.Reactions.broadcast_counts("input", input.id, %{
            likes: i.likes_count,
            dislikes: i.dislikes_count,
            comments: i.comments_count
          })

          notify(author, input, parent, c)
          {:ok, c}

        {:error, e} ->
          {:error, e}
      end
    end
  end

  defp notify(author, input, parent, c) do
    data = %{
      "short_id" => input.short_id,
      "title" => input.title,
      "body" => String.slice(c.body, 0, 140),
      "comment_id" => c.id
    }

    cond do
      parent && parent.author_id != author.id ->
        Notifications.notify(parent.author_id, "reply", author, data)

      is_nil(parent) && input.author_id != author.id ->
        Notifications.notify(input.author_id, "comment", author, data)

      true ->
        :ok
    end
  end

  @doc """
  Top-level comments of an input. `sort`: "top" (net likes), "new", "old"
  or "contributors" (owner + contributors first). Offset paging.
  """
  def list_top_level(input_id, sort, offset, viewer_id, limit \\ 15) do
    q =
      from c in Comment,
        where: c.input_id == ^input_id and is_nil(c.parent_id),
        offset: ^offset,
        limit: ^(limit + 1),
        preload: [:author]

    q =
      case sort do
        "new" ->
          order_by(q, [c], desc: c.inserted_at, desc: c.id)

        "old" ->
          order_by(q, [c], asc: c.inserted_at, asc: c.id)

        "contributors" ->
          from c in q,
            join: i in Input,
            on: i.id == c.input_id,
            left_join: m in Ooll.Projects.ProjectMember,
            on: m.project_id == i.project_id and m.user_id == c.author_id,
            order_by: [desc: not is_nil(m.id), desc: c.likes_count - c.dislikes_count, asc: c.id]

        _ ->
          order_by(q, [c],
            desc: c.likes_count - c.dislikes_count + c.replies_count,
            asc: c.inserted_at,
            asc: c.id
          )
      end

    rows = Repo.all(q)
    page = rows |> Enum.take(limit) |> attach_replies(viewer_id, @max_depth)
    {page, length(rows) > limit}
  end

  @doc "Ids of authors who are owner/contributors of the input's project."
  def member_ids(%Input{project_id: pid}) do
    Repo.all(
      from m in Ooll.Projects.ProjectMember,
        where: m.project_id == ^pid,
        select: {m.user_id, m.role}
    )
    |> Map.new()
  end

  @doc "Loads a single comment as the root of a sub-thread ('continue this thread')."
  def subtree(comment_id, viewer_id) do
    case Repo.get(Comment, comment_id) |> Repo.preload(:author) do
      nil -> nil
      c -> hd(attach_replies([c], viewer_id, c.depth + @max_depth))
    end
  end

  @doc "More direct replies of `parent_id` after the ones already shown."
  def more_replies(parent_id, shown, viewer_id, limit \\ 10) do
    Repo.all(
      from c in Comment,
        where: c.parent_id == ^parent_id,
        order_by: [asc: c.inserted_at, asc: c.id],
        offset: ^shown,
        limit: ^limit,
        preload: [:author]
    )
    |> then(&attach_replies(&1, viewer_id, (List.first(&1) || %{depth: 0}).depth + 2))
  end

  # Loads up to @replies_per_level replies for each comment, level by level,
  # down to absolute depth `max_depth`.
  defp attach_replies(comments, viewer_id, max_depth) do
    comments = Ooll.Reactions.put_mine(comments, "comment", viewer_id)
    do_attach(comments, viewer_id, max_depth)
  end

  defp do_attach([], _viewer, _max), do: []

  defp do_attach(comments, viewer_id, max_depth) do
    parent_ids = for c <- comments, c.replies_count > 0, c.depth < max_depth, do: c.id

    children =
      if parent_ids == [] do
        []
      else
        ranked =
          from c in Comment,
            where: c.parent_id in ^parent_ids,
            select: %{
              id: c.id,
              rn:
                over(row_number(),
                  partition_by: c.parent_id,
                  order_by: [asc: c.inserted_at, asc: c.id]
                )
            }

        Repo.all(
          from c in Comment,
            join: r in subquery(ranked),
            on: r.id == c.id,
            where: r.rn <= ^@replies_per_level,
            order_by: [asc: c.inserted_at, asc: c.id],
            preload: [:author]
        )
        |> Ooll.Reactions.put_mine("comment", viewer_id)
      end

    children = do_attach(children, viewer_id, max_depth)
    by_parent = Enum.group_by(children, & &1.parent_id)
    Enum.map(comments, &%{&1 | replies: Map.get(by_parent, &1.id, [])})
  end

  def can_edit?(%Comment{author_id: uid}, %User{id: uid}), do: true
  def can_edit?(_, %User{is_admin: true}), do: true
  def can_edit?(_, _), do: false

  def set_hidden(%Comment{} = c, hidden?) do
    c
    |> Ecto.Changeset.change(hidden_at: if(hidden?, do: DateTime.utc_now(:second)))
    |> Repo.update()
  end
end
