defmodule Ooll.Repo.Migrations.AllowMixedShareSubjects do
  use Ecto.Migration

  def up do
    alter table(:space_meeting_shares) do
      add :subject_type, :string, default: "input", null: false
      add :subject_id, :bigint
    end

    execute "UPDATE space_meeting_shares SET subject_id = input_id WHERE subject_id IS NULL",
            ""

    execute "ALTER TABLE space_meeting_shares ALTER COLUMN input_id DROP NOT NULL",
            "ALTER TABLE space_meeting_shares ALTER COLUMN input_id SET NOT NULL"

    drop_if_exists unique_index(:space_meeting_shares, [:meeting_id, :input_id])
    create unique_index(:space_meeting_shares, [:meeting_id, :subject_type, :subject_id])
    create index(:space_meeting_shares, [:subject_type, :subject_id])
  end

  def down do
    execute "DELETE FROM space_meeting_shares WHERE subject_type <> 'input'", ""

    drop_if_exists unique_index(:space_meeting_shares, [:meeting_id, :subject_type, :subject_id])
    drop_if_exists index(:space_meeting_shares, [:subject_type, :subject_id])
    create unique_index(:space_meeting_shares, [:meeting_id, :input_id])

    alter table(:space_meeting_shares) do
      remove :subject_type
      remove :subject_id
    end

    execute "ALTER TABLE space_meeting_shares ALTER COLUMN input_id SET NOT NULL", ""
  end
end
