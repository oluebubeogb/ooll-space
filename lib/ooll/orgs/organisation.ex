defmodule Ooll.Orgs.Organisation do
  @moduledoc "An organisation or team. Teams power the 'what my team shipped' view."
  use Ecto.Schema
  import Ecto.Changeset

  schema "organisations" do
    field :name, :string
    field :slug, :string
    field :kind, :string, default: "org"
    field :description, :string
    field :avatar_color, :string
    field :verified, :boolean, default: false
    belongs_to :created_by, Ooll.Accounts.User
    has_many :members, Ooll.Orgs.OrgMember
    timestamps(type: :utc_datetime)
  end

  def changeset(org, attrs) do
    org
    |> cast(attrs, [:name, :slug, :kind, :description])
    |> validate_required([:name, :slug])
    |> update_change(:slug, &Ooll.Slug.slugify/1)
    |> validate_format(:slug, ~r/^[a-z0-9][a-z0-9-]{1,40}$/)
    |> validate_inclusion(:kind, ~w(org team))
    |> unique_constraint(:slug)
  end
end

defmodule Ooll.Orgs.OrgMember do
  @moduledoc false
  use Ecto.Schema

  schema "org_members" do
    belongs_to :organisation, Ooll.Orgs.Organisation
    belongs_to :user, Ooll.Accounts.User
    field :role, :string, default: "member"
    field :title, :string
    timestamps(type: :utc_datetime)
  end
end
