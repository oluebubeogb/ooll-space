defmodule Ooll.Repo.Migrations.CreateDeveloperValuation do
  use Ecto.Migration

  def change do
    # Entitlement on the existing user table. Nillable; a future in time means Premium.
    alter table(:users) do
      add :premium_until, :utc_datetime
    end

    create table(:market_benchmarks) do
      add :role_family, :string, null: false
      add :seniority, :string, null: false
      add :geography, :string, null: false
      add :currency, :string, null: false
      add :engagement_type, :string, null: false, default: "employee"
      add :basis, :string, null: false, default: "gross"
      add :min_amount, :bigint
      add :max_amount, :bigint
      add :median_amount, :bigint
      add :source_name, :string, null: false
      add :source_url, :string, size: 500
      add :sample_size, :integer
      add :collected_at, :utc_datetime, null: false
      add :methodology, :text
      add :quality_status, :string, null: false, default: "pending"
      timestamps(type: :utc_datetime)
    end

    create index(
             :market_benchmarks,
             [:role_family, :seniority, :geography, :currency, :engagement_type],
             name: :market_benchmarks_cohort_idx
           )

    create table(:developer_valuations) do
      add :ooll_user_id, references(:users, on_delete: :delete_all), null: false
      add :github_profile_id, references(:github_profiles, on_delete: :nilify_all)
      add :status, :string, null: false, default: "ready"
      add :selected_role, :string, null: false
      add :seniority, :string, null: false
      add :region, :string, null: false
      add :currency, :string, null: false
      add :engagement_type, :string, null: false, default: "employee"
      add :basis, :string, null: false, default: "gross"
      add :evidence_index, :integer
      add :compensation_min, :bigint
      add :compensation_max, :bigint
      add :compensation_median, :bigint
      add :benchmark_id, references(:market_benchmarks, on_delete: :nilify_all)
      add :benchmark_as_of, :utc_datetime
      add :confidence, :string, null: false, default: "low"
      add :confidence_reason, :text
      add :methodology_version, :string, null: false
      add :generated_at, :utc_datetime, null: false
      add :visibility, :string, null: false, default: "private"
      add :hidden_at, :utc_datetime
      add :refresh_enabled, :boolean, null: false, default: true
      add :excluded_repository_ids, {:array, :bigint}, null: false, default: []
      add :years_experience, :integer
      add :role_history, :text
      add :certifications, :text
      add :portfolio_notes, :text
      add :preferred_work_type, :string
      add :inputs_hash, :string
      add :summary, :map, null: false, default: %{}
      timestamps(type: :utc_datetime)
    end

    create index(:developer_valuations, [:ooll_user_id, :generated_at])
    create index(:developer_valuations, [:github_profile_id])

    create table(:valuation_evidence) do
      add :valuation_id, references(:developer_valuations, on_delete: :delete_all), null: false
      add :category, :string, null: false
      add :signal_key, :string, null: false
      add :normalized_value, :float
      add :explanation, :text
      add :source_type, :string, null: false, default: "github"
      add :source_url, :string, size: 500
      add :observed_at, :utc_datetime
      add :confidence, :string
      add :evidence_payload, :map, null: false, default: %{}
      timestamps(type: :utc_datetime)
    end

    create index(:valuation_evidence, [:valuation_id])

    create table(:valuation_reports) do
      add :valuation_id, references(:developer_valuations, on_delete: :delete_all), null: false
      add :report_version, :integer, null: false, default: 1
      add :report_kind, :string, null: false, default: "summary"
      add :structured_report, :map, null: false, default: %{}
      add :share_token_hash, :string
      add :share_expires_at, :utc_datetime
      add :revoked_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:valuation_reports, [:valuation_id, :report_version])

    create unique_index(:valuation_reports, [:share_token_hash],
             where: "share_token_hash IS NOT NULL",
             name: :valuation_reports_share_unique
           )

    create table(:valuation_feedback) do
      add :valuation_id, references(:developer_valuations, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :nilify_all)
      add :feedback_type, :string, null: false, default: "correction"
      add :correction_payload, :map, null: false, default: %{}
      add :status, :string, null: false, default: "open"
      add :reviewed_at, :utc_datetime
      add :audit, :map, null: false, default: %{}
      timestamps(type: :utc_datetime)
    end

    create index(:valuation_feedback, [:valuation_id])
  end
end
