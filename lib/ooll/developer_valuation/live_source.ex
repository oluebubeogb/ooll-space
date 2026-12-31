defmodule Ooll.DeveloperValuation.LiveSource do
  @moduledoc """
  Fetches fresh public GitHub data for one login: profile, repositories,
  commits, merged pull requests, contributors and a file-name scan of the top
  repositories. Every network call is best effort and never raises. When
  GitHub is unavailable, callers use stored metadata and the report says so.
  The profile README repository is still excluded. No private data is read.
  """
  alias Ooll.GitHub.{Activity, Client, Policy, Repository}

  @max_source_repos 4
  @max_fork_repos 3

  def client, do: Application.get_env(:ooll, :github_client, Client)

  @doc "Fetch live public data for one GitHub login. Returns {:ok, snapshot} or {:error, reason}."
  def fetch(login, opts \\ [])

  def fetch(login, opts) when is_binary(login) do
    login = login |> String.trim() |> String.trim_leading("@")
    max_source = Keyword.get(opts, :source_repos, @max_source_repos)

    if login == "" do
      {:error, :invalid_login}
    else
      with {:ok, user} <- call(:get_user, [login]),
           true <- is_map(user) and not is_list(user),
           {:ok, raw_repos} <- list_repos(login) do
        now = DateTime.utc_now(:second)
        repos = raw_repos |> Enum.map(&normalize_repo(&1, login)) |> Enum.reject(&is_nil/1)
        readme = Enum.filter(repos, &profile_readme?(&1, login))

        original_candidates =
          repos |> Enum.reject(&(&1.fork or profile_readme?(&1, login)))

        originals =
          original_candidates |> Enum.sort_by(&pushed_unix/1, :desc) |> Enum.take(max_source)

        forks =
          repos
          |> Enum.filter(&(&1.fork and not profile_readme?(&1, login)))
          |> Enum.sort_by(&pushed_unix/1, :desc)
          |> Enum.take(@max_fork_repos)

        source =
          Enum.reduce(originals ++ forks, %{}, fn repo, acc ->
            Map.put(acc, repo.full_name, sample_repo(repo))
          end)

        commit_activities = Enum.flat_map(originals, fn repo -> commit_events(repo, login, now) end)
        release_activities = Enum.flat_map(originals, fn repo -> release_events(repo) end)

        {fork_commits, fork_diffs} =
          Enum.reduce(forks, {%{}, %{}}, fn repo, {counts, diffs} ->
            case verified_fork_changes(repo, login) do
              {c, d} when map_size(c) > 0 -> {Map.merge(counts, c), Map.merge(diffs, d)}
              _ -> {counts, diffs}
            end
          end)

        contributors =
          Enum.reduce(Enum.take(originals, 2), %{}, fn repo, acc ->
            case call(:list_contributors, [repo_owner(repo), repo.name, [per_page: 10]]) do
              {:ok, list} when is_list(list) ->
                case Enum.find_index(list, fn c -> is_map(c) and same_login?(c["login"], login) end) do
                  nil -> acc
                  idx -> Map.put(acc, repo.full_name, idx + 1)
                end

              _ ->
                acc
            end
          end)

        prs = merged_prs(login)

        {:ok,
         %{
           login: login,
           profile: normalize_profile(user, login),
           repos: repos,
           source_repo_count: length(originals),
           activities: commit_activities ++ release_activities,
           context: %{
             "live" => true,
             "fetched_at" => DateTime.to_iso8601(now),
             "prs" => prs,
             "source" => source,
             "fork_commit_counts" => fork_commits,
             "fork_diffs" => fork_diffs,
             "contributors" => contributors,
             "public_repo_count" => length(repos),
             "readme_repo_count" => length(readme),
             "originals_considered" => length(original_candidates),
             "source_repos_inspected" => map_size(source)
           }
         }}
      else
        _ -> {:error, :live_unavailable}
      end
    end
  end

  def fetch(_, _), do: {:error, :invalid_login}

  @doc "Lightweight lookup: just the public GitHub user record for one login."
  def profile_only(login) when is_binary(login) do
    login = login |> String.trim() |> String.trim_leading("@")

    if login == "" do
      {:error, :invalid_login}
    else
      case call(:get_user, [login]) do
        {:ok, user} when is_map(user) and not is_list(user) -> {:ok, normalize_profile(user, login)}
        _ -> {:error, :not_found}
      end
    end
  end

  def profile_only(_), do: {:error, :invalid_login}

  defp list_repos(login) do
    case call(:list_user_repos, [login]) do
      {:ok, list} when is_list(list) -> {:ok, Enum.take(list, 100)}
      _ -> {:error, :live_unavailable}
    end
  end

  defp normalize_profile(user, login) when is_map(user) do
    %{
      "github_user_id" => user["id"],
      "login" => user["login"] || login,
      "name" => user["name"],
      "bio" => user["bio"],
      "avatar_url" => user["avatar_url"],
      "html_url" => user["html_url"] || "https://github.com/#{login}",
      "location" => user["location"],
      "public_repos" => user["public_repos"] || 0
    }
  end

  defp normalize_repo(raw, login) when is_map(raw) do
    name = raw["name"] || "repository"
    full_name = raw["full_name"] || "#{login}/#{name}"
    owner = get_in(raw, ["owner", "login"]) || (String.split(full_name, "/") |> List.first())

    %Repository{
      github_repo_id: raw["id"],
      owner_github_user_id: get_in(raw, ["owner", "id"]),
      name: name,
      full_name: full_name,
      description: raw["description"],
      html_url: raw["html_url"] || "https://github.com/#{full_name}",
      language: raw["language"],
      topics: List.wrap(raw["topics"]),
      stars_count: raw["stargazers_count"] || 0,
      forks_count: raw["forks_count"] || 0,
      archived: raw["archived"] == true,
      fork: raw["fork"] == true,
      pushed_at: parse_time(raw["pushed_at"]),
      default_branch: raw["default_branch"] || "main",
      last_synced_at: DateTime.utc_now(:second),
      metadata: %{"owner_login" => owner}
    }
  end

  defp normalize_repo(_, _), do: nil

  # ---------------------------------------------------------------- source scan

  defp sample_repo(%Repository{} = repo) do
    base = %{
      "available" => false,
      "url" => repo.html_url,
      "files_count" => 0,
      "code_files" => 0,
      "test_files" => 0,
      "docs_only" => false,
      "flags" => %{},
      "extensions" => %{},
      "sample_paths" => []
    }

    case call(:get_tree, [repo_owner(repo), repo.name, repo.default_branch || "main"]) do
      {:ok, %{"tree" => files}} when is_list(files) -> with_code_samples(repo, analyze_tree(repo, files))
      {:ok, list} when is_list(list) -> with_code_samples(repo, analyze_tree(repo, list))
      _ -> base
    end
  end

  defp with_code_samples(%Repository{fork: true}, analysis), do: analysis

  defp with_code_samples(%Repository{} = repo, analysis) do
    paths = analysis["sample_paths"] || []

    candidates =
      paths
      |> Enum.filter(fn p -> code_file?(p) and not test_path?(p) end)
      |> Enum.take(2)

    if candidates == [] do
      Map.put(analysis, "code_samples", %{"files_read" => 0, "lines" => 0, "functions" => 0, "paths" => []})
    else
      Map.put(analysis, "code_samples", read_code_samples(repo, candidates))
    end
  end

  defp read_code_samples(repo, paths) do
    base = %{"files_read" => 0, "lines" => 0, "functions" => 0, "paths" => []}

    Enum.reduce(paths, base, fn path, acc ->
      case call(:get_file, [repo_owner(repo), repo.name, path, repo.default_branch || "main"]) do
        {:ok, %{"content" => content, "encoding" => "base64"}} when is_binary(content) ->
          case Base.decode64(String.replace(content, ~r/\s/, "")) do
            {:ok, raw} ->
              text = String.slice(raw, 0, 20_000)
              lines = text |> String.split("\n") |> length()

              funcs =
                Regex.scan(
                  ~r/^\s*(def|defp|defmodule|class|function|func|fn|export|public|private|interface|struct)\b/m,
                  text
                )
                |> length()

              %{
                "files_read" => acc["files_read"] + 1,
                "lines" => acc["lines"] + lines,
                "functions" => acc["functions"] + funcs,
                "paths" => acc["paths"] ++ [path]
              }

            _ ->
              acc
          end

        _ ->
          acc
      end
    end)
  end

  defp analyze_tree(%Repository{} = repo, files) do
    paths =
      files
      |> Enum.map(fn f -> if is_map(f), do: f["path"], else: nil end)
      |> Enum.filter(&is_binary/1)
      |> Enum.map(&String.downcase/1)

    code_files = Enum.count(paths, &code_file?/1)
    test_files = Enum.count(paths, &test_path?/1)

    flags = %{
      "tests" => test_files > 0,
      "ci" => Enum.any?(paths, &ci_path?/1),
      "deploy" => Enum.any?(paths, &deploy_path?/1),
      "database" => Enum.any?(paths, &db_path?/1),
      "security" => Enum.any?(paths, &security_path?/1),
      "docs" => Enum.any?(paths, &String.ends_with?(&1, ".md")),
      "architecture" => Enum.any?(paths, &arch_path?/1)
    }

    extensions =
      paths
      |> Enum.filter(&code_file?/1)
      |> Enum.map(&Path.extname/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.frequencies()

    %{
      "available" => true,
      "url" => repo.html_url,
      "files_count" => length(paths),
      "code_files" => code_files,
      "test_files" => test_files,
      "docs_only" => code_files == 0 and test_files == 0 and length(paths) > 0,
      "flags" => flags,
      "extensions" => extensions,
      "sample_paths" => Enum.take(paths, 80)
    }
  end

  @code_ext ~w(.ex .exs .js .jsx .ts .tsx .mjs .cjs .py .rb .go .rs .java .kt .kts .swift .php .cs .c .h .cpp .hpp .cc .scala .dart .vue .svelte .sql .sh .html .htm .css .scss .sass .lua .r .clj .hs .zig .sol .pl .ex)

  defp code_file?(path), do: Path.extname(path) in @code_ext

  defp test_path?(path) do
    segments = String.split(path, "/")

    Enum.any?(segments, fn s -> s in ~w(test tests spec specs __tests__) end) or
      String.contains?(path, "_test.") or String.contains?(path, ".test.") or
      String.contains?(path, ".spec.") or String.ends_with?(path, "_spec.rb")
  end

  defp ci_path?(path) do
    String.starts_with?(path, ".github/workflows/") or String.contains?(path, ".gitlab-ci") or
      String.contains?(path, ".circleci") or
      Enum.any?(String.split(path, "/"), fn s ->
        s in ~w(jenkinsfile .travis.yml azure-pipelines.yml bitbucket-pipelines.yml .drone.yml)
      end)
  end

  defp deploy_path?(path) do
    base = path |> String.split("/") |> List.last() || ""
    segments = String.split(path, "/")

    base in ~w(dockerfile docker-compose.yml docker-compose.yaml compose.yml compose.yaml fly.toml render.yaml procfile vercel.json netlify.toml chart.yaml serverless.yml railway.json) or
      String.starts_with?(base, "dockerfile") or String.ends_with?(path, ".tf") or
      Enum.any?(segments, fn s -> s in ~w(k8s kubernetes helm terraform ansible deploy infra deployment .do) end)
  end

  defp db_path?(path) do
    base = path |> String.split("/") |> List.last() || ""
    segments = String.split(path, "/")

    String.ends_with?(path, ".sql") or String.contains?(path, "migration") or
      base in ~w(schema.prisma schema.rb schema.sql database.yml knexfile.js knexfile.ts ormconfig.json alembic.ini) or
      Enum.any?(segments, fn s -> s in ~w(migrations db database models seeds) end)
  end

  defp security_path?(path) do
    base = path |> String.split("/") |> List.last() || ""

    base in ~w(codeql.yml codeql.yaml dependabot.yml dependabot.yaml .env.example security.md snyk) or
      String.contains?(path, "codeql") or String.contains?(path, "dependabot") or
      String.contains?(path, "security") or
      Enum.any?(String.split(path, "/"), fn s -> s in ~w(auth middleware audit policies) end)
  end

  defp arch_path?(path) do
    segments = String.split(path, "/")

    Enum.any?(segments, fn s -> s in ~w(services service apps packages microservices modules workspaces architecture adr) end) or
      String.contains?(path, "architecture") or String.contains?(path, "docker-compose") or
      String.contains?(path, "pnpm-workspace") or String.contains?(path, "nx.json") or
      String.contains?(path, "turbo.json")
  end

  # ---------------------------------------------------------------- commits

  defp code_diff?(path) do
    path = String.downcase(path)
    code = Enum.any?(String.split(path, "/"), fn s -> Path.extname(s) in @code_ext end)
    code and not test_path?(path) and not String.ends_with?(path, ".md")
  end

  # Fork credit: only commits with changed code files count. Docs-only changes do not count.
  defp verified_fork_changes(repo, login) do
    case call(:list_commits, [repo_owner(repo), repo.name, [author: login, per_page: 5]]) do
      {:ok, list} when is_list(list) ->
        commits = list |> Enum.filter(fn c -> is_map(c) and commit_by?(c, login) end) |> Enum.take(5)

        Enum.reduce(commits, {%{}, %{}}, fn c, {counts, diffs} ->
          sha = c["sha"]

          detail =
            case is_binary(sha) && call(:get_commit, [repo_owner(repo), repo.name, sha]) do
              {:ok, %{"files" => files}} when is_list(files) -> files
              _ -> []
            end

          code =
            Enum.filter(detail, fn f ->
              is_map(f) and is_binary(f["filename"]) and code_diff?(f["filename"])
            end)

          if code != [] do
            files = length(code)

            lines =
              Enum.reduce(code, 0, fn f, acc ->
                acc + (if is_integer(f["additions"]), do: f["additions"], else: 0) +
                  (if is_integer(f["deletions"]), do: f["deletions"], else: 0)
              end)

            paths = code |> Enum.map(fn f -> f["filename"] end) |> Enum.take(5)
            entry = diffs[repo.full_name] || %{"commits" => 0, "files" => 0, "lines" => 0, "paths" => []}

            updated = %{
              "commits" => entry["commits"] + 1,
              "files" => entry["files"] + files,
              "lines" => entry["lines"] + lines,
              "paths" => Enum.uniq(entry["paths"] ++ paths) |> Enum.take(8)
            }

            total = entry["commits"] + 1
            {Map.put(counts, repo.full_name, total), Map.put(diffs, repo.full_name, updated)}
          else
            {counts, diffs}
          end
        end)

      _ ->
        {%{}, %{}}
    end
  end

  defp commit_events(%Repository{} = repo, login, now) do
    case call(:list_commits, [repo_owner(repo), repo.name, [author: login, per_page: 100]]) do
      {:ok, list} when is_list(list) ->
        list
        |> Enum.filter(fn c -> is_map(c) and commit_by?(c, login) end)
        |> Enum.take(100)
        |> Enum.map(fn c ->
          at = commit_time(c) || now

          %Activity{
            github_repository_id: repo.id || repo.github_repo_id,
            external_event_id: "live:#{repo.full_name}:#{c["sha"] || :erlang.phash2(at)}",
            event_type: "pushed",
            source_url: c["html_url"] || repo.html_url,
            source_created_at: at,
            payload: %{"live" => true, "repo" => repo.full_name},
            title: "Public commit"
          }
        end)

      _ ->
        []
    end
  end

  # ---------------------------------------------------------------- releases / tags

  # Public releases and tags from the analysed repositories. A tag that has no
  # release is counted too, so release discipline is not under-counted.
  defp release_events(%Repository{} = repo) do
    owner = repo_owner(repo)

    {releases, release_tags} =
      case call(:list_releases, [owner, repo.name, [per_page: 30]]) do
        {:ok, list} when is_list(list) ->
          rows =
            list
            |> Enum.filter(fn r -> is_map(r) and r["draft"] != true end)
            |> Enum.map(fn r ->
              tag = r["tag_name"]
              id = r["id"] || tag || :erlang.phash2(r)

              %Activity{
                github_repository_id: repo.id || repo.github_repo_id,
                external_event_id: "live-release:#{repo.full_name}:#{id}",
                event_type: "release",
                source_url: r["html_url"] || repo.html_url,
                source_created_at: parse_time(r["published_at"]) || parse_time(r["created_at"]),
                payload: %{"live" => true, "repo" => repo.full_name, "tag_name" => tag},
                title: r["name"] || tag || "Release"
              }
            end)

          {rows, MapSet.new(Enum.map(rows, fn a -> a.payload["tag_name"] end))}

        _ ->
          {[], MapSet.new()}
      end

    tags =
      case call(:list_tags, [owner, repo.name, [per_page: 30]]) do
        {:ok, list} when is_list(list) ->
          list
          |> Enum.filter(fn t -> is_map(t) and is_binary(t["name"]) end)
          |> Enum.reject(fn t -> MapSet.member?(release_tags, t["name"]) end)
          |> Enum.take(15)
          |> Enum.with_index()
          |> Enum.map(fn {t, i} -> tag_event(repo, owner, t, i < 3) end)
          |> Enum.reject(&is_nil/1)

        _ ->
          []
      end

    releases ++ tags
  end

  defp tag_event(%Repository{} = repo, owner, tag, fetch_date?) do
    name = tag["name"]
    sha = get_in(tag, ["commit", "sha"])

    at =
      if fetch_date? do
        case is_binary(sha) && call(:get_commit, [owner, repo.name, sha]) do
          {:ok, %{"commit" => %{"author" => %{"date" => date}}}} -> parse_time(date)
          {:ok, %{"commit" => %{"committer" => %{"date" => date}}}} -> parse_time(date)
          _ -> nil
        end
      end

    %Activity{
      github_repository_id: repo.id || repo.github_repo_id,
      external_event_id: "live-tag:#{repo.full_name}:#{name}",
      event_type: "release",
      source_url: "https://github.com/#{repo.full_name}/releases/tag/#{URI.encode_www_form(to_string(name))}",
      source_created_at: at || repo.pushed_at || DateTime.utc_now(:second),
      payload: %{"live" => true, "repo" => repo.full_name, "tag_name" => name, "tag_only" => true},
      title: "Tag #{name}"
    }
  end

  defp commit_by?(commit, login) do
    author = get_in(commit, ["author", "login"])
    committer = get_in(commit, ["committer", "login"])
    same_login?(author, login) or same_login?(committer, login)
  end

  defp commit_time(commit) do
    at = get_in(commit, ["commit", "author", "date"]) || get_in(commit, ["commit", "committer", "date"])
    parse_time(at)
  end

  # ---------------------------------------------------------------- merged PRs

  defp merged_prs(login) do
    query = "author:#{login} type:pr is:merged"

    case call(:search_issues, [query, [per_page: 30, sort: "updated"]]) do
      {:ok, %{"items" => items}} when is_list(items) ->
        items
        |> Enum.filter(fn item ->
          is_map(item) and get_in(item, ["pull_request", "merged_at"]) != nil and
            same_login?(get_in(item, ["user", "login"]), login)
        end)
        |> Enum.take(30)
        |> Enum.map(fn item ->
          title = Policy.sanitize(to_string(item["title"] || ""), 160)

          %{
            "repo" => pr_repo(item),
            "title" => title,
            "url" => item["html_url"],
            "merged_at" => get_in(item, ["pull_request", "merged_at"]),
            "docs_only" => docs_pr?(title)
          }
        end)
        |> Enum.reject(fn pr -> pr["repo"] in [nil, ""] end)

      _ ->
        []
    end
  end

  defp pr_repo(item) do
    repo_url = item["repository_url"]

    cond do
      is_binary(repo_url) and String.contains?(repo_url, "/repos/") ->
        repo_url |> String.split("/") |> Enum.take(-2) |> Enum.join("/")

      is_binary(item["html_url"]) ->
        case String.split(item["html_url"], "/") do
          ["https:", "", "github.com", owner, name | _] -> "#{owner}/#{name}"
          _ -> nil
        end

      true ->
        nil
    end
  end

  defp docs_pr?(title) do
    t = String.downcase(title || "")

    String.starts_with?(t, "docs") or String.starts_with?(t, "doc:") or
      String.contains?(t, "readme") or String.contains?(t, "documentation") or
      String.contains?(t, "typo")
  end

  # ---------------------------------------------------------------- helpers

  defp profile_readme?(repo, login) when is_binary(login) and login != "" do
    login = String.downcase(login)
    name = repo.name |> to_string() |> String.trim() |> String.downcase()
    full_name = repo.full_name |> to_string() |> String.trim() |> String.downcase()
    name == login or full_name == "#{login}/#{login}"
  end

  defp profile_readme?(_, _), do: false

  defp repo_owner(%Repository{} = repo) do
    case repo.metadata do
      %{"owner_login" => owner} when is_binary(owner) and owner != "" ->
        owner

      _ ->
        case String.split(repo.full_name || "", "/", parts: 2) do
          [owner, _] -> owner
          _ -> ""
        end
    end
  end

  defp pushed_unix(%Repository{pushed_at: %DateTime{} = at}), do: DateTime.to_unix(at)

  defp pushed_unix(%Repository{last_synced_at: %DateTime{} = at}), do: DateTime.to_unix(at)
  defp pushed_unix(_), do: 0

  defp same_login?(a, b) when is_binary(a) and is_binary(b) do
    String.downcase(String.trim(a)) == String.downcase(String.trim(b))
  end

  defp same_login?(_, _), do: false

  defp parse_time(%DateTime{} = dt), do: dt

  defp parse_time(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} -> dt
      _ -> nil
    end
  end

  defp parse_time(_), do: nil

  defp call(fun, args) do
    client = client()
    arity = length(args)

    if Code.ensure_loaded?(client) and function_exported?(client, fun, arity) do
      try do
        apply(client, fun, args)
      rescue
        _ -> {:error, :live_unavailable}
      catch
        _, _ -> {:error, :live_unavailable}
      end
    else
      {:error, :live_unavailable}
    end
  end
end
