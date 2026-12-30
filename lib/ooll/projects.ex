defmodule Ooll.Projects do
  @moduledoc "Projects / ideas, their links, members, roles and join requests."
  import Ecto.Query
  alias Ecto.Multi
  alias Ooll.{Repo, Feeds, Notifications}
  alias Ooll.Accounts.User
  alias Ooll.Projects.{Project, ProjectLink, ProjectMember, ProjectRole, JoinRequest}
  alias Ooll.Inputs.Input

  def topic(project_id), do: "project:#{project_id}"
  def subscribe(project_id), do: Phoenix.PubSub.subscribe(Ooll.PubSub, topic(project_id))

  defp genres_preload,
    do: [genres: from(g in Ooll.Genres.Genre, order_by: [asc: g.position])]

  defp sorted_genres(%Project{} = p) do
    ranks =
      Repo.all(
        from pg in Ooll.Genres.ProjectGenre,
          where: pg.project_id == ^p.id,
          select: {pg.genre_id, pg.rank}
      )
      |> Map.new()

    %{p | genres: Enum.sort_by(p.genres, &Map.get(ranks, &1.id, 99))}
  end

  @doc "Loads projects for cards (owner, genres, roles, latest input), keeps order."
  def get_many([], _viewer_id), do: []

  def get_many(ids, viewer_id) do
    projects =
      Repo.all(
        from p in Project,
          where: p.id in ^ids,
          preload: [:owner, :roles, :project_genres, :genres]
      )

    latest = latest_inputs(ids)

    projects
    |> Enum.map(fn p ->
      ranks = Map.new(p.project_genres, &{&1.genre_id, &1.rank})

      %{
        p
        | genres: Enum.sort_by(p.genres, &Map.get(ranks, &1.id, 99)),
          latest_input: latest[p.id]
      }
    end)
    |> Ooll.Reactions.put_mine("project", viewer_id)
  end

  defp latest_inputs(project_ids) do
    from(i in Input,
      where: i.project_id in ^project_ids and is_nil(i.hidden_at),
      distinct: i.project_id,
      order_by: [asc: i.project_id, desc: i.inserted_at],
      select: %{
        project_id: i.project_id,
        short_id: i.short_id,
        title: i.title,
        inserted_at: i.inserted_at
      }
    )
    |> Repo.all()
    |> Map.new(&{&1.project_id, &1})
  end

  def get_project!(id), do: Repo.get!(Project, id)

  def get_project_by_slug(slug) do
    from(p in Project,
      where: p.slug == ^slug,
      preload: ^([:owner, :links, :organisation, :roles, members: [:user]] ++ genres_preload())
    )
    |> Repo.one()
    |> case do
      nil -> nil
      p -> sorted_genres(p)
    end
  end

  def with_viewer(%Project{} = p, nil), do: %{p | my_reaction: nil, viewer_role: nil}

  def with_viewer(%Project{} = p, %User{id: uid}) do
    [p] = Ooll.Reactions.put_mine([p], "project", uid)
    %{p | viewer_role: member_role(p, uid)}
  end

  def member_role(%Project{owner_id: uid}, uid), do: "owner"

  def member_role(%Project{id: pid}, uid) do
    Repo.one(
      from m in ProjectMember, where: m.project_id == ^pid and m.user_id == ^uid, select: m.role
    )
  end

  def can_edit?(%Project{owner_id: uid}, %User{id: uid}), do: true
  def can_edit?(_project, %User{is_admin: true}), do: true
  def can_edit?(_, _), do: false

  def contributors(%Project{id: id}) do
    Repo.all(
      from m in ProjectMember,
        where: m.project_id == ^id,
        join: u in assoc(m, :user),
        order_by: [desc: m.role == "owner", desc: m.inputs_count, asc: m.inserted_at],
        preload: [user: u]
    )
  end

  def change_project(project \\ %Project{}, attrs \\ %{}), do: Project.changeset(project, attrs)

  @doc """
  Creates a project. `attrs` may include `"links_text"` (one URL per line) and
  `"roles_text"` (one role per line, "Title - detail").
  """
  def create_project(%User{} = owner, attrs) do
    changeset =
      %Project{owner_id: owner.id, avatar_color: User.random_avatar_color()}
      |> Project.changeset(attrs)
      |> put_hot()

    Multi.new()
    |> Multi.insert(:project, changeset)
    |> Multi.insert(:owner, fn %{project: p} ->
      %ProjectMember{project_id: p.id, user_id: owner.id, role: "owner"}
    end)
    |> Multi.run(:links, fn _repo, %{project: p} -> replace_links(p, attrs["links_text"]) end)
    |> Multi.run(:roles, fn _repo, %{project: p} -> replace_roles(p, attrs["roles_text"]) end)
    |> Repo.transaction()
    |> case do
      {:ok, %{project: p}} ->
        Ooll.Genres.schedule_classification(p.id, 0)
        Feeds.bump(owner.id, "project", p.id, :input)
        {:ok, p}

      {:error, :project, cs, _} ->
        {:error, cs}

      {:error, _step, cs, _} ->
        {:error, cs}
    end
  end

  defp put_hot(changeset) do
    Ecto.Changeset.put_change(changeset, :hot, Ooll.Ranking.hot(0, 0, 0, DateTime.utc_now()))
  end

  def update_project(%Project{} = project, attrs) do
    Multi.new()
    |> Multi.update(:project, Project.changeset(project, attrs))
    |> Multi.run(:links, fn _repo, %{project: p} ->
      if Map.has_key?(attrs, "links_text"),
        do: replace_links(p, attrs["links_text"]),
        else: {:ok, []}
    end)
    |> Multi.run(:roles, fn _repo, %{project: p} ->
      if Map.has_key?(attrs, "roles_text"),
        do: replace_roles(p, attrs["roles_text"]),
        else: {:ok, []}
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{project: p}} ->
        Ooll.Genres.schedule_classification(p.id, 5)
        Phoenix.PubSub.broadcast(Ooll.PubSub, topic(p.id), {:project_updated, p.id})
        {:ok, p}

      {:error, _, cs, _} ->
        {:error, cs}
    end
  end

  def set_cover(%Project{} = p, key) do
    p |> Ecto.Changeset.change(cover_key: key) |> Repo.update()
  end

  def links_text(%Project{links: links}) when is_list(links),
    do: Enum.map_join(links, "\n", & &1.url)

  def links_text(_), do: ""

  def roles_text(%Project{roles: roles}) when is_list(roles),
    do:
      Enum.map_join(roles, "\n", fn r ->
        if r.detail in [nil, ""], do: r.title, else: "#{r.title} - #{r.detail}"
      end)

  def roles_text(_), do: ""

  defp replace_links(_p, nil), do: {:ok, []}

  defp replace_links(%Project{id: pid}, text) do
    urls =
      text
      |> String.split(~r/[\s,]+/, trim: true)
      |> Enum.uniq()
      |> Enum.take(8)

    existing =
      Repo.all(from l in ProjectLink, where: l.project_id == ^pid) |> Map.new(&{&1.url, &1})

    Repo.delete_all(from l in ProjectLink, where: l.project_id == ^pid and l.url not in ^urls)

    urls
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {url, i}, {:ok, acc} ->
      link = Map.get(existing, url, %ProjectLink{project_id: pid})

      case link |> ProjectLink.changeset(%{url: url, position: i}) |> Repo.insert_or_update() do
        {:ok, l} ->
          if is_nil(l.fetched_at), do: Ooll.Workers.FetchLink.enqueue(l.id)
          {:cont, {:ok, [l | acc]}}

        {:error, cs} ->
          {:halt, {:error, cs}}
      end
    end)
  end

  defp replace_roles(_p, nil), do: {:ok, []}

  defp replace_roles(%Project{id: pid}, text) do
    lines =
      text
      |> String.split(~r/\R/, trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.take(6)

    existing = Repo.all(from r in ProjectRole, where: r.project_id == ^pid)

    parsed =
      lines
      |> Enum.with_index()
      |> Enum.map(fn {line, i} ->
        case String.split(line, ~r/\s+[-–—|]\s+/, parts: 2) do
          [t, d] -> %{title: String.trim(t), detail: String.trim(d), position: i}
          [t] -> %{title: String.trim(t), detail: nil, position: i}
        end
      end)

    titles = Enum.map(parsed, & &1.title)
    Repo.delete_all(from r in ProjectRole, where: r.project_id == ^pid and r.title not in ^titles)

    roles =
      Enum.map(parsed, fn attrs ->
        role = Enum.find(existing, &(&1.title == attrs.title)) || %ProjectRole{project_id: pid}
        role |> ProjectRole.changeset(attrs) |> Repo.insert_or_update!()
      end)

    {:ok, roles}
  end

  def roles_with_counts(%Project{id: pid}) do
    counts =
      Repo.all(
        from j in JoinRequest,
          where: j.project_id == ^pid and j.status == "pending" and not is_nil(j.project_role_id),
          group_by: j.project_role_id,
          select: {j.project_role_id, count(j.id)}
      )
      |> Map.new()

    Repo.all(from r in ProjectRole, where: r.project_id == ^pid and r.open, order_by: r.position)
    |> Enum.map(&%{&1 | pending_count: Map.get(counts, &1.id, 0)})
  end

  ## Join requests ---------------------------------------------------------

  def pending_request(%Project{id: pid}, %User{id: uid}) do
    Repo.one(
      from j in JoinRequest,
        where: j.project_id == ^pid and j.user_id == ^uid and j.status == "pending"
    )
  end

  def pending_request(_, _), do: nil

  def list_pending_requests(%Project{id: pid}) do
    Repo.all(
      from j in JoinRequest,
        where: j.project_id == ^pid and j.status == "pending",
        order_by: [asc: j.inserted_at],
        preload: [:user, :project_role]
    )
  end

  def request_to_join(%Project{} = project, %User{} = user, attrs \\ %{}) do
    cond do
      member_role(project, user.id) ->
        {:error, :already_member}

      true ->
        %JoinRequest{project_id: project.id, user_id: user.id}
        |> JoinRequest.changeset(attrs)
        |> Repo.insert()
        |> case do
          {:ok, req} ->
            Notifications.notify(project.owner_id, "join_request", user, %{
              "project" => project.title,
              "project_slug" => project.slug,
              "message" => req.message
            })

            {:ok, req}

          other ->
            other
        end
    end
  end

  def decide_request(%User{} = decider, %JoinRequest{} = req, decision)
      when decision in [:accept, :decline] do
    req = Repo.preload(req, [:project, :project_role])

    if can_edit?(req.project, decider) do
      status = if decision == :accept, do: "accepted", else: "declined"

      Multi.new()
      |> Multi.update(
        :req,
        Ecto.Changeset.change(req,
          status: status,
          decided_by_id: decider.id,
          decided_at: DateTime.utc_now(:second)
        )
      )
      |> then(fn m ->
        if decision == :accept, do: accept_steps(m, req), else: m
      end)
      |> Repo.transaction()
      |> case do
        {:ok, %{req: r}} ->
          Notifications.notify(r.user_id, "join_#{status}", decider, %{
            "project" => req.project.title,
            "project_slug" => req.project.slug
          })

          Phoenix.PubSub.broadcast(
            Ooll.PubSub,
            topic(req.project_id),
            {:members_updated, req.project_id}
          )

          {:ok, r}

        {:error, _, cs, _} ->
          {:error, cs}
      end
    else
      {:error, :unauthorized}
    end
  end

  defp accept_steps(multi, req) do
    title = req.project_role && req.project_role.title

    multi
    |> Multi.insert(
      :member,
      %ProjectMember{
        project_id: req.project_id,
        user_id: req.user_id,
        role: "contributor",
        title: title
      },
      on_conflict: :nothing
    )
    |> Multi.update_all(
      :inputs,
      from(i in Input,
        where:
          i.project_id == ^req.project_id and i.author_id == ^req.user_id and
            i.author_role == "community"
      ),
      set: [author_role: "contributor"]
    )
    |> Multi.run(:member_inputs, fn repo, _ ->
      n =
        repo.aggregate(
          from(i in Input, where: i.project_id == ^req.project_id and i.author_id == ^req.user_id),
          :count
        )

      repo.update_all(
        from(m in ProjectMember,
          where: m.project_id == ^req.project_id and m.user_id == ^req.user_id
        ),
        set: [inputs_count: n]
      )

      {:ok, n}
    end)
    |> Multi.run(:count, fn repo, _ ->
      n = repo.aggregate(from(m in ProjectMember, where: m.project_id == ^req.project_id), :count)

      repo.update_all(from(p in Project, where: p.id == ^req.project_id),
        set: [contributors_count: n]
      )

      {:ok, n}
    end)
  end

  def remove_member(%Project{} = p, user_id) do
    Repo.delete_all(
      from m in ProjectMember,
        where: m.project_id == ^p.id and m.user_id == ^user_id and m.role != "owner"
    )

    Repo.update_all(from(i in Input, where: i.project_id == ^p.id and i.author_id == ^user_id),
      set: [author_role: "community"]
    )

    n = Repo.aggregate(from(m in ProjectMember, where: m.project_id == ^p.id), :count)
    Repo.update_all(from(x in Project, where: x.id == ^p.id), set: [contributors_count: n])
    :ok
  end

  ## Listing ---------------------------------------------------------------

  def projects_built_by(%User{id: uid}) do
    Repo.all(
      from p in Project,
        where: p.owner_id == ^uid and is_nil(p.hidden_at),
        order_by: [desc: p.hot],
        preload: ^genres_preload()
    )
  end

  def projects_contributing(%User{id: uid}) do
    Repo.all(
      from p in Project,
        join: m in ProjectMember,
        on: m.project_id == p.id and m.user_id == ^uid and m.role != "owner",
        where: is_nil(p.hidden_at),
        order_by: [desc: p.hot],
        preload: ^genres_preload()
    )
  end

  @doc "Projects the user frequents most ('Because you visit')."
  def frequented(nil, limit), do: trending(limit)

  def frequented(user_id, limit) do
    ids = Feeds.top_affinities(user_id, "project", limit) |> Enum.map(&elem(&1, 0))

    case ids do
      [] ->
        trending(limit)

      ids ->
        ps = Repo.all(from p in Project, where: p.id in ^ids and is_nil(p.hidden_at))
        by_id = Map.new(ps, &{&1.id, &1})
        Enum.flat_map(ids, &List.wrap(by_id[&1]))
    end
  end

  def trending(limit) do
    Repo.all(
      from p in Project, where: is_nil(p.hidden_at), order_by: [desc: p.hot], limit: ^limit
    )
  end

  @doc "Inputs posted in the last 24h per project, for 'Because you visit' (+N today)."
  def inputs_today(project_ids), do: inputs_since(project_ids, 1)

  def inputs_since(project_ids, days) do
    since = DateTime.add(DateTime.utc_now(), -days, :day)

    Repo.all(
      from i in Input,
        where: i.project_id in ^project_ids and i.inserted_at > ^since and is_nil(i.hidden_at),
        group_by: i.project_id,
        select: {i.project_id, count(i.id)}
    )
    |> Map.new()
  end

  @doc "Top projects in a genre, ranked by genre score x hot, keyset by offset."
  def top_in_genre(genre_id, offset \\ 0, limit \\ 12) do
    from(p in Project,
      join: pg in Ooll.Genres.ProjectGenre,
      on: pg.project_id == p.id and pg.genre_id == ^genre_id,
      where: is_nil(p.hidden_at),
      order_by: [desc: fragment("? + ln(1 + ?)", p.hot, pg.score), desc: p.id],
      offset: ^offset,
      limit: ^limit,
      select: p.id
    )
    |> Repo.all()
  end

  ## Discover (investors) --------------------------------------------------

  @doc """
  Filters: "genre" (slug), "stage", "country", "looking" (role keyword),
  "q" (search), "sort" (trending|new|most_inputs).
  """
  def discover(filters, offset \\ 0, limit \\ 12) do
    q = from(p in Project, where: is_nil(p.hidden_at))

    q =
      case filters["genre"] do
        g when g in [nil, ""] ->
          q

        [] ->
          q

        slugs ->
          slugs = List.wrap(slugs)

          where(
            q,
            [p],
            p.id in subquery(
              from pg in Ooll.Genres.ProjectGenre,
                join: g in Ooll.Genres.Genre,
                on: g.id == pg.genre_id,
                where: g.slug in ^slugs,
                select: pg.project_id
            )
          )
      end

    q =
      case filters["stage"] do
        s when s in [nil, "", []] -> q
        s -> where(q, [p], p.stage in ^List.wrap(s))
      end

    q =
      case filters["country"] do
        c when c in [nil, "", []] -> q
        c -> where(q, [p], p.country in ^Enum.map(List.wrap(c), &String.upcase/1))
      end

    q =
      if filters["active"] in [true, "1", "true"],
        do: where(q, [p], p.last_input_at > ^DateTime.add(DateTime.utc_now(), -7, :day)),
        else: q

    q =
      case filters["looking"] do
        l when l in [nil, ""] ->
          q

        l ->
          like = "%#{String.replace(l, ~r/[%_\\]/, "")}%"

          where(
            q,
            [p],
            p.id in subquery(
              from r in ProjectRole, where: r.open and ilike(r.title, ^like), select: r.project_id
            )
          )
      end

    q =
      if filters["open"] in [true, "1", "true"],
        do:
          where(
            q,
            [p],
            p.id in subquery(from r in ProjectRole, where: r.open, select: r.project_id)
          ),
        else: q

    # Smart search: each word matches part of a word (fashi -> fashion) and
    # any word may match. It reads the project, its genre and stage, the owner
    # profile and the project posts (inputs). Items that match more words rank
    # first.
    tokens = search_tokens(filters["q"])

    if tokens == [] do
      q
      |> apply_discover_sort(filters["sort"])
      |> select([p], p.id)
      |> offset(^offset)
      |> limit(^limit)
      |> Repo.all()
    else
      rows =
        Repo.all(
          from p in q,
            join: u in User,
            on: u.id == p.owner_id,
            where:
              fragment(
                "EXISTS (SELECT 1 FROM unnest(?::text[]) AS t WHERE concat_ws(' ', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, array_to_string(?, ' '), array_to_string(?, ' '), " <>
                  "coalesce((SELECT string_agg(g.name || ' ' || g.slug, ' ') FROM project_genres pg JOIN genres g ON g.id = pg.genre_id WHERE pg.project_id = ?), ''), " <>
                  "coalesce((SELECT string_agg(r.title || ' ' || coalesce(r.detail, ''), ' ') FROM project_roles r WHERE r.project_id = ?), ''), " <>
                  "coalesce((SELECT string_agg(i.title || ' ' || coalesce(i.body, ''), ' ') FROM inputs i WHERE i.project_id = ? AND i.hidden_at IS NULL), '')) ILIKE '%' || t || '%')",
                ^tokens,
                p.title,
                p.pitch,
                p.description,
                p.stage,
                p.slug,
                p.location,
                p.country,
                p.version_tag,
                u.name,
                u.username,
                u.headline,
                u.bio,
                u.location,
                u.skills,
                u.roles,
                p.id,
                p.id,
                p.id
              ),
            order_by: [desc: p.hot, desc: p.id],
            limit: 300,
            select:
              {p.id,
               fragment(
                 "concat_ws(' ', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, array_to_string(?, ' '), array_to_string(?, ' '), " <>
                   "coalesce((SELECT string_agg(g.name || ' ' || g.slug, ' ') FROM project_genres pg JOIN genres g ON g.id = pg.genre_id WHERE pg.project_id = ?), ''), " <>
                   "coalesce((SELECT string_agg(r.title || ' ' || coalesce(r.detail, ''), ' ') FROM project_roles r WHERE r.project_id = ?), ''), " <>
                   "coalesce((SELECT string_agg(i.title || ' ' || coalesce(i.body, ''), ' ') FROM inputs i WHERE i.project_id = ? AND i.hidden_at IS NULL), ''))",
                 p.title,
                 p.pitch,
                 p.description,
                 p.stage,
                 p.slug,
                 p.location,
                 p.country,
                 p.version_tag,
                 u.name,
                 u.username,
                 u.headline,
                 u.bio,
                 u.location,
                 u.skills,
                 u.roles,
                 p.id,
                 p.id,
                 p.id
               )}
        )

      rows
      |> Enum.sort_by(fn {_id, text} -> -token_hits(text, tokens) end)
      |> Enum.map(fn {id, _text} -> id end)
      |> Enum.slice(offset, limit)
    end
  end

  defp apply_discover_sort(q, "new"), do: order_by(q, [p], desc: p.inserted_at, desc: p.id)
  defp apply_discover_sort(q, "most_inputs"), do: order_by(q, [p], desc: p.inputs_count, desc: p.id)
  defp apply_discover_sort(q, _), do: order_by(q, [p], desc: p.hot, desc: p.id)

  defp search_tokens(term) when is_binary(term) do
    term
    |> String.downcase()
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
    |> Enum.filter(&(String.length(&1) >= 2))
    |> Enum.map(&String.replace(&1, ~r/[%_\\]/, ""))
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(8)
  end

  defp search_tokens(_), do: []

  defp token_hits(text, tokens) do
    down = String.downcase(text || "")
    Enum.count(tokens, fn token -> String.contains?(down, token) end)
  end

  def countries do
    Repo.all(
      from p in Project,
        where: not is_nil(p.country) and is_nil(p.hidden_at),
        distinct: true,
        select: p.country,
        order_by: p.country
    )
  end

  def search(term, limit \\ 6) do
    Repo.all(
      from p in Project,
        where:
          is_nil(p.hidden_at) and
            (fragment("? @@ websearch_to_tsquery('english', ?)", p.search, ^term) or
               ilike(p.title, ^"%#{String.replace(term, ~r/[%_\\]/, "")}%")),
        order_by: [
          desc: fragment("ts_rank(?, websearch_to_tsquery('english', ?))", p.search, ^term),
          desc: p.hot
        ],
        limit: ^limit
    )
  end

  def set_hidden(%Project{} = p, hidden?) do
    p
    |> Ecto.Changeset.change(hidden_at: if(hidden?, do: DateTime.utc_now(:second)))
    |> Repo.update()
  end

  def set_verified(%Project{} = p, v),
    do: p |> Ecto.Changeset.change(verified: v) |> Repo.update()
end
