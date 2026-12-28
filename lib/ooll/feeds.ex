defmodule Ooll.Feeds do
  @moduledoc """
  Feeds: For you (personalised by affinity), Trending (hot score), New,
  per-genre, per-team. There is no follower system: what you frequent
  (views, reactions, inputs, comments) comes to you more.

  Feed items are a UNION of inputs and projects (a new project shows up as a
  project card). Chronological and trending feeds use keyset cursors;
  the personalised feed uses an offset cursor because its rank is per-viewer.
  """
  import Ecto.Query
  alias Ooll.{Repo, Ranking}
  alias Ooll.Feeds.Affinity
  alias Ooll.Inputs.Input
  alias Ooll.Projects.Project
  alias Ooll.GitHub.Activity
  alias Ooll.GitHub.Profile

  @page 12

  ## Affinity -------------------------------------------------------------

  @doc "Record that `user_id` engaged with a subject (project/genre/space/user)."
  def bump(nil, _type, _id, _signal), do: :ok

  def bump(user_id, type, id, signal) when type in ["project", "genre", "space", "user"] do
    weight = if is_number(signal), do: signal * 1.0, else: Ranking.weight(signal)
    now = DateTime.utc_now(:second)
    half = Ranking.half_life()

    Repo.insert_all(
      Affinity,
      [%{user_id: user_id, subject_type: type, subject_id: id, score: weight, updated_at: now}],
      on_conflict:
        from(a in Affinity,
          update: [
            set: [
              score:
                fragment(
                  "? * exp(-ln(2) * extract(epoch from (? - ?)) / ?) + EXCLUDED.score",
                  a.score,
                  ^now,
                  a.updated_at,
                  ^half
                ),
              updated_at: ^now
            ]
          ]
        ),
      conflict_target: [:user_id, :subject_type, :subject_id]
    )

    :ok
  end

  @doc "Bump a project and (at half weight) its genres."
  def bump_project(nil, _project_id, _signal), do: :ok

  def bump_project(user_id, project_id, signal) do
    bump(user_id, "project", project_id, signal)
    w = Ranking.weight(signal) * 0.5

    genre_ids =
      Repo.all(
        from pg in Ooll.Genres.ProjectGenre,
          where: pg.project_id == ^project_id,
          select: pg.genre_id
      )

    Enum.each(genre_ids, &bump(user_id, "genre", &1, w))
  end

  @doc "Effective (decayed) affinity for a user, highest first."
  def top_affinities(user_id, type, limit \\ 5) do
    half = Ranking.half_life()

    from(a in Affinity,
      where: a.user_id == ^user_id and a.subject_type == ^type,
      select:
        {a.subject_id,
         fragment(
           "? * exp(-ln(2) * extract(epoch from (now() - ?)) / ?)",
           a.score,
           a.updated_at,
           ^half
         )},
      order_by: [desc: a.score],
      limit: ^limit
    )
    |> Repo.all()
    |> Enum.sort_by(&elem(&1, 1), :desc)
  end

  @doc "Remove affinities that have decayed to nothing."
  def prune_affinities do
    cutoff = DateTime.add(DateTime.utc_now(), -120, :day)
    Repo.delete_all(from a in Affinity, where: a.updated_at < ^cutoff)
  end

  ## Feed ------------------------------------------------------------------

  @project_card_penalty 1.0

  defp items_query do
    inputs =
      from i in Input,
        join: p in Project,
        on: p.id == i.project_id,
        where: is_nil(i.hidden_at) and is_nil(p.hidden_at),
        select: %{
          type: "input",
          id: i.id,
          project_id: i.project_id,
          author_id: i.author_id,
          hot: i.hot,
          inserted_at: i.inserted_at
        }

    projects =
      from p in Project,
        where: is_nil(p.hidden_at),
        select: %{
          type: "project",
          id: p.id,
          project_id: p.id,
          author_id: p.owner_id,
          # Project cards rank one order of magnitude below inputs so the feed
          # leads with fresh work; projects still surface for discovery.
          hot: p.hot - @project_card_penalty,
          inserted_at: p.inserted_at
        }

    activities =
      from a in Activity,
        join: gp in Profile,
        on: gp.id == a.github_profile_id,
        where: a.publish_status == "published" and is_nil(gp.suppressed_at),
        select: %{
          type: "activity",
          id: a.id,
          # Activities are not tied to an Ooll project.
          project_id: type(fragment("CAST(NULL AS bigint)"), :id),
          author_id: gp.claimed_by_user_id,
          hot: a.hot,
          inserted_at: a.inserted_at
        }

    inputs |> union_all(^projects) |> union_all(^activities)
  end

  @doc """
  Returns `{items, next_cursor}`; items are `%{type, id}` maps to hydrate with
  `hydrate/2`. `opts`: `:cursor`, `:viewer_id`, `:genre_id`, `:author_ids`, `:limit`.
  """
  def page(kind, opts \\ [])

  def page(:new, opts) do
    limit = Keyword.get(opts, :limit, @page)

    q =
      from(f in subquery(items_query()),
        order_by: [desc: f.inserted_at, desc: f.type, desc: f.id],
        limit: ^(limit + 1)
      )
      |> scope(opts)

    q =
      case opts[:cursor] do
        %{"t" => t, "k" => k, "id" => id} ->
          {:ok, ts, _} = DateTime.from_iso8601(t)

          where(
            q,
            [f],
            f.inserted_at < ^ts or
              (f.inserted_at == ^ts and (f.type < ^k or (f.type == ^k and f.id < ^id)))
          )

        _ ->
          q
      end

    finish(Repo.all(q), limit, fn last ->
      %{"t" => DateTime.to_iso8601(last.inserted_at), "k" => last.type, "id" => last.id}
    end)
  end

  def page(:trending, opts) do
    limit = Keyword.get(opts, :limit, @page)

    q =
      from(f in subquery(items_query()),
        order_by: [desc: f.hot, desc: f.type, desc: f.id],
        limit: ^(limit + 1)
      )
      |> scope(opts)

    q =
      case opts[:cursor] do
        %{"h" => h, "k" => k, "id" => id} ->
          where(
            q,
            [f],
            f.hot < ^h or (f.hot == ^h and (f.type < ^k or (f.type == ^k and f.id < ^id)))
          )

        _ ->
          q
      end

    finish(Repo.all(q), limit, fn last ->
      %{"h" => last.hot, "k" => last.type, "id" => last.id}
    end)
  end

  def page(:for_you, opts) do
    case opts[:viewer_id] do
      nil ->
        page(:trending, opts)

      viewer_id ->
        limit = Keyword.get(opts, :limit, @page)
        offset = (opts[:cursor] || %{}) |> Map.get("o", 0)
        half = Ranking.half_life()

        project_aff =
          from a in Affinity,
            where: a.user_id == ^viewer_id and a.subject_type == "project",
            select: %{
              project_id: a.subject_id,
              eff:
                fragment(
                  "? * exp(-ln(2) * extract(epoch from (now() - ?)) / ?)",
                  a.score,
                  a.updated_at,
                  ^half
                )
            }

        genre_aff =
          from a in Affinity,
            join: pg in Ooll.Genres.ProjectGenre,
            on: pg.genre_id == a.subject_id,
            where: a.user_id == ^viewer_id and a.subject_type == "genre",
            group_by: pg.project_id,
            select: %{
              project_id: pg.project_id,
              eff:
                fragment(
                  "max(? * ? * exp(-ln(2) * extract(epoch from (now() - ?)) / ?))",
                  a.score,
                  pg.score,
                  a.updated_at,
                  ^half
                )
            }

        q =
          from(f in subquery(items_query()),
            left_join: pa in subquery(project_aff),
            on: pa.project_id == f.project_id,
            left_join: ga in subquery(genre_aff),
            on: ga.project_id == f.project_id,
            order_by: [
              desc:
                fragment(
                  "? + 1.6 * ln(1 + coalesce(?, 0)) + 1.0 * ln(1 + coalesce(?, 0))",
                  f.hot,
                  pa.eff,
                  ga.eff
                ),
              desc: f.id
            ],
            offset: ^offset,
            limit: ^(limit + 1)
          )
          |> scope(opts)

        rows = Repo.all(q)
        {items, more?} = split(rows, limit)
        {items, if(more?, do: %{"o" => offset + limit})}
    end
  end

  defp scope(q, opts) do
    q
    |> then(fn q ->
      case opts[:genre_id] do
        nil ->
          q

        gid ->
          where(
            q,
            [f],
            f.project_id in subquery(
              from pg in Ooll.Genres.ProjectGenre,
                where: pg.genre_id == ^gid,
                select: pg.project_id
            )
          )
      end
    end)
    |> then(fn q ->
      case opts[:author_ids] do
        nil -> q
        ids -> where(q, [f], f.author_id in ^ids and f.type == "input")
      end
    end)
    |> then(fn q ->
      case opts[:only] do
        nil -> q
        type -> where(q, [f], f.type == ^type)
      end
    end)
  end

  defp split(rows, limit), do: {Enum.take(rows, limit), length(rows) > limit}

  defp finish(rows, limit, cursor_fun) do
    {items, more?} = split(rows, limit)
    {items, if(more? and items != [], do: cursor_fun.(List.last(items)))}
  end

  @doc "Loads full structs for feed items, preserving order."
  def hydrate(items, viewer_id \\ nil) do
    input_ids = for %{type: "input", id: id} <- items, do: id
    project_ids = for %{type: "project", id: id} <- items, do: id
    activity_ids = for %{type: "activity", id: id} <- items, do: id

    inputs =
      Ooll.Inputs.get_many(input_ids, viewer_id) |> Map.new(&{&1.id, &1})

    projects =
      Ooll.Projects.get_many(project_ids, viewer_id) |> Map.new(&{&1.id, &1})

    activities =
      Ooll.GitHub.Activity.get_many(activity_ids) |> Map.new(&{&1.id, &1})

    Enum.flat_map(items, fn
      %{type: "input", id: id} -> List.wrap(inputs[id] && {:input, inputs[id]})
      %{type: "project", id: id} -> List.wrap(projects[id] && {:project, projects[id]})
      %{type: "activity", id: id} -> List.wrap(activities[id] && {:activity, activities[id]})
    end)
  end
end
