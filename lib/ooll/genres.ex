defmodule Ooll.Genres do
  @moduledoc "Genres are inferred from a project's description and the discussion around it."
  import Ecto.Query
  alias Ooll.Repo
  alias Ooll.Genres.{Genre, ProjectGenre, Classifier}
  alias Ooll.Projects.Project

  def list_genres do
    Repo.all(from g in Genre, order_by: [desc: g.projects_count, asc: g.position])
  end

  def top_genres(limit \\ 5) do
    Repo.all(
      from g in Genre,
        where: g.slug != "other" and g.projects_count > 0,
        order_by: [desc: g.projects_count, asc: g.position],
        limit: ^limit
    )
  end

  def get_genre_by_slug(slug), do: Repo.get_by(Genre, slug: slug)
  def get_genre_by_slug!(slug), do: Repo.get_by!(Genre, slug: slug)

  def taxonomy do
    Repo.all(from g in Genre, select: {g.slug, g.keywords}, order_by: g.position)
  end

  @doc "Builds the weighted text document for a project and its discussion."
  def document(%Project{id: id} = p) do
    inputs =
      Repo.all(
        from i in Ooll.Inputs.Input,
          where: i.project_id == ^id and is_nil(i.hidden_at),
          order_by: [desc: i.inserted_at],
          limit: 200,
          select: {i.title, i.body}
      )

    comments =
      Repo.all(
        from c in Ooll.Threads.Comment,
          join: i in assoc(c, :input),
          where: i.project_id == ^id and is_nil(c.hidden_at),
          order_by: [desc: c.inserted_at],
          limit: 300,
          select: c.body
      )

    %{
      sources:
        [{p.title, 3}, {p.pitch, 3}, {p.description, 2}] ++
          Enum.map(inputs, fn {t, b} -> {"#{t} #{b}", 1} end) ++
          Enum.map(comments, &{&1, 0.5})
    }
  end

  @doc "Recompute and store the genres for a project."
  def classify_project(project_id) do
    case Repo.get(Project, project_id) do
      nil ->
        {:error, :not_found}

      project ->
        {:ok, result} = Classifier.classify(document(project), taxonomy())
        store(project, result)
    end
  end

  defp store(project, result) do
    genres = Repo.all(from g in Genre, select: {g.slug, g.id}) |> Map.new()

    rows =
      result
      |> Enum.with_index()
      |> Enum.flat_map(fn {{slug, score}, rank} ->
        case genres[slug] do
          nil -> []
          gid -> [%{project_id: project.id, genre_id: gid, score: score, rank: rank}]
        end
      end)

    Repo.transaction(fn ->
      Repo.delete_all(from pg in ProjectGenre, where: pg.project_id == ^project.id)
      Repo.insert_all(ProjectGenre, rows)

      Repo.update_all(from(p in Project, where: p.id == ^project.id),
        set: [genres_computed_at: DateTime.utc_now(:second)]
      )
    end)

    refresh_counts()
    Phoenix.PubSub.broadcast(Ooll.PubSub, "project:#{project.id}", {:genres_updated, project.id})
    {:ok, result}
  end

  def refresh_counts do
    Repo.query!("""
    UPDATE genres g SET projects_count = coalesce(c.n, 0)
    FROM (SELECT g2.id, count(pg.project_id) AS n FROM genres g2
          LEFT JOIN project_genres pg ON pg.genre_id = g2.id
          LEFT JOIN projects p ON p.id = pg.project_id AND p.hidden_at IS NULL
          GROUP BY g2.id) c
    WHERE c.id = g.id
    """)
  end

  @doc "Debounced re-classification (one job per project per window)."
  def schedule_classification(project_id, delay \\ 60) do
    %{project_id: project_id}
    |> Ooll.Workers.ClassifyProject.new(schedule_in: delay)
    |> Oban.insert()
  end

  @doc "Counts for a genre page rail: projects, open roles, projects with an input this week."
  def stats(genre_id) do
    week = DateTime.add(DateTime.utc_now(), -7, :day)

    pids = from pg in ProjectGenre, where: pg.genre_id == ^genre_id, select: pg.project_id

    %{
      projects:
        Repo.aggregate(
          from(p in Project, where: p.id in subquery(pids) and is_nil(p.hidden_at)),
          :count
        ),
      open_roles:
        Repo.aggregate(
          from(r in Ooll.Projects.ProjectRole, where: r.project_id in subquery(pids) and r.open),
          :count
        ),
      shipping:
        Repo.aggregate(
          from(p in Project,
            where: p.id in subquery(pids) and p.last_input_at > ^week and is_nil(p.hidden_at)
          ),
          :count
        )
    }
  end

  @doc "Genres that most often appear together with this one."
  def related(genre_id, limit \\ 5) do
    pids = from pg in ProjectGenre, where: pg.genre_id == ^genre_id, select: pg.project_id

    Repo.all(
      from pg in ProjectGenre,
        join: g in Genre,
        on: g.id == pg.genre_id,
        where: pg.project_id in subquery(pids) and pg.genre_id != ^genre_id,
        group_by: g.id,
        order_by: [desc: count(pg.project_id)],
        limit: ^limit,
        select: {g, count(pg.project_id)}
    )
  end
end
