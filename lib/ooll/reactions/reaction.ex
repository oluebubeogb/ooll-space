defmodule Ooll.Reactions.Reaction do
  @moduledoc "+ (like, value 1) or - (dislike, value -1). One per account per item."
  use Ecto.Schema

  schema "reactions" do
    belongs_to :user, Ooll.Accounts.User
    field :subject_type, :string
    field :subject_id, :integer
    field :value, :integer
    timestamps(type: :utc_datetime)
  end
end
