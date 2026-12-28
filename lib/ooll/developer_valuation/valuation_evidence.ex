defmodule Ooll.DeveloperValuation.ValuationEvidence do
  @moduledoc "One source-linked observation that supports a valuation."
  use Ecto.Schema
  import Ecto.Changeset

  schema "valuation_evidence" do
    belongs_to :valuation, Ooll.DeveloperValuation.Valuation
    field :category, :string
    field :signal_key, :string
    field :normalized_value, :float
    field :explanation, :string
    field :source_type, :string, default: "github"
    field :source_url, :string
    field :observed_at, :utc_datetime
    field :confidence, :string
    field :evidence_payload, :map, default: %{}

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(evidence, attrs) do
    evidence
    |> cast(attrs, [
      :valuation_id,
      :category,
      :signal_key,
      :normalized_value,
      :explanation,
      :source_type,
      :source_url,
      :observed_at,
      :confidence,
      :evidence_payload
    ])
    |> validate_required([:valuation_id, :category, :signal_key, :source_type])
    |> validate_inclusion(:source_type, ~w(github user market))
  end
end
