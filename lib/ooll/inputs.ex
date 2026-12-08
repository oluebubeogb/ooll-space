defmodule Ooll.Inputs do
  @moduledoc "Inputs: full posts linked to a project, each with its own short link."
  import Ecto.Query
  alias Ooll.{Repo, Feeds, Ranking, ShortId}
  alias Ooll.Accounts.User
  alias Ooll.Inputs.{Input, InputImage, Bookmark}
  alias Ooll.Projects
  alias Ooll.Projects.{Project, ProjectMember}

  def topic(input_id), do: "input:#{input_id}"

  def preloads do
    [:author, :images, project: [genres: from(g in Ooll.Genres.Genre, order_by: g.position)]]
  end

  def get_many([], _), do: []

  def get_many(ids, viewer_id) do
    Repo.all(from i in Input, where: i.id in ^ids, preload: ^preloads())
    |> sort_project_genres()
    |> with_viewer(viewer_id)
  end

  def with_viewer(inputs, viewer_id) do
    inputs = Ooll.Reactions.put_mine(inputs, "input", viewer_id)

    saved =
      if viewer_id do
        ids = Enum.map(inputs, & &1.id)

        Repo.all(
          from b in Bookmark,
            where: b.user_id == ^viewer_id and b.input_id in ^ids,
            select: b.input_id
        )
        |> MapSet.new()
      else
        MapSet.new()
      end

    Enum.map(inputs, &%{&1 | saved: MapSet.member?(saved, &1.id)})
  end

  defp sort_project_genres(inputs) do
    pids = inputs |> Enum.map(& &1.project_id) |> Enum.uniq()

    ranks =
      Repo.all(
        from pg in Ooll.Genres.ProjectGenre,
          where: pg.project_id in ^pids,
          select: {{pg.project_id, pg.genre_id}, pg.rank}
      )
      |> Map.new()

    Enum.map(inputs, fn i ->
      genres = Enum.sort_by(i.project.genres, &Map.get(ranks, {i.project_id, &1.id}, 99))
      %{i | project: %{i.project | genres: genres}}
    end)
  end

  def get_by_short_id(short_id) do
    if ShortId.valid?(short_id) do
      case Repo.one(from i in Input, where: i.short_id == ^short_id, preload: ^preloads()) do
        nil -> nil
        i -> hd(sort_project_genres([i]))
      end
    end
  end

  @short_link ~r"(?:https?://)?(?:www\.)?ooll\.space/([a-z0-9]{8})\b"

  @doc "Finds the first ooll.space/<id> link in a text and returns that input's id."
  def detect_short_link(text) when is_binary(text) do
    case Regex.run(@short_link, text) do
      [_, sid] -> (i = get_by_short_id(sid)) && i.id
      _ -> nil
    end
  end

  def detect_short_link(_), do: nil

  def get_input!(id), do: Repo.get!(Input, id)

  def change_input(input \\ %Input{}, attrs \\ %{}), do: Input.changeset(input, attrs)

  @doc "Role of an author on a project: owner, contributor or community."
  def author_role(%Project{owner_id: uid}, uid), do: "owner"

  def author_role(%Project{} = p, uid) do
    case Projects.member_role(p, uid) do
      nil -> "community"
      "owner" -> "owner"
      _ -> "contributor"
    end
  end

  @doc """
  Creates an input on a project. `images` is a list of
  `%{key: key, width: w, height: h, alt: alt}` already stored by `Ooll.Media`.
  """
  def create_input(%User{} = author, %Project{} = project, attrs, images \\ []) do
    role = author_role(project, author.id)
    now = DateTime.utc_now(:second)

    changeset =
      %Input{
        author_id: author.id,
        project_id: project.id,
        author_role: role,
        hot: Ranking.hot(0, 0, 0, now)
      }
      |> Input.changeset(Map.put(stringify(attrs), "project_id", project.id))

    insert_with_short_id(changeset, images, 5)
    |> case do
      {:ok, input} ->
        after_create(input, project, author)
        {:ok, Repo.preload(input, preloads(), force: true)}

      error ->
        error
    end
  end

  defp stringify(attrs), do: Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

  defp insert_with_short_id(_cs, _images, 0), do: {:error, :short_id_exhausted}

  defp insert_with_short_id(changeset, images, attempts) do
    changeset =
      changeset
      |> Ecto.Changeset.put_change(:short_id, ShortId.generate())
      |> Ecto.Changeset.unique_constraint(:short_id)

    Repo.transaction(fn ->
      case Repo.insert(changeset) do
        {:ok, input} ->
          images
          |> Enum.take(max_images())
          |> Enum.with_index()
          |> Enum.each(fn {img, i} ->
            Repo.insert!(%InputImage{
              input_id: input.id,
              key: img.key,
              width: img[:width],
              height: img[:height],
              alt: img[:alt],
              position: i
            })
          end)

          bump_counters(input, 1)
          input

        {:error, cs} ->
          Repo.rollback(cs)
      end
    end)
    |> case do
      {:error, %Ecto.Changeset{errors: errs} = cs} ->
        if Keyword.has_key?(errs, :short_id),
          do: insert_with_short_id(changeset, images, attempts - 1),
          else: {:error, cs}

      other ->
        other
    end
  end

  def max_images, do: Application.get_env(:ooll, :app)[:max_images_per_input] || 10

  defp bump_counters(input, n) do
    now = DateTime.utc_now(:second)

    {1, [p]} =
      Repo.update_all(
        from(p in Project, where: p.id == ^input.project_id, select: p),
        inc: [inputs_count: n],
        set: [last_input_at: now]
      )

    Repo.update_all(from(p in Project, where: p.id == ^p.id),
      set: [hot: Ranking.hot(p.likes_count, p.dislikes_count, p.inputs_count, p.inserted_at)]
    )

    Repo.update_all(from(u in User, where: u.id == ^input.author_id), inc: [inputs_count: n])

    Repo.update_all(
      from(m in ProjectMember,
        where: m.project_id == ^input.project_id and m.user_id == ^input.author_id
      ),
      inc: [inputs_count: n]
    )
  end

  defp after_create(input, project, author) do
    Feeds.bump_project(author.id, project.id, :input)
    Ooll.Genres.schedule_classification(project.id, 120)

    if project.owner_id != author.id do
      Ooll.Notifications.notify(project.owner_id, "new_input", author, %{
        "project" => project.title,
        "title" => input.title,
        "short_id" => input.short_id
      })
    end

    Phoenix.PubSub.broadcast(Ooll.PubSub, Projects.topic(project.id), {:new_input, input.id})
    Phoenix.PubSub.broadcast(Ooll.PubSub, "feed:new", {:new_input, input.id})
  end

  def update_input(%Input{} = input, attrs) do
    input |> Input.changeset(stringify(attrs)) |> Repo.update()
  end

  def delete_input(%Input{} = input) do
    Repo.transaction(fn ->
      bump_counters(input, -1)
      Repo.delete!(input)
    end)
  end

  def can_edit?(%Input{author_id: uid}, %User{id: uid}), do: true
  def can_edit?(_, %User{is_admin: true}), do: true
  def can_edit?(_, _), do: false

  @doc "Inputs on a project. filter: all | contributors | community. Keyset on (inserted_at, id)."
  def list_project_inputs(project_id, filter, cursor, viewer_id, limit \\ 10) do
    q =
      from i in Input,
        where: i.project_id == ^project_id and is_nil(i.hidden_at),
        order_by: [desc: i.inserted_at, desc: i.id],
        limit: ^(limit + 1),
        select: i.id

    q =
      case filter do
        "contributors" -> where(q, [i], i.author_role in ["owner", "contributor"])
        "community" -> where(q, [i], i.author_role == "community")
        _ -> q
      end

    q =
      case cursor do
        {ts, id} -> where(q, [i], i.inserted_at < ^ts or (i.inserted_at == ^ts and i.id < ^id))
        _ -> q
      end

    ids = Repo.all(q)
    {page, more?} = {Enum.take(ids, limit), length(ids) > limit}
    inputs = get_many(page, viewer_id) |> order_as(page)
    cursor = if more? and inputs != [], do: (l = List.last(inputs)) && {l.inserted_at, l.id}
    {inputs, cursor}
  end

  def filter_counts(project_id) do
    Repo.all(
      from i in Input,
        where: i.project_id == ^project_id and is_nil(i.hidden_at),
        group_by: i.author_role,
        select: {i.author_role, count(i.id)}
    )
    |> Map.new()
    |> then(fn m ->
      c = Map.get(m, "owner", 0) + Map.get(m, "contributor", 0)

      %{
        "all" => c + Map.get(m, "community", 0),
        "contributors" => c,
        "community" => Map.get(m, "community", 0)
      }
    end)
  end

  def order_as(structs, ids) do
    by_id = Map.new(structs, &{&1.id, &1})
    Enum.flat_map(ids, &List.wrap(by_id[&1]))
  end

  def more_from_project(project_id, exclude_id, limit \\ 3) do
    Repo.all(
      from i in Input,
        where: i.project_id == ^project_id and i.id != ^exclude_id and is_nil(i.hidden_at),
        order_by: [desc: i.inserted_at],
        limit: ^limit,
        preload: [:author]
    )
  end

  def latest_by_author(%User{id: uid}, viewer_id) do
    case Repo.one(
           from i in Input,
             where: i.author_id == ^uid and is_nil(i.hidden_at),
             order_by: [desc: i.inserted_at],
             limit: 1,
             select: i.id
         ) do
      nil -> nil
      id -> hd(get_many([id], viewer_id))
    end
  end

  def list_by_author(user_id, offset, viewer_id, limit \\ 10) do
    ids =
      Repo.all(
        from i in Input,
          where: i.author_id == ^user_id and is_nil(i.hidden_at),
          order_by: [desc: i.inserted_at, desc: i.id],
          offset: ^offset,
          limit: ^limit,
          select: i.id
      )

    get_many(ids, viewer_id) |> order_as(ids)
  end

  @doc "Day number of an input in its project's life (Day 1 = project created)."
  def day_number(%Input{inserted_at: at}, %Project{inserted_at: start}) do
    max(Date.diff(DateTime.to_date(at), DateTime.to_date(start)) + 1, 1)
  end

  @doc "Inputs per day for the last `weeks` weeks (heatmap)."
  def heatmap(user_id, weeks \\ 26) do
    since = Date.add(Date.utc_today(), -(weeks * 7 - 1))

    counts =
      Repo.all(
        from i in Input,
          where: i.author_id == ^user_id and fragment("?::date", i.inserted_at) >= ^since,
          group_by: fragment("?::date", i.inserted_at),
          select: {fragment("?::date", i.inserted_at), count(i.id)}
      )
      |> Map.new()

    Date.range(since, Date.utc_today()) |> Enum.map(&{&1, Map.get(counts, &1, 0)})
  end

  ## Bookmarks (Saved) -----------------------------------------------------

  def toggle_bookmark(%User{id: uid}, input_id) do
    case Repo.get_by(Bookmark, user_id: uid, input_id: input_id) do
      nil ->
        Repo.insert(%Bookmark{user_id: uid, input_id: input_id}, on_conflict: :nothing)
        true

      b ->
        Repo.delete(b)
        false
    end
  end

  def list_saved(user_id, offset, limit \\ 10) do
    ids =
      Repo.all(
        from b in Bookmark,
          where: b.user_id == ^user_id,
          order_by: [desc: b.inserted_at],
          offset: ^offset,
          limit: ^limit,
          select: b.input_id
      )

    get_many(ids, user_id) |> order_as(ids)
  end

  def search(term, limit \\ 6) do
    ids =
      Repo.all(
        from i in Input,
          where:
            is_nil(i.hidden_at) and
              (fragment("? @@ websearch_to_tsquery('english', ?)", i.search, ^term) or
                 i.short_id == ^String.downcase(term)),
          order_by: [
            desc: fragment("ts_rank(?, websearch_to_tsquery('english', ?))", i.search, ^term),
            desc: i.hot
          ],
          limit: ^limit,
          select: i.id
      )

    get_many(ids, nil) |> order_as(ids)
  end

  def set_hidden(%Input{} = i, hidden?) do
    i
    |> Ecto.Changeset.change(hidden_at: if(hidden?, do: DateTime.utc_now(:second)))
    |> Repo.update()
  end
end
