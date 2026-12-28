defmodule Ooll.GitHub.Activity do
  @moduledoc """
  Fetches, normalizes, deduplicates and classifies public GitHub events
  (releases, new repositories, aggregated push activity) for imported
  profiles. Stores checkpoints per repository endpoint. No duplicate events
  are created: the stable external event ID is unique.
  """
  use Ecto.Schema
  import Ecto.Changeset
  import Ecto.Query
  alias Ooll.Repo
  alias Ooll.GitHub.{Client, Policy, Profile, Repository, SyncState}

  @bot_logins ~w(dependabot dependabot-preview github-actions renovate greenkeeper)
  @max_repos 10
  @event_types ~w(release new_repository pushed)

  schema "github_activities" do
    belongs_to :profile, Ooll.GitHub.Profile, foreign_key: :github_profile_id
    belongs_to :repository, Ooll.GitHub.Repository, foreign_key: :github_repository_id
    field :external_event_id, :string
    field :event_type, :string
    field :source_url, :string
    field :source_created_at, :utc_datetime
    field :payload, :map, default: %{}
    field :content_fingerprint, :string
    field :processed_at, :utc_datetime
    field :publish_status, :string, default: "pending"
    field :ignored_reason, :string
    field :published_at, :utc_datetime
    field :title, :string
    field :body, :string
    field :hot, :float, default: 0.0

    timestamps(type: :utc_datetime)
  end

  def changeset(activity, attrs) do
    activity
    |> cast(attrs, [
      :github_profile_id,
      :github_repository_id,
      :external_event_id,
      :event_type,
      :source_url,
      :source_created_at,
      :payload,
      :content_fingerprint,
      :processed_at,
      :publish_status,
      :ignored_reason,
      :published_at,
      :title,
      :body,
      :hot
    ])
    |> validate_required([:github_profile_id, :external_event_id, :event_type])
    |> unique_constraint(:external_event_id)
  end

  @doc "Event types this engine can produce."
  def event_types, do: @event_types

  defp client, do: Application.get_env(:ooll, :github_client, Client)

  # ---------------------------------------------------------------- sync

  @doc "Syncs activity for every selected public repository of one profile."
  def sync_profile(profile_or_id) do
    cond do
      not Policy.activity_sync_enabled?() ->
        {:error, :disabled}

      true ->
        profile = load_profile(profile_or_id)

        cond do
          profile == nil ->
            {:error, :not_found}

          profile.suppressed_at != nil ->
            {:error, :suppressed}

          true ->
            repos = selected_repositories(profile)

            {events, failed} =
              Enum.reduce(repos, {0, 0}, fn repo, {events, failed} ->
                case sync_repository(profile, repo) do
                  {:ok, n} -> {events + n, failed}
                  {:error, _} -> {events, failed + 1}
                end
              end)

            {:ok, %{events: events, failed_repos: failed, repositories: length(repos)}}
        end
    end
  end

  defp load_profile(%Profile{} = p), do: p

  defp load_profile(id) do
    case Integer.parse(to_string(id)) do
      {n, ""} -> Repo.get(Profile, n)
      _ -> nil
    end
  end

  @doc "Repositories selected for activity sync: owned, public, not fork, not archived."
  def selected_repositories(%Profile{} = profile) do
    Repo.all(
      from r in Repository,
        join: pr in Ooll.GitHub.ProfileRepository,
        on: pr.github_repository_id == r.id,
        where: pr.github_profile_id == ^profile.id and r.fork == false and r.archived == false,
        order_by: [desc_nulls_last: r.pushed_at],
        limit: ^@max_repos
    )
    |> Enum.reject(&Ooll.GitHub.Discovery.repository_suppressed?(&1.full_name))
  end

  @doc "Syncs one repository's releases, new-repository event and commit activity."
  def sync_repository(%Profile{} = profile, %Repository{} = repo) do
    if Ooll.GitHub.Discovery.repository_suppressed?(repo.full_name) do
      {:ok, 0}
    else
      owner = repo_owner(repo)
      now = DateTime.utc_now(:second)
      released = sync_releases(profile, repo, owner)
      new_repo = record_new_repository(profile, repo)
      pushed = sync_commits(profile, repo, owner, now)
      {:ok, released + new_repo + pushed}
    end
  end

  defp repo_owner(%Repository{full_name: full_name}) when is_binary(full_name) do
    case String.split(full_name, "/", parts: 2) do
      [owner, _] -> owner
      _ -> nil
    end
  end

  defp sync_releases(profile, repo, owner) do
    state = get_state("github_repository", repo.id, "releases")

    case client().list_releases(owner, repo.name, per_page: 10, etag: state && state.etag) do
      {:ok, :not_modified, _meta} ->
        put_repo_state(repo, "releases", state, %{last_success_at: DateTime.utc_now(:second)})
        0

      {:ok, list, meta} when is_list(list) ->
        count =
          list
          |> Enum.reject(&(&1["draft"] == true))
          |> Enum.map(fn rel -> record_event(profile, repo, release_attrs(repo, rel)) end)
          |> Enum.count(&(&1 == :created))

        put_repo_state(repo, "releases", state, %{
          etag: meta[:etag],
          cursor: latest_cursor(list, & &1["published_at"]),
          last_success_at: DateTime.utc_now(:second),
          error_code: nil
        })

        count

      {:error, reason} ->
        mark_error(state, reason)
        0
    end
  end

  defp release_attrs(repo, rel) do
    tag = Policy.sanitize(rel["tag_name"], 60)

    %{
      external_event_id: "release:#{rel["id"]}",
      event_type: "release",
      source_url: rel["html_url"],
      source_created_at: parse_dt(rel["published_at"]) || parse_dt(rel["created_at"]),
      payload: %{
        "tag_name" => tag,
        "name" => Policy.sanitize(rel["name"], 120),
        "excerpt" => Policy.sanitize(rel["body"], 280),
        "prerelease" => rel["prerelease"] == true,
        "repo" => repo.full_name,
        "repo_url" => repo.html_url
      }
    }
  end

  defp record_new_repository(profile, repo) do
    created_at = parse_dt(get_in(repo.metadata || %{}, ["created_at"]))

    attrs = %{
      external_event_id: "new_repository:#{repo.github_repo_id}",
      event_type: "new_repository",
      source_url: repo.html_url,
      source_created_at: created_at || repo.inserted_at,
      payload: %{
        "repo" => repo.full_name,
        "repo_url" => repo.html_url,
        "description" => Policy.sanitize(repo.description, 240),
        "language" => repo.language,
        "topics" => Enum.take(repo.topics || [], 6)
      }
    }

    case record_event(profile, repo, attrs) do
      :created -> 1
      _ -> 0
    end
  end

  defp sync_commits(profile, repo, owner, now) do
    state = get_state("github_repository", repo.id, "commits")
    since = (state && state.cursor) || since_iso(now)

    case client().list_commits(owner, repo.name, since: since, per_page: 20) do
      {:ok, :not_modified, _meta} ->
        put_repo_state(repo, "commits", state, %{last_success_at: now, error_code: nil})
        0

      {:ok, list, meta} when is_list(list) ->
        result = record_push(profile, repo, list)

        put_repo_state(repo, "commits", state, %{
          cursor: latest_cursor(list, &commit_date/1) || since,
          etag: meta[:etag],
          last_success_at: now,
          error_code: nil
        })

        if result == :created, do: 1, else: 0

      {:error, reason} ->
        mark_error(state, reason)
        0
    end
  end

  @doc "Aggregates one developer's meaningful commits per repository and UTC date."
  def record_push(profile, repo, commits) do
    mine =
      commits
      |> List.wrap()
      |> Enum.filter(&authored_by?(&1, profile))
      |> Enum.reject(&noise_commit?/1)

    case mine do
      [] ->
        :none

      _ ->
        latest = Enum.max_by(mine, &(commit_date(&1) || DateTime.utc_now(:second)))
        at = commit_date(latest) || DateTime.utc_now(:second)
        date = at |> DateTime.to_date() |> Date.to_iso8601()

        messages =
          mine
          |> Enum.map(&commit_message/1)
          |> Enum.reject(&(&1 == ""))
          |> Enum.uniq()
          |> Enum.take(5)

        attrs = %{
          external_event_id: "commits:#{repo.github_repo_id}:#{profile.id}:#{date}",
          event_type: "pushed",
          source_url: "https://github.com/#{repo.full_name}/commits?author=#{profile.login}",
          source_created_at: at,
          payload: %{
            "count" => length(mine),
            "messages" => messages,
            "sha" => latest["sha"],
            "date" => date,
            "author" => profile.login,
            "repo" => repo.full_name,
            "repo_url" => repo.html_url
          }
        }

        record_event(profile, repo, attrs)
    end
  end

  defp authored_by?(commit, profile) do
    login = get_in(commit, ["author", "login"])
    type = get_in(commit, ["author", "type"]) || "User"

    is_binary(login) and type != "Bot" and
      String.downcase(login) == String.downcase(profile.login) and
      not bot_login?(login)
  end

  defp bot_login?(login) do
    down = String.downcase(login)
    String.ends_with?(down, "[bot]") or down in @bot_logins
  end

  defp noise_commit?(commit) do
    msg = commit_message(commit)
    msg == "" or String.starts_with?(msg, "Merge ")
  end

  defp commit_message(commit) do
    get_in(commit, ["commit", "message"]) |> Policy.sanitize(200)
  end

  defp commit_date(commit) do
    parse_dt(get_in(commit, ["commit", "author", "date"])) ||
      parse_dt(get_in(commit, ["commit", "committer", "date"]))
  end

  # ---------------------------------------------------------------- event store

  @doc """
  Stores one event idempotently by external event ID, then applies the
  publishing policy. Returns `:created`, `:updated`, `:pending`, `:ignored`,
  `:published` or `:duplicate`.
  """
  def record_event(%Profile{} = profile, %Repository{} = repo, attrs) do
    fingerprint = fingerprint(attrs)
    now = DateTime.utc_now(:second)

    case Repo.get_by(__MODULE__, external_event_id: attrs.external_event_id) do
      nil ->
        cs =
          %__MODULE__{}
          |> changeset(
            Map.merge(attrs, %{
              github_profile_id: profile.id,
              github_repository_id: repo.id,
              content_fingerprint: fingerprint,
              publish_status: "pending",
              processed_at: now
            })
          )

        case Repo.insert(cs) do
          {:ok, activity} ->
            case Ooll.GitHub.Publishing.decide_and_publish(activity) do
              {:ok, %{publish_status: "published"}} -> :created
              {:ok, %{publish_status: "ignored"}} -> :ignored
              {:ok, _} -> :pending
              _ -> :pending
            end

          {:error, _} ->
            :duplicate
        end

      %__MODULE__{publish_status: "pending"} = existing ->
        existing
        |> Ecto.Changeset.change(
          payload: attrs.payload,
          content_fingerprint: fingerprint,
          source_created_at: attrs.source_created_at,
          processed_at: now
        )
        |> Repo.update()

        case Ooll.GitHub.Publishing.decide_and_publish(Repo.get(__MODULE__, existing.id)) do
          {:ok, %{publish_status: "published"}} -> :created
          {:ok, %{publish_status: "ignored"}} -> :ignored
          _ -> :pending
        end

      _published_or_ignored ->
        :duplicate
    end
  end

  defp fingerprint(attrs) do
    data =
      [attrs.external_event_id, attrs.event_type, attrs.source_url, inspect(attrs.payload)]
      |> Enum.join("|")

    :crypto.hash(:sha256, data) |> Base.encode16(case: :lower) |> String.slice(0, 40)
  end

  # ---------------------------------------------------------------- sync state

  def get_state(entity_type, entity_id, endpoint) do
    Repo.get_by(SyncState, entity_type: entity_type, entity_id: entity_id, endpoint: endpoint)
  end

  defp put_repo_state(repo, endpoint, nil, attrs) do
    %SyncState{}
    |> SyncState.changeset(
      Map.merge(attrs, %{
        entity_type: "github_repository",
        entity_id: repo.id,
        endpoint: endpoint
      })
    )
    |> Repo.insert(on_conflict: :nothing, conflict_target: [:entity_type, :entity_id, :endpoint])
  end

  defp put_repo_state(_repo, _endpoint, %SyncState{} = state, attrs) do
    state |> SyncState.changeset(attrs) |> Repo.update()
  end

  defp mark_error(state, reason) do
    now = DateTime.utc_now(:second)
    code = error_code(reason)
    attrs = %{last_error_at: now, error_code: code}

    if state do
      state |> SyncState.changeset(attrs) |> Repo.update()
    else
      :ok
    end
  end

  defp error_code({:rate_limited, _}), do: "rate_limited"
  defp error_code(:not_found), do: "not_found"
  defp error_code({:http, status}), do: "http_#{status}"
  defp error_code({:network, _}), do: "network"
  defp error_code(_), do: "error"

  # ---------------------------------------------------------------- reads / retention

  def get_many(ids) do
    Repo.all(from a in Ooll.GitHub.Activity, where: a.id in ^ids, preload: [:profile, :repository])
  end

  def list_for_profile(profile_id, limit \\ 50) do
    Repo.all(
      from a in Ooll.GitHub.Activity,
        where: a.github_profile_id == ^profile_id,
        order_by: [desc: a.source_created_at, desc: a.id],
        limit: ^limit,
        preload: [:repository]
    )
  end

  def counts do
    published =
      Repo.aggregate(
        from(a in Ooll.GitHub.Activity, where: a.publish_status == "published"),
        :count
      )

    pending =
      Repo.aggregate(
        from(a in Ooll.GitHub.Activity, where: a.publish_status == "pending"),
        :count
      )

    ignored =
      Repo.aggregate(
        from(a in Ooll.GitHub.Activity, where: a.publish_status == "ignored"),
        :count
      )

    %{published: published, pending: pending, ignored: ignored}
  end

  def recent_published(limit \\ 8) do
    Repo.all(
      from a in Ooll.GitHub.Activity,
        where: a.publish_status == "published",
        order_by: [desc: a.published_at],
        limit: ^limit,
        preload: [:profile, :repository]
    )
  end

  @doc "Retention: delete old ignored events, strip payloads from old published events."
  def prune(days) do
    cutoff = DateTime.add(DateTime.utc_now(:second), -days * 86_400, :second)

    Repo.delete_all(
      from a in Ooll.GitHub.Activity,
        where: a.publish_status == "ignored" and a.inserted_at < ^cutoff
    )

    Repo.update_all(
      from(a in Ooll.GitHub.Activity,
        where:
          a.publish_status == "published" and a.inserted_at < ^cutoff and a.payload != ^%{}
      ),
      set: [payload: %{}]
    )

    :ok
  end

  # ---------------------------------------------------------------- small helpers

  defp since_iso(now) do
    hours = Policy.activity_lookback_hours()
    now |> DateTime.add(-hours * 3600, :second) |> DateTime.to_iso8601()
  end

  defp latest_cursor(list, fun) do
    list
    |> Enum.map(fun)
    |> Enum.reject(&is_nil/1)
    |> Enum.sort({:desc, DateTime})
    |> List.first()
    |> case do
      nil -> nil
      dt -> DateTime.to_iso8601(dt)
    end
  end

  defp parse_dt(nil), do: nil

  defp parse_dt(str) when is_binary(str) do
    case DateTime.from_iso8601(str) do
      {:ok, dt, _} -> DateTime.truncate(dt, :second)
      _ -> nil
    end
  end

  defp parse_dt(%DateTime{} = dt), do: DateTime.truncate(dt, :second)
  defp parse_dt(_), do: nil
end
