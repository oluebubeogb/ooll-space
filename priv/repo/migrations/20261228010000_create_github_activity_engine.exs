defmodule Ooll.Repo.Migrations.CreateGithubActivityEngine do
  use Ecto.Migration

  def change do
    # Where a discovered profile came from: manual | search | org:<login>
    alter table(:github_profiles) do
      add :discovered_via, :string, null: false, default: "manual"
    end

    # Allow suppressing a repository source as well as an identity.
    alter table(:github_suppressions) do
      modify :github_user_id, :bigint, null: true
      add :repo_full_name, :string
    end

    create unique_index(:github_suppressions, [:repo_full_name],
             where: "repo_full_name IS NOT NULL",
             name: :github_suppressions_repo_unique
           )

    create table(:github_activities) do
      add :github_profile_id, references(:github_profiles, on_delete: :delete_all), null: false

      add :github_repository_id, references(:github_repositories, on_delete: :nilify_all)

      add :external_event_id, :string, null: false
      add :event_type, :string, null: false
      add :source_url, :string, size: 1000
      add :source_created_at, :utc_datetime
      add :payload, :map, null: false, default: %{}
      add :content_fingerprint, :string
      add :processed_at, :utc_datetime
      add :publish_status, :string, null: false, default: "pending"
      add :ignored_reason, :string
      add :published_at, :utc_datetime
      add :title, :string
      add :body, :text
      add :hot, :float, null: false, default: 0.0
      timestamps(type: :utc_datetime)
    end

    create unique_index(:github_activities, [:external_event_id])
    create index(:github_activities, [:github_profile_id, :source_created_at])
    create index(:github_activities, [:github_repository_id])
    create index(:github_activities, [:publish_status, :source_created_at])
    create index(:github_activities, [:published_at])
    create index(:github_activities, [:inserted_at])

    create table(:github_sync_states) do
      add :entity_type, :string, null: false
      add :entity_id, :bigint, null: false
      add :endpoint, :string, null: false
      add :cursor, :string
      add :etag, :string
      add :last_success_at, :utc_datetime
      add :last_error_at, :utc_datetime
      add :error_code, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:github_sync_states, [:entity_type, :entity_id, :endpoint],
             name: :github_sync_states_unique
           )

    create table(:github_import_runs) do
      add :initiated_by_admin_id, references(:users, on_delete: :nilify_all)
      add :input_type, :string, null: false, default: "search"
      add :query, :map, null: false, default: %{}
      add :status, :string, null: false, default: "running"
      add :counters, :map, null: false, default: %{}
      add :started_at, :utc_datetime
      add :completed_at, :utc_datetime
      add :error_summary, :text
      timestamps(type: :utc_datetime)
    end

    create index(:github_import_runs, [:inserted_at])

    create table(:github_settings) do
      add :key, :string, null: false
      add :value, :map, null: false, default: %{}
      timestamps(type: :utc_datetime)
    end

    create unique_index(:github_settings, [:key])
  end
end
