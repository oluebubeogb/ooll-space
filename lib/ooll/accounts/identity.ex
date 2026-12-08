defmodule Ooll.Accounts.Identity do
  @moduledoc "An external sign-in identity (Google, GitHub) linked to a user."
  use Ecto.Schema
  import Ecto.Changeset

  schema "user_identities" do
    belongs_to :user, Ooll.Accounts.User
    field :provider, :string
    field :uid, :string
    field :data, :map, default: %{}
    timestamps(type: :utc_datetime)
  end

  def changeset(identity, attrs) do
    identity
    |> cast(attrs, [:provider, :uid, :data, :user_id])
    |> validate_required([:provider, :uid, :user_id])
    |> unique_constraint([:provider, :uid])
  end
end
