defmodule Ooll.DeveloperValuation.Comparison do
  @moduledoc "Saved side-by-side comparison of 2 to 5 developers for one recruiter."
  use Ecto.Schema
  import Ecto.Changeset

  schema "valuation_comparisons" do
    belongs_to :owner, Ooll.Accounts.User, foreign_key: :owner_user_id
    field :usernames, {:array, :string}, default: []
    field :params, :map, default: %{}
    field :comparison_json, :map, default: %{}
    field :status, :string, default: "done"
    field :share_token, :string

    timestamps(type: :utc_datetime)
  end

  def changeset(comparison, attrs) do
    comparison
    |> cast(attrs, [:owner_user_id, :usernames, :params, :comparison_json, :status, :share_token])
    |> validate_required([:owner_user_id, :usernames])
    |> validate_length(:usernames, min: 2, max: 5)
  end
end
