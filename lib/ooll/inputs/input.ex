defmodule Ooll.Inputs.Input do
  @moduledoc """
  An input: a full post linked to a project. Lives at ooll.space/<short_id>.
  Owner, contributors and any community member can post inputs to a project.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @kinds ~w(update milestone release fix design field-test feedback question idea)
  def kinds, do: @kinds

  schema "inputs" do
    field :short_id, :string
    belongs_to :project, Ooll.Projects.Project
    belongs_to :author, Ooll.Accounts.User
    field :author_role, :string, default: "community"
    field :title, :string
    field :body, :string, default: ""
    field :kind, :string, default: "update"
    field :version_tag, :string
    field :changes, {:array, :map}, default: []
    field :likes_count, :integer, default: 0
    field :dislikes_count, :integer, default: 0
    field :comments_count, :integer, default: 0
    field :hot, :float, default: 0.0
    field :hidden_at, :utc_datetime
    field :changes_text, :string, virtual: true
    field :saved, :boolean, virtual: true, default: false
    field :my_reaction, :integer, virtual: true
    has_many :images, Ooll.Inputs.InputImage, preload_order: [asc: :position]
    timestamps(type: :utc_datetime)
  end

  def changeset(input, attrs) do
    input
    |> cast(attrs, [:title, :body, :kind, :version_tag, :changes_text, :project_id])
    |> validate_required([:title, :project_id])
    |> validate_length(:title, min: 2, max: 120)
    |> validate_length(:body, max: 20_000)
    |> validate_inclusion(:kind, @kinds)
    |> validate_format(:version_tag, ~r/^[\w.\-]{1,16}$/, message: "like v0.6")
    |> parse_changes()
  end

  @doc """
  Turns lines like "+ added x" / "- removed y" into change rows.
  Lines without a sign are treated as additions.
  """
  def parse_changes(changeset) do
    case get_change(changeset, :changes_text) do
      nil ->
        changeset

      text ->
        rows =
          text
          |> String.split(~r/\R/, trim: true)
          |> Enum.map(&String.trim/1)
          |> Enum.reject(&(&1 == ""))
          |> Enum.take(12)
          |> Enum.map(fn
            "-" <> rest -> %{"sign" => "-", "text" => String.trim(rest) |> String.slice(0, 140)}
            "+" <> rest -> %{"sign" => "+", "text" => String.trim(rest) |> String.slice(0, 140)}
            line -> %{"sign" => "+", "text" => String.slice(line, 0, 140)}
          end)
          |> Enum.reject(&(&1["text"] == ""))

        put_change(changeset, :changes, rows)
    end
  end
end

defmodule Ooll.Inputs.InputImage do
  @moduledoc "An image attached to an input. `key` points at stored WebP variants."
  use Ecto.Schema

  schema "input_images" do
    belongs_to :input, Ooll.Inputs.Input
    field :key, :string
    field :width, :integer
    field :height, :integer
    field :alt, :string
    field :position, :integer, default: 0
    timestamps(type: :utc_datetime, updated_at: false)
  end
end

defmodule Ooll.Inputs.Bookmark do
  @moduledoc false
  use Ecto.Schema

  schema "bookmarks" do
    belongs_to :user, Ooll.Accounts.User
    belongs_to :input, Ooll.Inputs.Input
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
