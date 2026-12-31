defmodule Ooll.GitHub.Settings do
  @moduledoc """
  Admin-tunable GitHub discovery settings. Values live in `github_settings`.
  Missing rows fall back to the defaults below. Environment variables set the
  hard defaults for the feature switches (see config/runtime.exs).
  """
  alias Ooll.{Repo, GitHub.Setting}

  @defaults %{
    "discovery_enabled" => true,
    "activity_sync_enabled" => true,
    "auto_publish_enabled" => true,
    "discovery_schedule" => "daily",
    "discovery_language" => "",
    "discovery_topic" => "",
    "discovery_query" => "",
    "per_run_limit" => 25,
    "profile_sync_days" => 14,
    "activity_lookback_hours" => 72,
    "allowed_event_types" => ["release", "new_repository", "pushed"],
    "posts_per_profile_per_day" => 3,
    "global_posts_per_day" => 50,
    "retention_days" => 90,
    "valuation_paywall_enabled" => false,
    "meetings_video_enabled" => false,
    "meetings_enabled" => true
  }

  def defaults, do: @defaults
  def keys, do: Map.keys(@defaults)

  def env_flag(name, default) do
    Application.get_env(:ooll, name, default) != false
  end

  @doc "Current value for a key (stored value, else default)."
  def get(key) when is_binary(key) do
    key = to_string(key)

    case Repo.get_by(Setting, key: key) do
      nil -> default(key)
      %Setting{value: %{"v" => v}} -> v
      %Setting{value: _} -> default(key)
    end
  end

  def all do
    stored =
      Repo.all(Setting)
      |> Map.new(fn %Setting{key: k, value: v} -> {k, unwrap(v)} end)

    Map.merge(@defaults, stored)
  end

  def put(key, value) when is_binary(key) do
    setting = Repo.get_by(Setting, key: key) || %Setting{key: key}
    setting |> Setting.changeset(%{key: key, value: %{"v" => value}}) |> Repo.insert_or_update()
  end

  def put_many(map) when is_map(map) do
    Enum.reduce_while(map, {:ok, %{}}, fn {k, v}, {:ok, acc} ->
      case put(to_string(k), v) do
        {:ok, _} -> {:cont, {:ok, Map.put(acc, to_string(k), v)}}
        {:error, cs} -> {:halt, {:error, cs}}
      end
    end)
  end

  defp unwrap(%{"v" => v}), do: v
  defp unwrap(_), do: nil

  defp default("discovery_enabled"), do: env_flag(:github_discovery_enabled, true)
  defp default("activity_sync_enabled"), do: env_flag(:github_activity_sync_enabled, true)
  defp default("auto_publish_enabled"), do: env_flag(:github_auto_publish_enabled, true)
  defp default(key), do: Map.get(@defaults, key)
end
