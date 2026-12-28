defmodule Ooll.GitHub.Publishing do
  @moduledoc """
  Converts eligible GitHub source events into attributed, automated feed
  entries. Uses deterministic templates (no LLM), honours the global publish
  switch, the claimed owner's automation setting, event-type rules, daily
  caps and suppression. Every entry keeps its source event metadata.
  """
  import Ecto.Query
  alias Ooll.{Repo, Ranking}
  alias Ooll.GitHub.{Activity, Policy, Profile, Repository, Suppression}

  @doc "Publishes every pending event that the policy allows (bounded)."
  def sweep(limit \\ 100) do
    if not Policy.auto_publish_enabled?() do
      {:ok, %{published: 0, ignored: 0, pending: 0}}
    else
      events =
        Repo.all(
          from a in Activity,
            where: a.publish_status == "pending",
            order_by: [asc: a.source_created_at, asc: a.id],
            limit: ^limit
        )

      Enum.reduce(events, %{published: 0, ignored: 0, pending: 0}, fn event, acc ->
        case decide_and_publish(event) do
          {:ok, %{publish_status: "published"}} -> %{acc | published: acc.published + 1}
          {:ok, %{publish_status: "ignored"}} -> %{acc | ignored: acc.ignored + 1}
          _ -> %{acc | pending: acc.pending + 1}
        end
      end)
      |> then(&{:ok, &1})
    end
  end

  @doc """
  Applies policy to one pending event. Returns `{:ok, activity}`. A published
  event is never rewritten. Events that wait for the publish switch stay
  pending; events that break a rule become `ignored` with a reason.
  """
  def decide_and_publish(%Activity{} = event) do
    profile = Repo.get(Profile, event.github_profile_id)
    repo = event.github_repository_id && Repo.get(Repository, event.github_repository_id)

    cond do
      event.publish_status == "published" ->
        {:ok, event}

      not Policy.auto_publish_enabled?() ->
        {:ok, event}

      profile == nil or profile.suppressed_at != nil ->
        ignore(event, "profile_suppressed")

      Suppression.repo_suppressed?(repo && repo.full_name) ->
        ignore(event, "repository_suppressed")

      profile.claimed_by_user_id != nil and profile.automation_enabled == false ->
        ignore(event, "automation_off")

      not Policy.event_allowed?(event.event_type) ->
        ignore(event, "event_type_not_allowed")

      Policy.too_old?(event.source_created_at) ->
        ignore(event, "too_old")

      duplicate_published?(event, profile) ->
        ignore(event, "duplicate")

      Policy.posts_today_for_profile(profile.id) >= Policy.posts_per_profile_per_day() ->
        ignore(event, "profile_daily_cap")

      Policy.posts_today_global() >= Policy.global_posts_per_day() ->
        ignore(event, "global_daily_cap")

      true ->
        publish(event, profile, repo)
    end
  end

  defp publish(event, profile, repo) do
    now = DateTime.utc_now(:second)
    {title, body} = render(event, profile, repo)

    event
    |> Ecto.Changeset.change(
      publish_status: "published",
      published_at: now,
      processed_at: now,
      ignored_reason: nil,
      title: title,
      body: body,
      hot: Ranking.hot(0, 0, 0, now)
    )
    |> Repo.update()
  end

  defp ignore(event, reason) do
    now = DateTime.utc_now(:second)

    event
    |> Ecto.Changeset.change(
      publish_status: "ignored",
      ignored_reason: reason,
      processed_at: now
    )
    |> Repo.update()
  end

  defp duplicate_published?(event, profile) do
    Repo.exists?(
      from a in Activity,
        where:
          a.github_profile_id == ^profile.id and a.publish_status == "published" and
            a.content_fingerprint == ^event.content_fingerprint and a.id != ^event.id
    )
  end

  @doc "Deterministic title and body for one event. Untrusted text is sanitized."
  def render(%Activity{} = event, %Profile{} = profile, repo) do
    repo_name = (repo && repo.full_name) || event.payload["repo"] || "repository"
    name = profile.name || "@#{profile.login}"

    case event.event_type do
      "release" ->
        tag = Policy.sanitize(event.payload["tag_name"], 60)
        excerpt = Policy.sanitize(event.payload["excerpt"], 280)

        title =
          ["New release:", repo_name, tag]
          |> Enum.reject(&(&1 in [nil, ""]))
          |> Enum.join(" ")
          |> Policy.sanitize(120)

        body =
          "A new version of #{repo_name} has been released." <>
            if(excerpt == "", do: "", else: " " <> excerpt)

        {title, Policy.sanitize(body, 500)}

      "new_repository" ->
        description = Policy.sanitize(event.payload["description"], 240)

        title = Policy.sanitize("#{repo_name} is now public", 120)

        body =
          if description == "",
            do: "A new public repository from #{name}.",
            else: description

        {title, Policy.sanitize(body, 500)}

      "pushed" ->
        count = int(event.payload["count"], 1)
        suffix = if count == 1, do: "", else: "s"

        title =
          Policy.sanitize(
            "#{name} pushed #{count} update#{suffix} to #{repo_name}",
            120
          )

        messages =
          event.payload["messages"]
          |> List.wrap()
          |> Enum.map(&Policy.sanitize(&1, 120))
          |> Enum.reject(&(&1 == ""))
          |> Enum.take(4)

        body =
          case messages do
            [] -> "Public commits were pushed to #{repo_name}."
            msgs -> "Public commits: " <> Enum.map_join(msgs, " · ", &"“#{&1}”")
          end

        {title, Policy.sanitize(body, 500)}

      _ ->
        {Policy.sanitize("GitHub update for #{repo_name}", 120), ""}
    end
  end

  defp int(n, _default) when is_integer(n), do: n
  defp int(_, default), do: default
end
