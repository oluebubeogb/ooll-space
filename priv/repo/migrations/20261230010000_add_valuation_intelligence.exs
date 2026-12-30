defmodule Ooll.Repo.Migrations.AddValuationIntelligence do
  use Ecto.Migration

  def change do
    create table(:developer_salary_expectations) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :amount, :bigint, null: false
      add :currency, :string, null: false, default: "NGN"
      add :period, :string, null: false, default: "monthly"
      add :employment_type, :string, null: false, default: "employee"
      add :work_arrangement, :string, null: false, default: "any"
      add :location_preference, :string
      add :negotiable, :boolean, null: false, default: false
      add :is_public, :boolean, null: false, default: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:developer_salary_expectations, [:user_id])

    create table(:valuation_comparisons) do
      add :owner_user_id, references(:users, on_delete: :delete_all), null: false
      add :usernames, {:array, :string}, null: false, default: []
      add :params, :map, null: false, default: %{}
      add :comparison_json, :map, null: false, default: %{}
      add :status, :string, null: false, default: "done"
      timestamps(type: :utc_datetime)
    end

    create index(:valuation_comparisons, [:owner_user_id, :inserted_at])

    create table(:recruiter_notes) do
      add :owner_user_id, references(:users, on_delete: :delete_all), null: false
      add :username, :string, null: false
      add :note, :text, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:recruiter_notes, [:owner_user_id, :username])
  end
end
