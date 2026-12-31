defmodule Ooll.Repo.Migrations.CreateSpaceMeetings do
  use Ecto.Migration

  def change do
    alter table(:spaces) do
      add :meeting_starter_roles, {:array, :string},
        default: ["admin", "partner", "moderator"],
        null: false

      add :meeting_settings, :map,
        default: %{
          "default_start_mode" => "manual",
          "allow_screenshare" => true,
          "allow_video" => false,
          "max_participants" => 50
        },
        null: false
    end

    create table(:space_meetings) do
      add :space_id, references(:spaces, on_delete: :delete_all), null: false
      add :channel_id, references(:channels, on_delete: :nilify_all)
      add :title, :string, null: false
      add :description, :text
      add :status, :string, null: false, default: "scheduled"
      add :start_mode, :string, null: false, default: "manual"
      add :scheduled_at, :utc_datetime
      add :started_at, :utc_datetime
      add :ended_at, :utc_datetime
      add :created_by_id, references(:users, on_delete: :nilify_all)
      add :started_by_id, references(:users, on_delete: :nilify_all)
      add :livekit_room_name, :string, null: false
      add :max_participants, :integer, null: false, default: 50
      add :settings, :map, default: %{}, null: false
      timestamps(type: :utc_datetime)
    end

    create index(:space_meetings, [:space_id])
    create index(:space_meetings, [:channel_id])
    create index(:space_meetings, [:status])
    create index(:space_meetings, [:scheduled_at])
    create unique_index(:space_meetings, [:livekit_room_name])

    create table(:space_meeting_shares) do
      add :meeting_id, references(:space_meetings, on_delete: :delete_all), null: false
      add :input_id, references(:inputs, on_delete: :delete_all), null: false
      add :shared_by_id, references(:users, on_delete: :nilify_all)
      add :focused, :boolean, default: false, null: false
      add :position, :integer, default: 0, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:space_meeting_shares, [:meeting_id])
    create unique_index(:space_meeting_shares, [:meeting_id, :input_id])
  end
end
