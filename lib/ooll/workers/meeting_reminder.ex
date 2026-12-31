defmodule Ooll.Workers.MeetingReminder do
  @moduledoc "Sends a reminder about 15 minutes before a scheduled meeting starts."
  use Oban.Worker,
    queue: :default,
    max_attempts: 2,
    unique: [period: 60, fields: [:args, :worker]]

  @impl true
  def perform(%Oban.Job{args: %{"meeting_id" => id}}) do
    case Ooll.Repo.get(Ooll.Meetings.Meeting, id) do
      nil -> :discard
      %{status: status} = meeting when status in ~w(scheduled waiting) -> Ooll.Meetings.send_reminder(meeting)
      _ -> :ok
    end
  end
end
