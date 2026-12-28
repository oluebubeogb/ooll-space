defmodule Ooll.GitHub.Profile do
  @moduledoc "A GitHub-discovered developer profile. Unclaimed until ownership is proven."
  use Ecto.Schema
  import Ecto.Changeset

  schema "github_profiles" do
    field :github_user_id, :integer
    field :login, :string
    field :name, :string
    field :bio, :string
    field :avatar_url, :string
    field :html_url, :string
    field :location, :string
    field :public_repos, :integer, default: 0
    field :profile_payload, :map, default: %{}
    field :imported_at, :utc_datetime
    field :last_synced_at, :utc_datetime
    field :sync_status, :string, default: "ok"
    field :claimed_at, :utc_datetime
    field :suppressed_at, :utc_datetime
    field :automation_enabled, :boolean, default: true
    field :discovered_via, :string, default: "manual"
    belongs_to :claimed_by, Ooll.Accounts.User, foreign_key: :claimed_by_user_id

    has_many :profile_repositories, Ooll.GitHub.ProfileRepository, foreign_key: :github_profile_id
    has_many :repositories, through: [:profile_repositories, :repository]

    timestamps(type: :utc_datetime)
  end

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [
      :github_user_id,
      :login,
      :name,
      :bio,
      :avatar_url,
      :html_url,
      :location,
      :public_repos,
      :profile_payload,
      :imported_at,
      :last_synced_at,
      :sync_status,
      :automation_enabled,
      :discovered_via
    ])
    |> validate_required([:github_user_id, :login])
    |> validate_length(:login, max: 39)
    |> validate_length(:name, max: 120)
    |> validate_length(:location, max: 120)
    |> unique_constraint(:github_user_id)
  end
end
