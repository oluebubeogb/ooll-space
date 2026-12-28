defmodule Ooll.GitHub.ProfileRepository do
  @moduledoc "Join record between a discovered profile and a public repository."
  use Ecto.Schema
  import Ecto.Changeset

  schema "github_profile_repositories" do
    belongs_to :profile, Ooll.GitHub.Profile, foreign_key: :github_profile_id
    belongs_to :repository, Ooll.GitHub.Repository, foreign_key: :github_repository_id
    field :relationship, :string, default: "owner"

    timestamps(type: :utc_datetime)
  end

  def changeset(record, attrs) do
    record
    |> cast(attrs, [:github_profile_id, :github_repository_id, :relationship])
    |> validate_required([:github_profile_id, :github_repository_id])
    |> unique_constraint([:github_profile_id, :github_repository_id],
      name: :github_profile_repositories_unique
    )
  end
end
