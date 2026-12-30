defmodule Ooll.DeveloperValuation.Feedback do
  @moduledoc "Correction or appeal from the developer about a valuation."
  use Ecto.Schema
  import Ecto.Changeset

  @types ~w(correction dispute comment appeal)

  schema "valuation_feedback" do
    belongs_to :valuation, Ooll.DeveloperValuation.Valuation
    belongs_to :user, Ooll.Accounts.User
    field :feedback_type, :string, default: "correction"
    field :correction_payload, :map, default: %{}
    field :status, :string, default: "open"
    field :reviewed_at, :utc_datetime
    field :audit, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  def types, do: @types

  def changeset(feedback, attrs) do
    feedback
    |> cast(attrs, [
      :valuation_id,
      :user_id,
      :feedback_type,
      :correction_payload,
      :status,
      :reviewed_at,
      :audit
    ])
    |> validate_required([:valuation_id, :feedback_type])
    |> validate_inclusion(:feedback_type, @types)
    |> validate_inclusion(:status, ~w(open reviewed rejected))
  end
end
