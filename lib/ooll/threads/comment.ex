defmodule Ooll.Threads.Comment do
  @moduledoc "A comment in an input's endless thread. Nested through parent_id / root_id."
  use Ecto.Schema
  import Ecto.Changeset

  schema "comments" do
    belongs_to :input, Ooll.Inputs.Input
    belongs_to :author, Ooll.Accounts.User
    belongs_to :parent, __MODULE__
    belongs_to :root, __MODULE__
    field :depth, :integer, default: 0
    field :body, :string
    field :likes_count, :integer, default: 0
    field :dislikes_count, :integer, default: 0
    field :replies_count, :integer, default: 0
    field :hidden_at, :utc_datetime
    field :replies, :any, virtual: true, default: []
    field :my_reaction, :integer, virtual: true
    timestamps(type: :utc_datetime)
  end

  def changeset(comment, attrs) do
    comment
    |> cast(attrs, [:body])
    |> update_change(:body, &String.trim/1)
    |> validate_required([:body])
    |> validate_length(:body, max: 5000)
  end
end
