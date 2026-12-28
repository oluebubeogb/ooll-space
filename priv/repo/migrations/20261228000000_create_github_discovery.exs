defmodule Ooll.Repo.Migrations.CreateGithubDiscovery do
  use Ecto.Migration

  def change do
    create table(:github_profiles) do
      add :github_user_id, :bigint, null: false
      add :login, :citext, null: false
      add :name, :string
      add :bio, :text
      add :avatar_url, :string, size: 500
      add :html_url, :string, size: 500
      add :location, :string
      add :public_repos, :integer, null: false, default: 0
      add :profile_payload, :map, null: false, default: %{}
      add :imported_at, :utc_datetime
      add :last_synced_at, :utc_datetime
      add :sync_status, :string, null: false, default: "ok"
      add :claimed_by_user_id, references(:users, on_delete: :nilify_all)
      add :claimed_at, :utc_datetime
      add :suppressed_at, :utc_datetime
      add :automation_enabled, :boolean, null: false, default: true
      timestamps(type: :utc_datetime)
    end

    create unique_index(:github_profiles, [:github_user_id])
    create index(:github_profiles, [:login])
    create index(:github_profiles, [:claimed_by_user_id])
    create index(:github_profiles, [:suppressed_at])

    create table(:github_repositories) do
      add :github_repo_id, :bigint, null: false
      add :owner_github_user_id, :bigint
      add :name, :string, null: false
      add :full_name, :string, null: false
      add :description, :text
      add :html_url, :string, size: 500
      add :language, :string
      add :topics, {:array, :string}, null: false, default: []
      add :stars_count, :integer, null: false, default: 0
      add :forks_count, :integer, null: false, default: 0
      add :archived, :boolean, null: false, default: false
      add :fork, :boolean, null: false, default: false
      add :pushed_at, :utc_datetime
      add :default_branch, :string
      add :metadata, :map, null: false, default: %{}
      add :last_synced_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:github_repositories, [:github_repo_id])
    create index(:github_repositories, [:owner_github_user_id])
    create index(:github_repositories, [:pushed_at])

    create table(:github_profile_repositories) do
      add :github_profile_id, references(:github_profiles, on_delete: :delete_all), null: false
      add :github_repository_id, references(:github_repositories, on_delete: :delete_all),
        null: false

      add :relationship, :string, null: false, default: "owner"
      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :github_profile_repositories,
             [:github_profile_id, :github_repository_id],
             name: :github_profile_repositories_unique
           )

    create index(:github_profile_repositories, [:github_repository_id])

    create table(:github_suppressions) do
      add :github_user_id, :bigint, null: false
      add :login, :string
      add :reason, :text
      add :requested_by_id, references(:users, on_delete: :nilify_all)
      add :reviewed_by_id, references(:users, on_delete: :nilify_all)
      add :expires_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:github_suppressions, [:github_user_id])

    create table(:github_claim_attempts) do
      add :github_profile_id, references(:github_profiles, on_delete: :delete_all), null: false
      add :ooll_user_id, references(:users, on_delete: :delete_all), null: false
      add :provider, :string, null: false, default: "github"
      add :status, :string, null: false, default: "pending"
      add :expires_at, :utc_datetime, null: false
      add :consumed_at, :utc_datetime
      add :verified_github_user_id, :bigint
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:github_claim_attempts, [:github_profile_id])
    create index(:github_claim_attempts, [:ooll_user_id])
  end
end
