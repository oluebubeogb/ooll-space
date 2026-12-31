defmodule Ooll.Meetings.Meeting do
  @moduledoc "A meeting in a Space, optionally scoped to a channel."
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(scheduled waiting live ended cancelled)
  @modes ~w(auto manual)

  schema "space_meetings" do
    belongs_to :space, Ooll.Spaces.Space
    belongs_to :channel, Ooll.Spaces.Channel
    field :title, :string
    field :description, :string
    field :status, :string, default: "scheduled"
    field :start_mode, :string, default: "manual"
    field :scheduled_at, :utc_datetime
    field :started_at, :utc_datetime
    field :ended_at, :utc_datetime
    belongs_to :creator, Ooll.Accounts.User, foreign_key: :created_by_id
    belongs_to :started_by, Ooll.Accounts.User
    field :livekit_room_name, :string
    field :code, :string
    field :locked, :boolean, default: false
    field :max_participants, :integer, default: 50
    field :settings, :map, default: %{}
    timestamps(type: :utc_datetime)
  end

  def changeset(meeting, attrs) do
    meeting
    |> cast(attrs, [
      :space_id,
      :channel_id,
      :title,
      :description,
      :status,
      :start_mode,
      :scheduled_at,
      :started_at,
      :ended_at,
      :created_by_id,
      :started_by_id,
      :livekit_room_name,
      :code,
      :locked,
      :max_participants,
      :settings
    ])
    |> validate_required([:space_id, :title, :status, :start_mode, :livekit_room_name, :code, :created_by_id])
    |> validate_length(:title, min: 1, max: 120)
    |> validate_length(:description, max: 2000)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:start_mode, @modes)
    |> validate_number(:max_participants, greater_than_or_equal_to: 2, less_than_or_equal_to: 500)
    |> unique_constraint(:livekit_room_name)
    |> unique_constraint(:code)
    |> foreign_key_constraint(:channel_id)
    |> foreign_key_constraint(:space_id)
  end
end

defmodule Ooll.Meetings.Share do
  @moduledoc "An Input, person, project or Space pinned into a live meeting."
  use Ecto.Schema
  import Ecto.Changeset

  @subject_types ~w(input user project space)

  schema "space_meeting_shares" do
    belongs_to :meeting, Ooll.Meetings.Meeting
    belongs_to :input, Ooll.Inputs.Input
    belongs_to :shared_by, Ooll.Accounts.User
    field :subject_type, :string, default: "input"
    field :subject_id, :integer
    field :focused, :boolean, default: false
    field :position, :integer, default: 0
    field :subject, :any, virtual: true
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def subject_types, do: @subject_types

  def changeset(share, attrs) do
    share
    |> cast(attrs, [
      :meeting_id,
      :input_id,
      :subject_type,
      :subject_id,
      :shared_by_id,
      :focused,
      :position
    ])
    |> validate_required([:meeting_id, :subject_type])
    |> validate_inclusion(:subject_type, @subject_types)
    |> validate_subject()
    |> unique_constraint([:meeting_id, :subject_type, :subject_id])
    |> foreign_key_constraint(:input_id)
  end

  defp validate_subject(changeset) do
    type = get_field(changeset, :subject_type)
    subject_id = get_field(changeset, :subject_id)
    input_id = get_field(changeset, :input_id)

    if subject_id || input_id do
      changeset
    else
      case type do
        "input" -> add_error(changeset, :input_id, "is required")
        _ -> add_error(changeset, :subject_id, "is required")
      end
    end
  end
end
