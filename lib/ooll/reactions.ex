defmodule Ooll.Reactions do
  @moduledoc """
  Likes (+) and dislikes (-). An account can either like or dislike an item,
  never both: enforced by a unique index on (user_id, subject_type, subject_id).

  `toggle/4` semantics:
    * no reaction yet           -> insert it
    * same value again          -> clear it
    * opposite value            -> switch it
  Counters on the subject are kept in the same transaction.
  """
  import Ecto.Query
  alias Ooll.Repo
  alias Ooll.Reactions.Reaction

  @types %{
    "project" => Ooll.Projects.Project,
    "input" => Ooll.Inputs.Input,
    "comment" => Ooll.Threads.Comment
  }

  def types, do: Map.keys(@types)

  def toggle(user, type, id, value) when is_binary(id),
    do: toggle(user, type, String.to_integer(id), value)

  def toggle(%{id: user_id}, type, id, value)
      when is_map_key(@types, type) and value in [1, -1] do
    schema = Map.fetch!(@types, type)

    result =
      Repo.transaction(fn ->
        # Lock the subject row so concurrent toggles serialise per item.
        subject =
          Repo.one(from s in schema, where: s.id == ^id, lock: "FOR UPDATE") ||
            Repo.rollback(:not_found)

        existing =
          Repo.one(
            from r in Reaction,
              where: r.user_id == ^user_id and r.subject_type == ^type and r.subject_id == ^id
          )

        {state, dl, dd} =
          case existing do
            nil ->
              Repo.insert!(%Reaction{
                user_id: user_id,
                subject_type: type,
                subject_id: id,
                value: value
              })

              {value, if(value == 1, do: 1, else: 0), if(value == -1, do: 1, else: 0)}

            %Reaction{value: ^value} = r ->
              Repo.delete!(r)
              {nil, if(value == 1, do: -1, else: 0), if(value == -1, do: -1, else: 0)}

            %Reaction{} = r ->
              r |> Ecto.Changeset.change(value: value) |> Repo.update!()
              {value, value, -value}
          end

        likes = max(subject.likes_count + dl, 0)
        dislikes = max(subject.dislikes_count + dd, 0)

        changes =
          [likes_count: likes, dislikes_count: dislikes] ++
            hot_changes(type, subject, likes, dislikes)

        Repo.update_all(from(s in schema, where: s.id == ^id), set: changes)
        %{state: state, likes: likes, dislikes: dislikes, subject: subject}
      end)

    case result do
      {:ok, %{subject: subject} = res} ->
        res = Map.delete(res, :subject)
        broadcast_counts(type, id, res)
        if state_changed?(res), do: after_react(user_id, type, subject)
        {:ok, res}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp state_changed?(%{state: s}), do: s != nil

  defp hot_changes("comment", _subject, _l, _d), do: []

  defp hot_changes("input", s, l, d),
    do: [hot: Ooll.Ranking.hot(l, d, s.comments_count, s.inserted_at)]

  defp hot_changes("project", s, l, d),
    do: [hot: Ooll.Ranking.hot(l, d, s.inputs_count, s.inserted_at)]

  defp after_react(user_id, "project", p), do: Ooll.Feeds.bump_project(user_id, p.id, :react)

  defp after_react(user_id, "input", i),
    do: Ooll.Feeds.bump_project(user_id, i.project_id, :react)

  defp after_react(_user_id, _type, _), do: :ok

  @doc "Topic that carries live counter updates for an item."
  def topic(type, id), do: "counts:#{type}:#{id}"

  def subscribe(type, id), do: Phoenix.PubSub.subscribe(Ooll.PubSub, topic(type, id))

  def broadcast_counts(type, id, counts) do
    Phoenix.PubSub.broadcast(
      Ooll.PubSub,
      topic(type, id),
      {:counts, type, id, Map.take(counts, [:likes, :dislikes, :comments])}
    )
  end

  @doc "Returns %{id => value} of the viewer's reactions on the given items."
  def for_viewer(_type, _ids, nil), do: %{}
  def for_viewer(_type, [], _), do: %{}

  def for_viewer(type, ids, viewer_id) do
    from(r in Reaction,
      where: r.user_id == ^viewer_id and r.subject_type == ^type and r.subject_id in ^ids,
      select: {r.subject_id, r.value}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "Puts `my_reaction` on a list of structs."
  def put_mine(structs, type, viewer_id) do
    mine = for_viewer(type, Enum.map(structs, & &1.id), viewer_id)
    Enum.map(structs, &%{&1 | my_reaction: Map.get(mine, &1.id)})
  end
end
