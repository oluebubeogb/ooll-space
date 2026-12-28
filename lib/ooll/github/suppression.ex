defmodule Ooll.GitHub.Suppression do
  @moduledoc "Blocks a GitHub identity from import, sync and claiming."
  use Ecto.Schema
  import Ecto.Changeset

  schema "github_suppressions" do
    field :github_user_id, :integer
    field :login, :string
    field :reason, :string
    field :expires_at, :utc_datetime
    belongs_to :requested_by, Ooll.Accounts.User, foreign_key: :requested_by_id
    belongs_to :reviewed_by, Ooll.Accounts.User, foreign_key: :reviewed_by_id

    timestamps(type: :utc_datetime)
  end

  def changeset(suppression, attrs) do
    suppression
    |> cast(attrs, [
      :github_user_id,
      :login,
      :reason,
      :requested_by_id,
      :reviewed_by_id,
      :expires_at
    ])
    |> validate_required([:github_user_id])
    |> unique_constraint(:github_user_id)
  end
end
