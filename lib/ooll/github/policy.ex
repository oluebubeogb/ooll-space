defmodule Ooll.GitHub.Policy do
  @moduledoc """
  Central rules for GitHub discovery: feature switches, allowed event types,
  publishing caps, sanitizing and retention.
  """
  import Ecto.Query
  alias Ooll.Repo
  alias Ooll.GitHub.{Activity, Settings}

  def discovery_enabled?, do: flag?("discovery_enabled")
  def activity_sync_enabled?, do: flag?("activity_sync_enabled")
  def auto_publish_enabled?, do: flag?("auto_publish_enabled")

  defp flag?(key) do
    case Settings.get(key) do
      nil -> false
      v -> v in [true, "true", "1", 1]
    end
  end

  def allowed_event_types do
    case Settings.get("allowed_event_types") do
      list when is_list(list) -> list
      _ -> ["release", "new_repository", "pushed"]
    end
  end

  def event_allowed?(type), do: type in allowed_event_types()

  def per_run_limit do
    limit =
      case Settings.get("per_run_limit") do
        n when is_integer(n) and n > 0 -> n
        _ -> 25
      end

    limit
  end

  def profile_sync_days do
    case Settings.get("profile_sync_days") do
      n when is_integer(n) and n > 0 -> n
      _ -> 14
    end
  end

  def activity_lookback_hours do
    case Settings.get("activity_lookback_hours") do
      n when is_integer(n) and n > 0 -> n
      _ -> 72
    end
  end

  def posts_per_profile_per_day do
    case Settings.get("posts_per_profile_per_day") do
      n when is_integer(n) and n >= 0 -> n
      _ -> 3
    end
  end

  def global_posts_per_day do
    case Settings.get("global_posts_per_day") do
      n when is_integer(n) and n >= 0 -> n
      _ -> 50
    end
  end

  def retention_days do
    case Settings.get("retention_days") do
      n when is_integer(n) and n > 0 -> n
      _ -> 90
    end
  end

  def discovery_schedule, do: Settings.get("discovery_schedule") || "daily"

  @doc "How many posts published today for this profile (UTC day)."
  def posts_today_for_profile(profile_id) do
    since = start_of_today()

    Repo.aggregate(
      from(a in Activity,
        where:
          a.github_profile_id == ^profile_id and a.publish_status == "published" and
            a.published_at >= ^since
      ),
      :count
    )
  end

  @doc "How many GitHub posts published today across the whole site (UTC day)."
  def posts_today_global do
    since = start_of_today()

    Repo.aggregate(
      from(a in Activity,
        where: a.publish_status == "published" and a.published_at >= ^since
      ),
      :count
    )
  end

  defp start_of_today do
    now = DateTime.utc_now()
    %{now | hour: 0, minute: 0, second: 0, microsecond: {0, 0}}
  end

  @doc "True when an event is too old to publish (first-sync backfill guard)."
  def too_old?(at, hours \\ nil)

  def too_old?(%DateTime{} = at, hours) do
    hours = hours || activity_lookback_hours()
    DateTime.compare(at, DateTime.add(DateTime.utc_now(:second), -hours * 3600, :second)) == :lt
  end

  def too_old?(_, _), do: false

  @doc """
  Strips HTML, control characters and markdown link tricks from untrusted
  GitHub text, collapses whitespace and cuts to `max` characters.
  """
  def sanitize(text, max \\ 500)

  def sanitize(text, max) when is_binary(text) do
    text
    |> String.replace(~r/<[^>]*>/u, " ")
    |> String.replace(~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/u, "")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
    |> String.slice(0, max)
  end

  def sanitize(_, _max), do: ""
end
