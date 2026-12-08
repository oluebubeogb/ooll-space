defmodule Ooll.Projects.Project do
  @moduledoc "A project or idea of any kind: tech, business, creative, anything."
  use Ecto.Schema
  import Ecto.Changeset

  @stages ~w(idea early prototype beta live scaling)
  def stages, do: @stages

  schema "projects" do
    belongs_to :owner, Ooll.Accounts.User
    belongs_to :organisation, Ooll.Orgs.Organisation
    field :slug, :string
    field :title, :string
    field :pitch, :string
    field :description, :string
    field :stage, :string, default: "idea"
    field :version_tag, :string
    field :location, :string
    field :country, :string
    field :cover_key, :string
    field :gallery, {:array, :map}, default: []
    field :avatar_color, :string
    field :verified, :boolean, default: false
    field :verified_kind, :string, default: "user"
    field :hidden_at, :utc_datetime
    field :likes_count, :integer, default: 0
    field :dislikes_count, :integer, default: 0
    field :inputs_count, :integer, default: 0
    field :threads_count, :integer, default: 0
    field :contributors_count, :integer, default: 1
    field :hot, :float, default: 0.0
    field :last_input_at, :utc_datetime
    field :genres_computed_at, :utc_datetime
    field :latest_input, :any, virtual: true
    field :viewer_role, :string, virtual: true
    field :my_reaction, :integer, virtual: true

    has_many :links, Ooll.Projects.ProjectLink, preload_order: [asc: :position]
    has_many :members, Ooll.Projects.ProjectMember
    has_many :roles, Ooll.Projects.ProjectRole, preload_order: [asc: :position]
    has_many :project_genres, Ooll.Genres.ProjectGenre, preload_order: [asc: :rank]
    many_to_many :genres, Ooll.Genres.Genre, join_through: Ooll.Genres.ProjectGenre

    timestamps(type: :utc_datetime)
  end

  def changeset(project, attrs) do
    project
    |> cast(attrs, [
      :title,
      :slug,
      :pitch,
      :description,
      :stage,
      :version_tag,
      :location,
      :country,
      :organisation_id
    ])
    |> validate_required([:title, :pitch])
    |> validate_length(:title, min: 2, max: 60)
    |> validate_length(:pitch, min: 10, max: 280)
    |> validate_length(:description, max: 20_000)
    |> validate_inclusion(:stage, @stages)
    |> validate_format(:version_tag, ~r/^[\w.\-]{1,16}$/, message: "like v0.6 or beta-2")
    |> validate_format(:country, ~r/^[A-Z]{2}$/, message: "use a 2-letter country code")
    |> maybe_slug()
    |> validate_format(:slug, ~r/^[a-z0-9][a-z0-9-]{1,48}$/, message: "letters, numbers and -")
    |> validate_exclusion(:slug, ~w(new edit))
    |> unique_constraint(:slug)
  end

  defp maybe_slug(changeset) do
    case get_field(changeset, :slug) do
      s when s in [nil, ""] ->
        put_change(changeset, :slug, Ooll.Slug.slugify(get_field(changeset, :title) || ""))

      s ->
        put_change(changeset, :slug, Ooll.Slug.slugify(s))
    end
  end
end

defmodule Ooll.Projects.ProjectLink do
  @moduledoc "An outside link: GitHub repo, official site, demo, store page..."
  use Ecto.Schema
  import Ecto.Changeset

  @kinds ~w(github gitlab site demo app store docs social other)
  def kinds, do: @kinds

  schema "project_links" do
    belongs_to :project, Ooll.Projects.Project
    field :kind, :string, default: "site"
    field :url, :string
    field :label, :string
    field :meta, :map, default: %{}
    field :fetched_at, :utc_datetime
    field :position, :integer, default: 0
    field :delete, :boolean, virtual: true
    timestamps(type: :utc_datetime)
  end

  def changeset(link, attrs) do
    link
    |> cast(attrs, [:kind, :url, :label, :position])
    |> validate_required([:url])
    |> update_change(:url, &String.trim/1)
    |> validate_length(:url, max: 2048)
    |> validate_change(:url, fn :url, url ->
      case URI.parse(url) do
        %URI{scheme: s, host: h} when s in ["http", "https"] and is_binary(h) and h != "" -> []
        _ -> [url: "must be a full http(s) link"]
      end
    end)
    |> put_kind()
    |> validate_inclusion(:kind, @kinds)
  end

  defp put_kind(changeset) do
    url = get_field(changeset, :url) || ""

    if String.match?(url, ~r{^https?://(www\.)?github\.com/[^/]+/[^/]+}i),
      do: put_change(changeset, :kind, "github"),
      else: changeset
  end
end

defmodule Ooll.Projects.ProjectMember do
  @moduledoc "Owner or accepted contributor of a project."
  use Ecto.Schema

  schema "project_members" do
    belongs_to :project, Ooll.Projects.Project
    belongs_to :user, Ooll.Accounts.User
    field :role, :string, default: "contributor"
    field :title, :string
    field :inputs_count, :integer, default: 0
    timestamps(type: :utc_datetime)
  end
end

defmodule Ooll.Projects.ProjectRole do
  @moduledoc "A role a project is looking for (shown as 'looking for')."
  use Ecto.Schema
  import Ecto.Changeset

  schema "project_roles" do
    belongs_to :project, Ooll.Projects.Project
    field :title, :string
    field :detail, :string
    field :open, :boolean, default: true
    field :position, :integer, default: 0
    field :pending_count, :integer, virtual: true, default: 0
    timestamps(type: :utc_datetime)
  end

  def changeset(role, attrs) do
    role
    |> cast(attrs, [:title, :detail, :open, :position])
    |> validate_required([:title])
    |> validate_length(:title, max: 60)
    |> validate_length(:detail, max: 140)
  end
end

defmodule Ooll.Projects.JoinRequest do
  @moduledoc "A request to join / collaborate on a project."
  use Ecto.Schema
  import Ecto.Changeset

  schema "join_requests" do
    belongs_to :project, Ooll.Projects.Project
    belongs_to :user, Ooll.Accounts.User
    belongs_to :project_role, Ooll.Projects.ProjectRole
    belongs_to :decided_by, Ooll.Accounts.User
    field :message, :string
    field :status, :string, default: "pending"
    field :decided_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end

  def changeset(req, attrs) do
    req
    |> cast(attrs, [:message, :project_role_id])
    |> validate_length(:message, max: 1000)
    |> unique_constraint([:project_id, :user_id],
      name: :join_requests_one_pending,
      message: "you already asked to join"
    )
  end
end
