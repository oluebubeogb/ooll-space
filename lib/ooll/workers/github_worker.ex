defmodule Ooll.Workers.GitHubImport do
  @moduledoc "Imports a GitHub profile, repository or organisation URL from admin discovery."
  use Oban.Worker,
    queue: :github,
    max_attempts: 3,
    unique: [period: 300, fields: [:args, :worker]]

  def enqueue(url, opts \\ []), do: %{url: url} |> new(opts) |> Oban.insert()

  @impl true
  def perform(%Oban.Job{args: %{"url" => url}}) do
    case Ooll.GitHub.Discovery.import_url(url) do
      {:ok, _} ->
        :ok

      {:error, reason}
      when reason in [
             :not_found,
             :suppressed,
             :empty,
             :invalid_input,
             :invalid_url,
             :unsupported_host,
             :unsupported_url,
             :disabled,
             :invalid_payload,
             :organization
           ] ->
        :discard

      {:error, reason} ->
        {:error, reason}
    end
  end
end

defmodule Ooll.Workers.GitHubProfileSync do
  @moduledoc "Refreshes public metadata and repositories for one imported profile."
  use Oban.Worker,
    queue: :github,
    max_attempts: 3,
    unique: [period: 3600, fields: [:args, :worker]]

  def enqueue(profile_id, opts \\ []), do: %{profile_id: profile_id} |> new(opts) |> Oban.insert()

  @impl true
  def perform(%Oban.Job{args: %{"profile_id" => id}}) do
    case Ooll.GitHub.Discovery.sync_profile(id) do
      {:ok, _profile} ->
        Ooll.Workers.GitHubActivitySync.enqueue(id)
        :ok

      {:error, reason} when reason in [:not_found, :disabled, :suppressed] ->
        :discard

      {:error, {:rate_limited, _} = reason} ->
        {:error, reason}

      {:error, reason} ->
        {:error, reason}
    end
  end
end

defmodule Ooll.Workers.GitHubRepositorySync do
  @moduledoc "Refreshes one stored public repository's metadata."
  use Oban.Worker, queue: :github, max_attempts: 3, unique: [period: 1800, fields: [:args, :worker]]

  def enqueue(repo_id), do: %{repo_id: repo_id} |> new() |> Oban.insert()

  @impl true
  def perform(%Oban.Job{args: %{"repo_id" => id}}) do
    case Ooll.GitHub.Discovery.sync_repository(id) do
      {:ok, _repo} -> :ok
      {:error, :not_found} -> :discard
      {:error, reason} -> {:error, reason}
    end
  end
end

defmodule Ooll.Workers.GitHubActivitySync do
  @moduledoc "Fetches releases and commits for one profile's selected repositories."
  use Oban.Worker,
    queue: :github,
    max_attempts: 3,
    unique: [period: 1800, fields: [:args, :worker]]

  def enqueue(profile_id, opts \\ []),
    do: %{profile_id: profile_id} |> new(opts) |> Oban.insert()

  @impl true
  def perform(%Oban.Job{args: %{"profile_id" => id}}) do
    case Ooll.GitHub.Activity.sync_profile(id) do
      {:ok, _summary} ->
        Ooll.Workers.GitHubPublish.enqueue()
        :ok

      {:error, reason} when reason in [:not_found, :disabled, :suppressed] ->
        :discard

      {:error, reason} ->
        {:error, reason}
    end
  end
end

defmodule Ooll.Workers.GitHubPublish do
  @moduledoc "Applies publishing policy to pending GitHub events."
  use Oban.Worker, queue: :github, max_attempts: 3, unique: [period: 120, fields: [:worker]]

  def enqueue, do: new(%{}) |> Oban.insert()

  @impl true
  def perform(_job) do
    Ooll.GitHub.Publishing.sweep()
    :ok
  end
end

