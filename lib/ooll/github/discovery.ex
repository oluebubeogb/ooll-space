defmodule Ooll.GitHub.Discovery do
  @moduledoc """
  Imports, syncs, lists and suppresses GitHub-discovered developer profiles.
  Uses public GitHub API data only. Never creates or edits Ooll user accounts.
  """
  import Ecto.Query
  alias Ooll.Repo

  alias Ooll.GitHub.{
    Client,
    Profile,
    ProfileRepository,
    Repository,
    Suppression,
    URL
  }

  def enabled?, do: Application.get_env(:ooll, :github_discovery_enabled, true)

  defp client, do: Application.get_env(:ooll, :github_client, Client)

  @doc "Fetches public data for an input and returns a preview without saving it."
  def preview(input) do
    if not enabled?() do
      {:error, :disabled}
    else
      with {:ok, parsed} <- URL.parse(input),
           {:ok, user, repos} <- fetch(parsed) do
        {:ok, %{input: parsed, user: normalize_profile(user), repos: repos}}
      end
    end
  end

  @doc "Imports (or re-syncs) one profile by URL or username. Idempotent by GitHub user ID."
  def import_url(input) do
    if not enabled?() do
      {:error, :disabled}
    else
      with {:ok, parsed} <- URL.parse(input),
           {:ok, user, repos} <- fetch(parsed) do
        upsert_profile(user, repos)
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
            {:ok, user, repos} ->
              upsert_profile(user, repos)

            {:error, reason} ->
              profile
              |> Ecto.Changeset.change(sync_status: "error")
              |> Repo.update()

              {:error, reason}
          end
        end
    end
  end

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

  def get_profile_by_github_id(github_user_id), do: Repo.get_by(Profile, github_user_id: github_user_id)

  def list_profiles(term \\ nil) do
    q =
      from p in Profile,
        order_by: [desc: p.last_synced_at, desc: p.id],
        limit: 100,
        preload: [:repositories, :claimed_by]

    q =
      if term in [nil, ""] do
        q
      else
        like = "%" <> String.replace(term, ~r/[%_\\]/, "") <> "%"
        where(q, [p], ilike(p.login, ^like) or ilike(p.name, ^like))
      end

    Repo.all(q)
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

    %{total: total, suppressed: suppressed, claimed: claimed, unclaimed: total - suppressed - claimed}
  end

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
    end
  end

  def unsuppress(%Profile{} = profile) do
    Repo.delete_all(from s in Suppression, where: s.github_user_id == ^profile.github_user_id)

    profile
    |> Ecto.Changeset.change(suppressed_at: nil)
    |> Repo.update()
  end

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
        Map.take(user, ~w(id login type html_url avatar_url public_repos public_gists followers
          following created_at updated_at))
    }
  end

  # ---------------------------------------------------------------- internals

  defp fetch(%{type: :profile, login: login}) do
    with {:ok, user} <- client().get_user(login),
         {:ok, repos} <- fetch_repos(login) do
      {:ok, user, repos}
    end
  end

  defp fetch(%{type: :repository, owner: owner, repo: repo}) do
    with {:ok, _repository} <- client().get_repo(owner, repo),
         {:ok, user} <- client().get_user(owner),
         {:ok, repos} <- fetch_repos(owner) do
      {:ok, user, repos}
    end
  end

  defp fetch_repos(login) do
    case client().list_user_repos(login) do
      {:ok, repos} when is_list(repos) -> {:ok, repos}
      {:ok, _} -> {:ok, []}
      {:error, reason} -> {:error, reason}
    end
  end

  defp upsert_profile(user, repos) do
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
            sync_status: "ok"
          })

        changeset = Profile.changeset(existing || %Profile{}, attrs)

        case Repo.insert_or_update(changeset) do
          {:ok, profile} ->
            repos
            |> List.wrap()
            |> Enum.reject(&(&1["fork"] == true))
            |> Enum.each(&upsert_repository(profile, &1, now))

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
    with id when is_integer(id) <- repo["id"],
         name when is_binary(name) <- repo["name"],
         full_name when is_binary(full_name) <- repo["full_name"] do
      attrs = %{
        github_repo_id: id,
        owner_github_user_id: int_or_nil(get_in(repo, ["owner", "id"])) || profile.github_user_id,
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
