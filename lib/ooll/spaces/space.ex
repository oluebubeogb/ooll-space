defmodule Ooll.Spaces.Space do
  @moduledoc "A Space is a group: members, channels, real-time chat."
  use Ecto.Schema
  import Ecto.Changeset

  schema "spaces" do
    field :slug, :string
    field :name, :string
    field :description, :string
    field :visibility, :string, default: "public"
    field :kind, :string, default: "community"
    field :avatar_color, :string
    field :verified, :boolean, default: false
    belongs_to :owner, Ooll.Accounts.User
    field :members_count, :integer, default: 0
    field :inputs_shared_count, :integer, default: 0
    field :topics, {:array, :string}, default: []
    field :meeting_starter_roles, {:array, :string}, default: ["admin", "partner", "moderator"]

    field :meeting_settings, :map,
      default: %{
        "default_start_mode" => "manual",
        "allow_screenshare" => true,
        "allow_video" => false,
        "max_participants" => 50
      }

    field :hidden_at, :utc_datetime
    has_many :channels, Ooll.Spaces.Channel, preload_order: [asc: :position]
    timestamps(type: :utc_datetime)
  end

  def changeset(space, attrs) do
    space
    |> cast(attrs, [:name, :slug, :description, :visibility, :kind])
    |> validate_required([:name])
    |> validate_length(:name, min: 2, max: 48)
    |> validate_length(:description, max: 600)
    |> validate_inclusion(:visibility, ~w(public private))
    |> validate_inclusion(:kind, ~w(community team))
    |> then(fn cs ->
      slug = get_field(cs, :slug)

      put_change(
        cs,
        :slug,
        Ooll.Slug.slugify(if slug in [nil, ""], do: get_field(cs, :name) || "", else: slug)
      )
    end)
    |> validate_format(:slug, ~r/^[a-z0-9][a-z0-9-]{1,48}$/)
    |> unique_constraint(:slug)
  end
end

defmodule Ooll.Spaces.SpaceMember do
  @moduledoc false
  use Ecto.Schema

  schema "space_members" do
    belongs_to :space, Ooll.Spaces.Space
    belongs_to :user, Ooll.Accounts.User
    field :role, :string, default: "member"
    field :status, :string, default: "active"
    field :last_read_at, :map, default: %{}
    timestamps(type: :utc_datetime)
  end
end

defmodule Ooll.Spaces.Channel do
  @moduledoc false
  use Ecto.Schema
  import Ecto.Changeset

  schema "channels" do
    belongs_to :space, Ooll.Spaces.Space
    field :name, :string
    field :topic, :string
    field :pinned, :string
    field :position, :integer, default: 0
    field :last_message_at, :utc_datetime
    field :unread, :integer, virtual: true, default: 0
    timestamps(type: :utc_datetime)
  end

  def changeset(channel, attrs) do
    channel
    |> cast(attrs, [:name, :topic, :pinned])
    |> validate_required([:name])
    |> update_change(:name, &Ooll.Slug.slugify/1)
    |> validate_format(:name, ~r/^[a-z0-9][a-z0-9-]{0,30}$/)
    |> unique_constraint([:space_id, :name])
  end
end

defmodule Ooll.Spaces.Message do
  @moduledoc false
  use Ecto.Schema

  schema "space_messages" do
    belongs_to :channel, Ooll.Spaces.Channel
    belongs_to :author, Ooll.Accounts.User
    field :body, :string, default: ""
    belongs_to :shared_input, Ooll.Inputs.Input
    field :hidden_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end
end
