defmodule Ooll.Meetings.Event do
  @moduledoc "Audit event for a meeting action."
  use Ecto.Schema
  import Ecto.Changeset

  schema "space_meeting_events" do
    belongs_to :meeting, Ooll.Meetings.Meeting
    belongs_to :space, Ooll.Spaces.Space
    belongs_to :user, Ooll.Accounts.User
    field :kind, :string
    field :data, :map, default: %{}
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(event, attrs) do
    event
    |> cast(attrs, [:meeting_id, :space_id, :user_id, :kind, :data])
    |> validate_required([:meeting_id, :space_id, :kind])
  end
end