defmodule Ooll.Workers.GitHubDiscovery do
  @moduledoc """
  Runs a bounded repository-derived candidate search and queues imports for the
  best candidates. Used by the admin button and by scheduled discovery.
  """
  use Oban.Worker,
    queue: :github,
    max_attempts: 2,
    unique: [period: 600, fields: [:args, :worker]]

  alias Ooll.GitHub.{Discovery, Policy}

  def enqueue(filters, opts \\ []) do
    args = %{
      "filters" => Map.new(filters, fn {k, v} -> {to_string(k), to_string(v)} end),
      "limit" => Keyword.get(opts, :limit, Policy.per_run_limit()),
      "admin_id" => Keyword.get(opts, :admin_id),
      "input_type" => Keyword.get(opts, :input_type, "search")
    }

    args |> new() |> Oban.insert()
  end

  @impl true
  def perform(%Oban.Job{args: args}) do
    filters = args["filters"] || %{}
    limit = args["limit"] || Policy.per_run_limit()
    admin = if id = args["admin_id"], do: Ooll.Repo.get(Ooll.Accounts.User, id)

    case Discovery.search_candidates(filters) do
      {:ok, %{candidates: candidates}} ->
        chosen = Enum.reject(candidates, & &1.suppressed?) |> Enum.take(limit)

        case Discovery.bulk_import(chosen, admin,
               limit: limit,
               filters: filters,
               input_type: args["input_type"] || "search"
             ) do
          {:ok, _run} -> :ok
          {:error, reason} -> {:error, reason}
        end

      {:error, :disabled} ->
        :discard

      {:error, {:rate_limited, reset_at}} ->
        snooze_until(reset_at)

      {:error, {:http, status}} when status in [401, 403, 422] ->
        :discard

      {:error, reason} ->
        {:error, reason}
    end
  end

  def snooze_until(%DateTime{} = reset_at) do
    seconds = DateTime.diff(reset_at, DateTime.utc_now(:second), :second)

    if seconds > 0 do
      {:snooze, min(seconds, 3600)}
    else
      :ok
    end
  end

  def snooze_until(_), do: :ok
end

defmodule Ooll.Workers.GitHubDiscoveryCron do
  @moduledoc "Daily check for scheduled discovery (daily or weekly per settings)."
  use Oban.Worker, queue: :github

  alias Ooll.GitHub.{Policy, Settings}

  @impl true
  def perform(_job) do
    schedule = Policy.discovery_schedule()

    run? =
      Policy.discovery_enabled?() and
        case schedule do
          "daily" -> true
          "weekly" -> Date.day_of_week(Date.utc_today()) == 1
          _ -> false
        end

    if run? do
      today = Date.utc_today() |> Date.add(-30) |> Date.to_iso8601()

      filters = %{
        "q" => to_string(Settings.get("discovery_query") || ""),
        "language" => to_string(Settings.get("discovery_language") || ""),
        "topic" => to_string(Settings.get("discovery_topic") || ""),
        "min_stars" => "10",
        "pushed_after" => today
      }

      Ooll.Workers.GitHubDiscovery.enqueue(filters,
        limit: Policy.per_run_limit(),
        input_type: "scheduled"
      )
    end

    :ok
  end
end

defmodule Ooll.Workers.GitHubProfileRefresh do
  @moduledoc "Daily: queue profile sync for unclaimed/claimed profiles that are stale."
  use Oban.Worker, queue: :github
  import Ecto.Query

  alias Ooll.GitHub.{Policy, Profile}

  @impl true
  def perform(_job) do
    if Policy.discovery_enabled?() do
      cutoff = DateTime.add(DateTime.utc_now(:second), -Policy.profile_sync_days() * 86_400, :second)

      ids =
        Ooll.Repo.all(
          from p in Profile,
            where: is_nil(p.suppressed_at) and (is_nil(p.last_synced_at) or p.last_synced_at < ^cutoff),
            order_by: [asc_nulls_first: p.last_synced_at],
            limit: 50,
            select: p.id
        )

      Enum.each(ids, fn id ->
        Ooll.Workers.GitHubProfileSync.enqueue(id, schedule_in: 0)
        Ooll.Workers.GitHubActivitySync.enqueue(id, schedule_in: 60)
      end)
    end

    :ok
  end
end

defmodule Ooll.Workers.GitHubActivityRefresh do
  @moduledoc "Every 12 hours: queue activity sync for active profiles and sweep pending publishes."
  use Oban.Worker, queue: :github
  import Ecto.Query

  alias Ooll.GitHub.{Activity, Policy, Profile}

  @impl true
  def perform(_job) do
    if Policy.activity_sync_enabled?() do
      since = DateTime.add(DateTime.utc_now(:second), -30 * 86_400, :second)

      ids =
        Ooll.Repo.all(
          from p in Profile,
            where:
              is_nil(p.suppressed_at) and not is_nil(p.last_synced_at) and
                p.last_synced_at >= ^since and
                (is_nil(p.claimed_by_user_id) or p.automation_enabled == true),
            order_by: [desc: p.last_synced_at],
            limit: 50,
            select: p.id
        )

      Enum.each(ids, &Ooll.Workers.GitHubActivitySync.enqueue/1)
      Ooll.Workers.GitHubPublish.enqueue()
    end

    Activity.prune(Policy.retention_days())
    :ok
  end
end

defmodule Ooll.Workers.GitHubClaimCleanup do
  @moduledoc "Daily: expire abandoned claim attempts and apply retention."
  use Oban.Worker, queue: :github

  @impl true
  def perform(_job) do
    Ooll.GitHub.Claims.cleanup_expired()
    Ooll.GitHub.Activity.prune(Ooll.GitHub.Policy.retention_days())
    :ok
  end
end
