defmodule Ooll.GitHub.Repository do
  @moduledoc "Public GitHub repository metadata linked to a discovered profile."
  use Ecto.Schema
  import Ecto.Changeset

  schema "github_repositories" do
    field :github_repo_id, :integer
    field :owner_github_user_id, :integer
    field :name, :string
    field :full_name, :string
    field :description, :string
    field :html_url, :string
    field :language, :string
    field :topics, {:array, :string}, default: []
    field :stars_count, :integer, default: 0
    field :forks_count, :integer, default: 0
    field :archived, :boolean, default: false
    field :fork, :boolean, default: false
    field :pushed_at, :utc_datetime
    field :default_branch, :string
    field :metadata, :map, default: %{}
    field :last_synced_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def changeset(repository, attrs) do
    repository
    |> cast(attrs, [
      :github_repo_id,
      :owner_github_user_id,
      :name,
      :full_name,
      :description,
      :html_url,
      :language,
      :topics,
      :stars_count,
      :forks_count,
      :archived,
      :fork,
      :pushed_at,
      :default_branch,
      :metadata,
      :last_synced_at
    ])
    |> validate_required([:github_repo_id, :name, :full_name])
    |> unique_constraint(:github_repo_id)
  end
end
