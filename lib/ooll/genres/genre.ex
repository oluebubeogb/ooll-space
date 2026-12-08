defmodule Ooll.Genres.Genre do
  @moduledoc "A genre in the seeded taxonomy. Projects get genres inferred, never hand-picked."
  use Ecto.Schema

  schema "genres" do
    field :slug, :string
    field :name, :string
    field :color, :string, default: "green"
    field :icon, :string
    field :description, :string
    field :keywords, {:array, :string}, default: []
    field :position, :integer, default: 0
    field :projects_count, :integer, default: 0
  end
end

defmodule Ooll.Genres.ProjectGenre do
  @moduledoc false
  use Ecto.Schema

  @primary_key false
  schema "project_genres" do
    belongs_to :project, Ooll.Projects.Project, primary_key: true
    belongs_to :genre, Ooll.Genres.Genre, primary_key: true
    field :score, :float, default: 0.0
    field :rank, :integer, default: 0
  end
end
