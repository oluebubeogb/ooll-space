defmodule Ooll.Workers.MeetingStarter do
  @moduledoc "Runs at scheduled_at: auto meetings go live, manual meetings wait for a host."
  use Oban.Worker,
    queue: :default,
    max_attempts: 3,
    unique: [period: 60, fields: [:args, :worker]]

  @impl true
  def perform(%Oban.Job{args: %{"meeting_id" => id}}) do
    case Ooll.Repo.get(Ooll.Meetings.Meeting, id) do
      nil -> :discard
      meeting -> Ooll.Meetings.scheduled_tick(meeting)
    end
  end
end
