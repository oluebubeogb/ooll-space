defmodule Ooll.GitHub.Discovery do
  @moduledoc """
  Imports, searches, syncs, lists and suppresses GitHub-discovered developer
  profiles. Uses public GitHub API data only. Never creates or edits Ooll
  user accounts.
  """
  import Ecto.Query
  alias Ooll.Repo

  alias Ooll.GitHub.{
    Activity,
    Client,
    ImportRun,
    Policy,
    Profile,
    ProfileRepository,
    Repository,
    Settings,
    Suppression,
    URL
  }

  def enabled?, do: Policy.discovery_enabled?()

  defp client, do: Application.get_env(:ooll, :github_client, Client)

  # ---------------------------------------------------------------- preview / import

  @doc "Fetches public data for an input and returns a preview without saving it."
  def preview(input) do
    if not enabled?() do
      {:error, :disabled}
    else
      with {:ok, parsed} <- URL.parse(input),
           {:ok, resolved} <- resolve(parsed) do
        case resolved do
          %{kind: :organization, user: org, members: members} ->
            {:ok,
             %{
               input: parsed,
               user: normalize_profile(org),
               repos: [],
               organization?: true,
               members: members
             }}

          %{kind: :profile, user: user, repos: repos} ->
            {:ok,
             %{
               input: parsed,
               user: normalize_profile(user),
               repos: repos,
               organization?: false,
               members: []
             }}
        end
      end
    end
  end

  @doc """
  Imports (or re-syncs) one profile by URL or username. Idempotent by GitHub
  user ID. An organisation URL imports its public members, capped by the
  per-run limit.
  """
  def import_url(input, opts \\ []) do
    if not enabled?() do
      {:error, :disabled}
    else
      with {:ok, parsed} <- URL.parse(input),
           {:ok, resolved} <- resolve(parsed) do
        case resolved do
          %{kind: :organization, user: org} ->
            import_org(org, opts)

          %{kind: :profile, user: user, repos: repos} ->
            upsert_profile(user, repos, Keyword.get(opts, :via, "manual"))
        end
      end
    end
  end

  @doc "Re-syncs an imported profile by its local ID."
  def sync_profile(id) do
    case Repo.get(Profile, id) do
      nil ->
        {:error, :not_found}

      profile ->
        if not enabled?() do
          {:error, :disabled}
        else
          case fetch(%{type: :profile, login: profile.login}) do
            {:ok, %{kind: :profile, user: user, repos: repos}} ->
              upsert_profile(user, repos, profile.discovered_via || "manual")

            {:ok, _} ->
              {:error, :organization}

            {:error, reason} ->
              profile
              |> Ecto.Changeset.change(sync_status: "error")
              |> Repo.update()

              {:error, reason}
          end
        end
    end
  end

  @doc "Refresh one stored repository's public metadata from GitHub."
  def sync_repository(repo_id) do
    case Repo.get(Repository, repo_id) do
      nil ->
        {:error, :not_found}

      repo ->
        case String.split(repo.full_name, "/", parts: 2) do
          [owner, name] ->
            with {:ok, data} <- client().get_repo(owner, name) do
              now = DateTime.utc_now(:second)
              attrs = repository_attrs(data, repo.owner_github_user_id, now)
              repo |> Repository.changeset(attrs) |> Repo.update()
            end

          _ ->
            {:error, :invalid_repo}
        end
    end
  end

  # ---------------------------------------------------------------- search discovery

  @doc """
  Searches GitHub repositories by language, topic, keywords, stars and pushed
  date, then resolves owners and public contributors into de-duplicated
  candidate developers keyed by GitHub numeric ID.
  """
  def search_candidates(filters, opts \\ []) when is_map(filters) do
    if not enabled?() do
      {:error, :disabled}
    else
      page = max(int(filters["page"], 1), 1)
      per_page = min(max(int(Keyword.get(opts, :per_page, 20), 20), 1), 50)
      hint = query_hint(filters)
      query_filters = if hint && url_like?(filters["q"]), do: Map.put(filters, "q", hint), else: filters
      query = search_query(query_filters)

      case client().search_repos(query, page: page, per_page: per_page) do
        {:ok, %{"items" => items} = body} when is_list(items) ->
          {:ok,
           build_candidates(items, body, query, page, per_page, Keyword.put(opts, :profile_hint, hint))}

        {:ok, _} ->
          {:error, :bad_response}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  # A username, @username, profile URL or repository URL in the keywords box
  # resolves to one GitHub login so that account is always a candidate.
  defp query_hint(filters) do
    q = filters["q"] |> to_string() |> String.trim()

    cond do
      q == "" ->
        nil

      url_like?(q) ->
        case URL.parse(q) do
          {:ok, %{type: :profile, login: login}} -> login
          {:ok, %{type: :repository, owner: owner}} -> owner
          _ -> nil
        end

      String.contains?(q, [" ", ",", "|"]) ->
        nil

      true ->
        login = String.trim_leading(q, "@")

        case URL.parse(login) do
          {:ok, %{type: :profile, login: l}} -> l
          _ -> nil
        end
    end
  end

  defp url_like?(q) when is_binary(q), do: Regex.match?(~r/^https?:\/\//i, String.trim(q))
  defp url_like?(_), do: false

  @doc "Builds a GitHub repository search query from admin filters."
  def search_query(filters) do
    [
      clean_query(filters["q"]),
      qualifier("language", clean_qualifier(filters["language"])),
      qualifier("topic", clean_qualifier(filters["topic"])),
      stars_filter(filters["min_stars"]),
      pushed_filter(filters["pushed_after"]),
      "fork:false"
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" ")
  end

  defp clean_query(nil), do: nil

  defp clean_query(q) do
    q |> to_string() |> Policy.sanitize(120) |> then(&if(&1 == "", do: nil, else: &1))
  end

  defp clean_qualifier(nil), do: nil

  defp clean_qualifier(v) do
    v = to_string(v) |> String.trim() |> String.replace(~r/[^A-Za-z0-9._#+-]/u, "")
    if v == "", do: nil, else: v
  end

  defp qualifier(_name, nil), do: nil
  defp qualifier(name, value), do: "#{name}:#{value}"

  defp stars_filter(v) do
    case int(v, 0) do
      n when n > 0 -> "stars:>=#{n}"
      _ -> nil
    end
  end

  defp pushed_filter(nil), do: nil

  defp pushed_filter(v) do
    v = to_string(v)

    if Regex.match?(~r/^\d{4}-\d{2}-\d{2}$/, v), do: "pushed:>#{v}", else: nil
  end

  defp build_candidates(items, body, query, page, per_page, opts) do
    contributor_repos = Keyword.get(opts, :contributor_repos, 5)
    suppressed_users = suppressed_ids()
    suppressed_repos = suppressed_repo_names()

    items = Enum.reject(items, &(&1["full_name"] in suppressed_repos))
    hint = Keyword.get(opts, :profile_hint)

    acc =
      items
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn {repo, idx}, acc ->
        owner = repo["owner"] || %{}
        acc = add_candidate(acc, owner, repo, "owner", suppressed_users)

        if idx < contributor_repos do
          case client().list_contributors(owner["login"] || "", repo["name"] || "", per_page: 5) do
            {:ok, list} when is_list(list) ->
              Enum.reduce(list, acc, fn person, a ->
                add_candidate(a, person, repo, "contributor", suppressed_users)
              end)

            _ ->
              acc
          end
        else
          acc
        end
      end)
      |> add_profile_candidate(hint, suppressed_users)

    ids = Map.keys(acc)
    profiles = existing_profiles(ids)
    ooll_users = existing_ooll_users(ids)

    candidates =
      acc
      |> Map.values()
      |> Enum.map(fn c ->
        Map.merge(c, %{
          languages: c.languages |> MapSet.to_list() |> Enum.sort(),
          topics: c.topics |> MapSet.to_list() |> Enum.sort(),
          repos: c.repos |> MapSet.to_list() |> Enum.sort(),
          existing_profile_id: Map.get(profiles, c.github_user_id),
          existing_ooll_user: Map.get(ooll_users, c.github_user_id)
        })
      end)
      |> Enum.sort_by(fn c -> {c.suppressed?, c.existing_profile_id != nil, -c.stars_count, c.login} end)

    %{
      candidates: candidates,
      total_count: int(body["total_count"], length(items)),
      page: page,
      per_page: per_page,
      has_more: length(items) == per_page,
      query: query,
      explanation:
        "Results come from public repository metadata (owners and contributors of matched repositories). They are repository-derived candidates, not a complete list of developers."
    }
  end

  defp add_profile_candidate(acc, nil, _suppressed_users), do: acc

  defp add_profile_candidate(acc, login, suppressed_users) when is_binary(login) do
    case client().get_user(login) do
      {:ok, %{"id" => id, "login" => login} = user}
      when is_integer(id) and is_binary(login) ->
        if Map.has_key?(acc, id) or not eligible_person?(login, user["type"] || "User") do
          acc
        else
          repos =
            case client().list_user_repos(login) do
              {:ok, list} when is_list(list) -> Enum.reject(list, &(&1["fork"] == true))
              _ -> []
            end

          top =
            repos
            |> Enum.sort_by(&(-int(&1["stargazers_count"], 0)))
            |> List.first()

          entry = %{
            github_user_id: id,
            login: login,
            avatar_url: user["avatar_url"],
            html_url: user["html_url"] || "https://github.com/#{login}",
            role: "profile",
            contributions: 0,
            stars_count: int((top || %{})["stargazers_count"], 0),
            primary_language: top && top["language"],
            languages: MapSet.new(),
            topics: MapSet.new(),
            repos: MapSet.new(),
            source_repo: (top && top["full_name"]) || login,
            source_url:
              (top && top["html_url"]) || user["html_url"] ||
                "https://github.com/#{login}",
            suppressed?: MapSet.member?(suppressed_users, id)
          }

          entry =
            Enum.reduce(repos, entry, fn repo, e ->
              e
              |> Map.put(:languages, maybe_put(e.languages, repo["language"]))
              |> Map.put(
                :topics,
                Enum.reduce(List.wrap(repo["topics"]), e.topics, &maybe_put(&2, &1))
              )
              |> Map.put(:repos, maybe_put(e.repos, repo["full_name"]))
            end)

          Map.put(acc, id, entry)
        end

      _ ->
        acc
    end
  end

  defp add_profile_candidate(acc, _login, _suppressed_users), do: acc

  defp add_candidate(acc, person, repo, role, suppressed_users) do
    id = person["id"]
    login = person["login"]
    type = person["type"] || "User"

    if is_integer(id) and is_binary(login) and eligible_person?(login, type) do
      entry =
        case acc[id] do
          nil ->
            %{
              github_user_id: id,
              login: login,
              avatar_url: person["avatar_url"],
              html_url: person["html_url"] || "https://github.com/#{login}",
              role: role,
              contributions: int(person["contributions"], 0),
              stars_count: int(repo["stargazers_count"], 0),
              primary_language: repo["language"],
              languages: MapSet.new(),
              topics: MapSet.new(),
              repos: MapSet.new(),
              source_repo: repo["full_name"],
              source_url: repo["html_url"],
              suppressed?: MapSet.member?(suppressed_users, id)
            }

          existing ->
            existing
        end

      entry =
        entry
        |> Map.put(:stars_count, max(entry.stars_count, int(repo["stargazers_count"], 0)))
        |> Map.put(:languages, maybe_put(entry.languages, repo["language"]))
        |> Map.put(:topics, Enum.reduce(List.wrap(repo["topics"]), entry.topics, &maybe_put(&2, &1)))
        |> Map.put(:repos, maybe_put(entry.repos, repo["full_name"]))

      Map.put(acc, id, entry)
    else
      acc
    end
  end

  defp maybe_put(set, nil), do: set
  defp maybe_put(set, ""), do: set
  defp maybe_put(set, v) when is_binary(v), do: MapSet.put(set, String.slice(v, 0, 80))
  defp maybe_put(set, _), do: set

  defp eligible_person?(login, type) do
    down = String.downcase(login)

    type in ["User", "Bot"] and type != "Bot" and
      not String.ends_with?(down, "[bot]") and
      down not in ~w(dependabot github-actions renovate) and
      Regex.match?(~r/^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?$/, login)
  end

  defp existing_profiles(ids) do
    Repo.all(from p in Profile, where: p.github_user_id in ^ids, select: {p.github_user_id, p.id})
    |> Map.new()
  end

  defp existing_ooll_users(ids) do
    uids = Enum.map(ids, &to_string/1)

    Repo.all(
      from i in Ooll.Accounts.Identity,
        join: u in Ooll.Accounts.User,
        on: u.id == i.user_id,
        where: i.provider == "github" and i.uid in ^uids,
        select: {i.uid, u.username}
    )
    |> Map.new(fn {uid, username} -> {int(uid, 0), username} end)
  end

  @doc """
  Queues up to the per-run limit of chosen candidates as import jobs. Skips
  candidates already imported or suppressed. Records an import run.
  """
  def bulk_import(candidates, admin \\ nil, opts \\ []) when is_list(candidates) do
    limit = min(Policy.per_run_limit(), int(Keyword.get(opts, :limit, Policy.per_run_limit()), Policy.per_run_limit()))
    now = DateTime.utc_now(:second)

    run =
      Repo.insert!(%ImportRun{
        initiated_by_admin_id: admin && admin.id,
        input_type: Keyword.get(opts, :input_type, "search"),
        query: %{"filters" => clean_filters(Keyword.get(opts, :filters, %{})), "asked" => length(candidates)},
        status: "running",
        started_at: now,
        counters: %{}
      })

    {queued, duplicates, suppressed} =
      candidates
      |> Enum.take(max(limit, 0))
      |> Enum.reduce({0, 0, 0}, fn c, {q, d, s} ->
        id = c[:github_user_id] || c["github_user_id"]
        login = c[:login] || c["login"]

        cond do
          login in [nil, ""] ->
            {q, d, s}

          is_integer(id) and MapSet.member?(suppressed_ids(), id) ->
            {q, d, s + 1}

          is_integer(id) and Repo.exists?(from p in Profile, where: p.github_user_id == ^id) ->
            {q, d + 1, s}

          true ->
            case enqueue_import(login, q * 2) do
              {:ok, _} -> {q + 1, d, s}
              _ -> {q, d, s}
            end
        end
      end)

    counters = %{
      "queued" => queued,
      "skipped_duplicate" => duplicates,
      "skipped_suppressed" => suppressed,
      "limit" => limit
    }

    {:ok, updated} =
      run
      |> Ecto.Changeset.change(
        status: "completed",
        completed_at: DateTime.utc_now(:second),
        counters: counters
      )
      |> Repo.update()

    {:ok, updated}
  end

  defp enqueue_import(login, schedule_in) do
    Ooll.Workers.GitHubImport.enqueue(login, schedule_in: schedule_in)
  end

  defp clean_filters(filters) when is_map(filters) do
    filters
    |> Enum.map(fn {k, v} -> {to_string(k), v |> to_string() |> Policy.sanitize(120)} end)
    |> Enum.reject(fn {_k, v} -> v == "" end)
    |> Map.new()
  end

  defp clean_filters(_), do: %{}

  def list_import_runs(limit \\ 20) do
    Repo.all(
      from r in ImportRun,
        order_by: [desc: r.inserted_at],
        limit: ^limit,
        preload: [:admin]
    )
  end

  # ---------------------------------------------------------------- reads

  @doc "Gets a public profile by GitHub login. Suppressed profiles are hidden."
  def get_public_profile(login) when is_binary(login) do
    Repo.one(
      from p in Profile,
        where: p.login == ^login and is_nil(p.suppressed_at),
        order_by: [desc: p.id],
        limit: 1,
        preload: [:repositories, :claimed_by]
    )
  end

  def get_public_profile(_), do: nil

  def get_profile(id) do
    case Integer.parse(to_string(id)) do
      {n, ""} -> Repo.get(Profile, n)
      _ -> nil
    end
  end

  def get_profile_by_github_id(github_user_id),
    do: Repo.get_by(Profile, github_user_id: github_user_id)

  @doc """
  Returns a map of lowercased GitHub logins that conflict with an existing
  Ooll username, for unclaimed profiles in the given list.
  """
  def conflict_usernames(profiles) when is_list(profiles) do
    logins =
      profiles
      |> Enum.filter(fn p -> is_nil(p.claimed_by_user_id) and is_nil(p.suppressed_at) end)
      |> Enum.map(fn p -> String.downcase(to_string(p.login || "")) end)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()

    if logins == [] do
      %{}
    else
      Repo.all(
        from u in Ooll.Accounts.User,
          where: u.username in ^logins,
          select: {u.username, u.username}
      )
      |> Map.new()
    end
  end

  def conflict_usernames(_), do: %{}

  @doc "A claimed profile owned by this Ooll user, if any."
  def claimed_profile_for_user(user_id) when is_integer(user_id) do
    Repo.one(
      from p in Profile,
        where: p.claimed_by_user_id == ^user_id,
        order_by: [desc: p.claimed_at],
        limit: 1
    )
  end

  def claimed_profile_for_user(_), do: nil

  @doc "Searches public unclaimed GitHub profiles by login or name."
  def search_profiles(term, limit \\ 6) when is_binary(term) do
    like = "%" <> String.replace(term, ~r/[%_\\]/, "") <> "%"

    Repo.all(
      from p in Profile,
        where:
          is_nil(p.suppressed_at) and is_nil(p.claimed_by_user_id) and
            (ilike(p.login, ^like) or ilike(p.name, ^like)),
        order_by: [asc: p.login],
        limit: ^limit
    )
  end

  def list_profiles(term \\ nil, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)

    q =
      from p in Profile,
        order_by: [desc: p.last_synced_at, desc: p.id],
        limit: ^limit,
        preload: [:repositories, :claimed_by]

    q =
      case Keyword.get(opts, :state) do
        "unclaimed" -> where(q, [p], is_nil(p.claimed_by_user_id) and is_nil(p.suppressed_at))
        "claimed" -> where(q, [p], not is_nil(p.claimed_by_user_id) and is_nil(p.suppressed_at))
        "suppressed" -> where(q, [p], not is_nil(p.suppressed_at))
        "failed" -> where(q, [p], p.sync_status == "error")
        _ -> q
      end

    q =
      case term do
        t when t in [nil, ""] ->
          q

        t ->
          like = "%" <> String.replace(t, ~r/[%_\\]/, "") <> "%"
          where(q, [p], ilike(p.login, ^like) or ilike(p.name, ^like))
      end

    Repo.all(q)
  end

  @doc "Profile with repositories, recent activity and claim state for the admin detail screen."
  def profile_detail(id) do
    case get_profile(id) do
      nil ->
        nil

      profile ->
        profile =
          Repo.preload(profile, [:repositories, :claimed_by])
          |> Map.update!(:repositories, fn repos ->
            Enum.sort_by(repos, fn r -> (r.pushed_at && DateTime.to_unix(r.pushed_at)) || 0 end, :desc)
          end)

        activities =
          Repo.all(
            from a in Activity,
              where: a.github_profile_id == ^profile.id,
              order_by: [desc: a.source_created_at, desc: a.id],
              limit: 50,
              preload: [:repository]
          )

        %{profile: profile, activities: activities}
    end
  end

  def get_repository(id) do
    case Integer.parse(to_string(id)) do
      {n, ""} -> Repo.get(Repository, n)
      _ -> nil
    end
  end

  @doc "Most recent source events across all profiles for the admin activity view."
  def recent_activities(limit \\ 60) do
    Repo.all(
      from a in Activity,
        order_by: [desc: a.source_created_at, desc: a.id],
        limit: ^limit,
        preload: [:profile, :repository]
    )
  end

  def stats do
    total = Repo.aggregate(Profile, :count)

    suppressed =
      Repo.aggregate(from(p in Profile, where: not is_nil(p.suppressed_at)), :count)

    claimed =
      Repo.aggregate(
        from(p in Profile,
          where: not is_nil(p.claimed_by_user_id) and is_nil(p.suppressed_at)
        ),
        :count
      )

    failed =
      Repo.aggregate(from(p in Profile, where: p.sync_status == "error"), :count)

    since = DateTime.add(DateTime.utc_now(:second), -7 * 86_400, :second)

    active =
      Repo.aggregate(
        from(p in Profile,
          where: not is_nil(p.last_synced_at) and p.last_synced_at >= ^since
        ),
        :count
      )

    %{
      total: total,
      imported: total,
      suppressed: suppressed,
      claimed: claimed,
      unclaimed: total - suppressed - claimed,
      sync_failed: failed,
      active: active
    }
  end

  # ---------------------------------------------------------------- suppression / controls

  def suppress(%Profile{} = profile, admin \\ nil, reason \\ nil) do
    now = DateTime.utc_now(:second)

    attrs = %{
      github_user_id: profile.github_user_id,
      login: profile.login,
      reason: reason,
      requested_by_id: admin && admin.id,
      reviewed_by_id: admin && admin.id
    }

    suppression =
      Repo.get_by(Suppression, github_user_id: profile.github_user_id) || %Suppression{}

    with {:ok, _} <- suppression |> Suppression.changeset(attrs) |> Repo.insert_or_update() do
      profile
      |> Ecto.Changeset.change(suppressed_at: now)
      |> Repo.update()

      Repo.update_all(
        from(a in Activity,
          where:
            a.github_profile_id == ^profile.id and a.publish_status in ["pending", "published"]
        ),
        set: [publish_status: "ignored", ignored_reason: "profile_suppressed"]
      )

      {:ok, Repo.get(Profile, profile.id)}
    end
  end

  def unsuppress(%Profile{} = profile) do
    Repo.delete_all(from s in Suppression, where: s.github_user_id == ^profile.github_user_id)

    Repo.update_all(
      from(a in Activity,
        where:
          a.github_profile_id == ^profile.id and a.publish_status == "ignored" and
            a.ignored_reason == "profile_suppressed"
      ),
      set: [publish_status: "pending", ignored_reason: nil, published_at: nil, hot: 0.0]
    )

    profile
    |> Ecto.Changeset.change(suppressed_at: nil)
    |> Repo.update()
  end

  def suppress_repository(%Repository{} = repo, admin \\ nil, reason \\ nil) do
    suppression = Repo.get_by(Suppression, repo_full_name: repo.full_name) || %Suppression{}

    attrs = %{
      repo_full_name: repo.full_name,
      reason: reason,
      requested_by_id: admin && admin.id,
      reviewed_by_id: admin && admin.id
    }

    with {:ok, _} <- suppression |> Suppression.repo_changeset(attrs) |> Repo.insert_or_update() do
      Repo.update_all(
        from(a in Activity,
          where:
            a.github_repository_id == ^repo.id and a.publish_status in ["pending", "published"]
        ),
        set: [publish_status: "ignored", ignored_reason: "repository_suppressed"]
      )

      :ok
    end
  end

  def unsuppress_repository(%Repository{} = repo) do
    Repo.delete_all(from s in Suppression, where: s.repo_full_name == ^repo.full_name)

    Repo.update_all(
      from(a in Activity,
        where:
          a.github_repository_id == ^repo.id and a.publish_status == "ignored" and
            a.ignored_reason == "repository_suppressed"
      ),
      set: [publish_status: "pending", ignored_reason: nil, published_at: nil, hot: 0.0]
    )

    :ok
  end

  def repository_suppressed?(nil), do: false

  def repository_suppressed?(%Repository{full_name: full_name}) when is_binary(full_name) do
    repo_full_name_suppressed?(full_name)
  end

  def repository_suppressed?(full_name) when is_binary(full_name),
    do: repo_full_name_suppressed?(full_name)

  def repository_suppressed?(_), do: false

  defp repo_full_name_suppressed?(full_name) do
    Repo.exists?(from s in Suppression, where: s.repo_full_name == ^full_name)
  end

  def suppressed_ids do
    Repo.all(from s in Suppression, where: not is_nil(s.github_user_id), select: s.github_user_id)
    |> MapSet.new()
  end

  def suppressed_repo_names do
    Repo.all(from s in Suppression, where: not is_nil(s.repo_full_name), select: s.repo_full_name)
    |> MapSet.new()
  end

  def suppressed_ids_list, do: suppressed_ids() |> MapSet.to_list()

  @doc "Owner of a claimed profile turns automated GitHub posts on or off."
  def set_automation(%Profile{} = profile, enabled?) when is_boolean(enabled?) do
    profile
    |> Ecto.Changeset.change(automation_enabled: enabled?)
    |> Repo.update()
  end

  def update_settings(attrs) when is_map(attrs), do: Settings.put_many(attrs)

  # ---------------------------------------------------------------- internals

  def normalize_profile(user) when is_map(user) do
    %{
      github_user_id: int_or_nil(user["id"]),
      login: truncate(user["login"], 39),
      name: truncate(user["name"], 120),
      bio: truncate(user["bio"], 2000),
      avatar_url: truncate(user["avatar_url"], 500),
      html_url: truncate(user["html_url"], 500),
      location: truncate(user["location"], 120),
      public_repos: int_or_nil(user["public_repos"]) || 0,
      profile_payload:
        Map.take(user, ~w(id login type email html_url avatar_url public_repos public_gists followers
          following created_at updated_at))
    }
  end

  defp resolve(%{type: :profile, login: login}) do
    with {:ok, user} <- client().get_user(login) do
      if user["type"] == "Organization" do
        {:ok, %{kind: :organization, user: user, members: fetch_org_members(login)}}
      else
        with {:ok, repos} <- fetch_repos(login) do
          {:ok, %{kind: :profile, user: user, repos: repos}}
        end
      end
    end
  end

  defp resolve(%{type: :repository, owner: owner, repo: repo}) do
    with {:ok, _repository} <- client().get_repo(owner, repo),
         {:ok, user} <- client().get_user(owner) do
      if user["type"] == "Organization" do
        {:error, :organization}
      else
        with {:ok, repos} <- fetch_repos(owner) do
          {:ok, %{kind: :profile, user: user, repos: repos}}
        end
      end
    end
  end

  defp fetch(%{type: :profile, login: login}), do: resolve(%{type: :profile, login: login})

  defp fetch(%{type: :repository, owner: owner, repo: repo}),
    do: resolve(%{type: :repository, owner: owner, repo: repo})

  defp fetch_org_members(login) do
    case client().list_org_members(login) do
      {:ok, list} when is_list(list) -> list
      _ -> []
    end
  end

  defp import_org(org, opts) do
    login = org["login"]
    members = fetch_org_members(login)
    limit = min(Policy.per_run_limit(), int(Keyword.get(opts, :limit, Policy.per_run_limit()), Policy.per_run_limit()))
    via = "org:#{login}"

    {imported, skipped} =
      members
      |> Enum.take(max(limit, 0))
      |> Enum.reduce({0, 0}, fn member, {ok, skip} ->
        member_login = member["login"]

        cond do
          member_login in [nil, ""] ->
            {ok, skip}

          is_integer(member["id"]) and MapSet.member?(suppressed_ids(), member["id"]) ->
            {ok, skip + 1}

          is_integer(member["id"]) and
              Repo.exists?(from p in Profile, where: p.github_user_id == ^member["id"]) ->
            {ok, skip + 1}

          true ->
            case fetch(%{type: :profile, login: member_login}) do
              {:ok, %{kind: :profile, user: user, repos: repos}} ->
                case upsert_profile(user, repos, via) do
                  {:ok, _} -> {ok + 1, skip}
                  {:error, :suppressed} -> {ok, skip + 1}
                  _ -> {ok, skip}
                end

              _ ->
                {ok, skip}
            end
        end
      end)

    if members == [] do
      {:error, :empty}
    else
      {:ok, %{organization: login, imported: imported, skipped: skipped}}
    end
  end

  defp fetch_repos(login) do
    case client().list_user_repos(login) do
      {:ok, repos} when is_list(repos) -> {:ok, repos}
      {:ok, _} -> {:ok, []}
      {:error, reason} -> {:error, reason}
    end
  end

  defp upsert_profile(user, repos, via) do
    attrs = normalize_profile(user)
    now = DateTime.utc_now(:second)

    cond do
      is_nil(attrs.github_user_id) or attrs.login in [nil, ""] ->
        {:error, :invalid_payload}

      suppressed?(attrs.github_user_id) ->
        {:error, :suppressed}

      true ->
        existing = Repo.get_by(Profile, github_user_id: attrs.github_user_id)

        attrs =
          Map.merge(attrs, %{
            imported_at: (existing && existing.imported_at) || now,
            last_synced_at: now,
            sync_status: "ok",
            discovered_via: (existing && existing.discovered_via) || via || "manual"
          })

        changeset = Profile.changeset(existing || %Profile{}, attrs)

        case Repo.insert_or_update(changeset) do
          {:ok, profile} ->
            repos
            |> List.wrap()
            |> Enum.reject(&(&1["fork"] == true))
            |> Enum.each(&upsert_repository(profile, &1, now))

            profile =
              case Ooll.GitHub.AccountLinks.reconcile(profile, email: user["email"]) do
                {:link, linked, _user, _reason} -> linked
                _ -> profile
              end

            {:ok, Repo.preload(profile, [:repositories, :claimed_by], force: true)}

          {:error, changeset} ->
            {:error, changeset}
        end
    end
  end

  defp suppressed?(github_user_id) do
    Repo.exists?(from s in Suppression, where: s.github_user_id == ^github_user_id)
  end

  defp upsert_repository(%Profile{} = profile, repo, now) when is_map(repo) do
    with id when is_integer(id) <- repo["id"] do
      attrs = repository_attrs(repo, profile.github_user_id, now)
      existing = Repo.get_by(Repository, github_repo_id: id)
      cs = Repository.changeset(existing || %Repository{}, attrs)

      case Repo.insert_or_update(cs) do
        {:ok, repository} ->
          Repo.insert_all(
            ProfileRepository,
            [
              %{
                github_profile_id: profile.id,
                github_repository_id: repository.id,
                relationship: "owner",
                inserted_at: now,
                updated_at: now
              }
            ],
            on_conflict: :nothing,
            conflict_target: [:github_profile_id, :github_repository_id]
          )

          repository

        {:error, _} ->
          nil
      end
    else
      _ -> nil
    end
  end

  defp upsert_repository(_profile, _repo, _now), do: nil

  defp repository_attrs(repo, owner_github_user_id, now) do
    id = int_or_nil(repo["id"])
    name = truncate(repo["name"], 120)
    full_name = truncate(repo["full_name"], 200) || "#{name}"

    %{
      github_repo_id: id,
      owner_github_user_id: int_or_nil(get_in(repo, ["owner", "id"])) || owner_github_user_id,
      name: name,
      full_name: full_name,
      description: truncate(repo["description"], 2000),
      html_url: truncate(repo["html_url"], 500),
      language: truncate(repo["language"], 60),
      topics: if(is_list(repo["topics"]), do: Enum.take(repo["topics"], 20), else: []),
      stars_count: int_or_nil(repo["stargazers_count"]) || 0,
      forks_count: int_or_nil(repo["forks_count"]) || 0,
      archived: repo["archived"] == true,
      fork: repo["fork"] == true,
      pushed_at: parse_dt(repo["pushed_at"]),
      default_branch: truncate(repo["default_branch"], 120),
      metadata:
        Map.take(repo, ~w(id full_name homepage size open_issues_count visibility created_at
          updated_at)),
      last_synced_at: now
    }
  end

  defp int(v, default) do
    case int_or_nil(v) do
      nil -> default
      n -> n
    end
  end

  defp int_or_nil(n) when is_integer(n), do: n

  defp int_or_nil(n) when is_binary(n) do
    case Integer.parse(n) do
      {i, ""} -> i
      _ -> nil
    end
  end

  defp int_or_nil(_), do: nil

  defp truncate(nil, _), do: nil
  defp truncate(s, n) when is_binary(s), do: String.slice(s, 0, n)
  defp truncate(_, _), do: nil

  defp parse_dt(nil), do: nil

  defp parse_dt(str) when is_binary(str) do
    case DateTime.from_iso8601(str) do
      {:ok, dt, _} -> DateTime.truncate(dt, :second)
      _ -> nil
    end
  end

  defp parse_dt(_), do: nil
end
