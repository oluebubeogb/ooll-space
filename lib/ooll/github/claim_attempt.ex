defmodule Ooll.GitHub.ClaimAttempt do
  @moduledoc "A short-lived, single-use claim intent for a discovered profile."
  use Ecto.Schema
  import Ecto.Changeset

  schema "github_claim_attempts" do
    belongs_to :profile, Ooll.GitHub.Profile, foreign_key: :github_profile_id
    belongs_to :user, Ooll.Accounts.User, foreign_key: :ooll_user_id
    field :provider, :string, default: "github"
    field :status, :string, default: "pending"
    field :expires_at, :utc_datetime
    field :consumed_at, :utc_datetime
    field :verified_github_user_id, :integer

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(attempt, attrs) do
    attempt
    |> cast(attrs, [
      :github_profile_id,
      :ooll_user_id,
      :provider,
      :status,
      :expires_at,
      :consumed_at,
      :verified_github_user_id
    ])
    |> validate_required([:github_profile_id, :ooll_user_id, :provider, :status, :expires_at])
  end
end
