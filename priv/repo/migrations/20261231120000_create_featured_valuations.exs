defmodule Ooll.Repo.Migrations.CreateFeaturedValuations do
  use Ecto.Migration

  def change do
    create table(:featured_valuations) do
      add :github_profile_id, references(:github_profiles, on_delete: :delete_all), null: false
      add :rank, :integer, null: false, default: 0
      add :note, :string
      add :added_by_user_id, references(:users, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create unique_index(:featured_valuations, [:github_profile_id])
  end
end
