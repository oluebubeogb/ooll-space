defmodule Ooll.Workers.ClassifyProject do
  @moduledoc "Re-infers a project's genres from its description and discussion."
  use Oban.Worker,
    queue: :genres,
    max_attempts: 3,
    unique: [period: 60, fields: [:args, :worker], states: [:available, :scheduled]]

  @impl true
  def perform(%Oban.Job{args: %{"project_id" => id}}) do
    case Ooll.Genres.classify_project(id) do
      {:error, :not_found} -> :discard
      _ -> :ok
    end
  end
end

defmodule Ooll.Workers.ReclassifyStale do
  @moduledoc "Hourly: re-classify projects whose discussion grew since the last run."
  use Oban.Worker, queue: :genres
  import Ecto.Query

  @impl true
  def perform(_job) do
    Ooll.Repo.all(
      from p in Ooll.Projects.Project,
        where:
          is_nil(p.genres_computed_at) or
            (not is_nil(p.last_input_at) and p.last_input_at > p.genres_computed_at),
        select: p.id,
        limit: 500
    )
    |> Enum.each(&Ooll.Genres.schedule_classification(&1, 0))

    :ok
  end
end

defmodule Ooll.Workers.FetchLink do
  @moduledoc "Fetches GitHub stats / Open Graph previews for a project link."
  use Oban.Worker,
    queue: :fetch,
    max_attempts: 3,
    unique: [period: 300, fields: [:args, :worker]]

  def enqueue(link_id), do: %{link_id: link_id} |> new() |> Oban.insert()

  @impl true
  def perform(%Oban.Job{args: %{"link_id" => id}}) do
    case Ooll.Repo.get(Ooll.Projects.ProjectLink, id) do
      nil ->
        :discard

      link ->
        {:ok, l} = Ooll.LinkMeta.refresh(link)

        Phoenix.PubSub.broadcast(
          Ooll.PubSub,
          "project:#{l.project_id}",
          {:project_updated, l.project_id}
        )

        :ok
    end
  end
end

defmodule Ooll.Workers.RefreshLinks do
  @moduledoc "Every 30 minutes: refresh stale link previews and repo stats."
  use Oban.Worker, queue: :fetch

  @impl true
  def perform(_job) do
    Ooll.LinkMeta.stale_links(50) |> Enum.each(&Ooll.Workers.FetchLink.enqueue/1)
    :ok
  end
end

defmodule Ooll.Workers.PruneAffinities do
  @moduledoc false
  use Oban.Worker, queue: :default

  @impl true
  def perform(_job) do
    Ooll.Feeds.prune_affinities()
    :ok
  end
end

defmodule Ooll.Workers.NotificationEmail do
  @moduledoc """
  Sends one digest email per user and kind (DMs, join requests) at most every
  15 minutes; uniqueness on the job enforces the rate limit.
  """
  use Oban.Worker, queue: :mailers, max_attempts: 5

  alias Ooll.{Accounts, Notifications}

  @impl true
  def perform(%Oban.Job{args: %{"user_id" => uid, "kind" => kind}}) do
    user = Accounts.get_user!(uid)
    pending = Notifications.unemailed_since(uid, kind)

    cond do
      pending == [] or not user.email_notifications or user.banned_at ->
        :ok

      true ->
        {:ok, _} = Ooll.Emails.notification_digest(user, kind, pending) |> Ooll.Mailer.deliver()
        Notifications.mark_emailed(Enum.map(pending, & &1.id))
        :ok
    end
  end
end
