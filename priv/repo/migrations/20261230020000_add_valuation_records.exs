defmodule Ooll.Repo.Migrations.AddValuationRecords do
  use Ecto.Migration

  def change do
    alter table(:valuation_reports) do
      add :accepted_at, :utc_datetime
    end

    create table(:valuation_repositories) do
      add :valuation_id, references(:developer_valuations, on_delete: :delete_all), null: false
      add :full_name, :string, null: false
      add :url, :string
      add :repo_type, :string, null: false, default: "original"
      add :credit, :float, null: false, default: 0.0
      add :evidence, :text
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:valuation_repositories, [:valuation_id])

    create table(:valuation_contributions) do
      add :valuation_id, references(:developer_valuations, on_delete: :delete_all), null: false
      add :repo, :string, null: false
      add :url, :string
      add :contribution_type, :string, null: false, default: "original"
      add :credit, :float, null: false, default: 0.0
      add :evidence, :text
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:valuation_contributions, [:valuation_id])

    create table(:valuation_competencies) do
      add :valuation_id, references(:developer_valuations, on_delete: :delete_all), null: false
      add :competency_key, :string, null: false
      add :label, :string
      add :weight, :float, null: false, default: 0.0
      add :score, :integer
      add :confidence, :string
      add :evidence, :map, null: false, default: %{}
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:valuation_competencies, [:valuation_id, :competency_key])

    create table(:valuation_salary_benchmarks) do
      add :valuation_id, references(:developer_valuations, on_delete: :delete_all), null: false
      add :benchmark_id, :bigint
      add :role_family, :string
      add :seniority, :string
      add :geography, :string
      add :currency, :string
      add :engagement_type, :string
      add :basis, :string
      add :min_amount, :bigint
      add :max_amount, :bigint
      add :median_amount, :bigint
      add :source_name, :string
      add :source_url, :string
      add :sample_size, :integer
      add :collected_at, :utc_datetime
      add :quality_status, :string
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:valuation_salary_benchmarks, [:valuation_id])

    create table(:valuation_shares) do
      add :valuation_id, references(:developer_valuations, on_delete: :delete_all), null: false
      add :report_id, references(:valuation_reports, on_delete: :delete_all), null: false
      add :owner_user_id, references(:users, on_delete: :delete_all), null: false
      add :token_hash, :string, null: false
      add :expires_at, :utc_datetime
      add :revoked_at, :utc_datetime
      add :accepted_at, :utc_datetime
      add :view_count, :integer, null: false, default: 0
      timestamps(type: :utc_datetime)
    end

    create unique_index(:valuation_shares, [:token_hash])
    create index(:valuation_shares, [:valuation_id])
  end
end
