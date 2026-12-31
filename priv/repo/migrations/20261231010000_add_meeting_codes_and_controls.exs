defmodule Ooll.Repo.Migrations.AddMeetingCodesAndControls do
  use Ecto.Migration

  def up do
    alter table(:space_meetings) do
      add :code, :string
      add :locked, :boolean, default: false, null: false
    end

    execute(
      "UPDATE space_meetings SET code = lower(substr(md5(random()::text || id::text), 1, 9)) WHERE code IS NULL",
      "SELECT 1"
    )

    alter table(:space_meetings) do
      modify :code, :string, null: false
    end

    create unique_index(:space_meetings, [:code])

    create table(:space_meeting_events) do
      add :meeting_id, references(:space_meetings, on_delete: :delete_all), null: false
      add :space_id, references(:spaces, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :nilify_all)
      add :kind, :string, null: false
      add :data, :map, default: %{}, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:space_meeting_events, [:meeting_id])
    create index(:space_meeting_events, [:space_id])
  end

  def down do
    drop table(:space_meeting_events)
    drop unique_index(:space_meetings, [:code])
    alter table(:space_meetings) do
      remove :locked
      remove :code
    end
  end
end
