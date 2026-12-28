defmodule Ooll.DeveloperValuation.Valuation do
  @moduledoc "One dated Developer Valuation snapshot for a claimed developer."
  use Ecto.Schema
  import Ecto.Changeset

  schema "developer_valuations" do
    belongs_to :user, Ooll.Accounts.User, foreign_key: :ooll_user_id
    belongs_to :profile, Ooll.GitHub.Profile, foreign_key: :github_profile_id
    belongs_to :benchmark, Ooll.DeveloperValuation.Benchmark

    field :status, :string, default: "ready"
    field :selected_role, :string
    field :seniority, :string
    field :region, :string
    field :currency, :string
    field :engagement_type, :string, default: "employee"
    field :basis, :string, default: "gross"
    field :evidence_index, :integer
    field :compensation_min, :integer
    field :compensation_max, :integer
    field :compensation_median, :integer
    field :benchmark_as_of, :utc_datetime
    field :confidence, :string, default: "low"
    field :confidence_reason, :string
    field :methodology_version, :string
    field :generated_at, :utc_datetime
    field :visibility, :string, default: "private"
    field :hidden_at, :utc_datetime
    field :refresh_enabled, :boolean, default: true
    field :excluded_repository_ids, {:array, :integer}, default: []
    field :years_experience, :integer
    field :role_history, :string
    field :certifications, :string
    field :portfolio_notes, :string
    field :preferred_work_type, :string
    field :inputs_hash, :string
    field :summary, :map, default: %{}

    has_many :evidence, Ooll.DeveloperValuation.ValuationEvidence, foreign_key: :valuation_id
    has_many :reports, Ooll.DeveloperValuation.Report, foreign_key: :valuation_id

    timestamps(type: :utc_datetime)
  end

  def changeset(valuation, attrs) do
    valuation
    |> cast(attrs, [
      :ooll_user_id,
      :github_profile_id,
      :status,
      :selected_role,
      :seniority,
      :region,
      :currency,
      :engagement_type,
      :basis,
      :evidence_index,
      :compensation_min,
      :compensation_max,
      :compensation_median,
      :benchmark_id,
      :benchmark_as_of,
      :confidence,
      :confidence_reason,
      :methodology_version,
      :generated_at,
      :visibility,
      :hidden_at,
      :refresh_enabled,
      :excluded_repository_ids,
      :years_experience,
      :role_history,
      :certifications,
      :portfolio_notes,
      :preferred_work_type,
      :inputs_hash,
      :summary
    ])
    |> validate_required([
      :ooll_user_id,
      :status,
      :selected_role,
      :seniority,
      :region,
      :currency,
      :engagement_type,
      :basis,
      :confidence,
      :methodology_version,
      :generated_at
    ])
    |> validate_inclusion(:status, ~w(ready not_enough_data))
    |> validate_inclusion(:confidence, ~w(low medium high))
    |> validate_inclusion(:visibility, ~w(private public_summary))
    |> validate_inclusion(:basis, ~w(gross net))
    |> foreign_key_constraint(:ooll_user_id)
    |> foreign_key_constraint(:github_profile_id)
  end
end
