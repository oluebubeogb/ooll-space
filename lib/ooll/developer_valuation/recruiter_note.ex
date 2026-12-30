defmodule Ooll.DeveloperValuation.RecruiterNote do
  @moduledoc "Private recruiter note about one developer. Visible only to its owner."
  use Ecto.Schema
  import Ecto.Changeset

  schema "recruiter_notes" do
    belongs_to :owner, Ooll.Accounts.User, foreign_key: :owner_user_id
    field :username, :string
    field :note, :string

    timestamps(type: :utc_datetime)
  end

  def changeset(note, attrs) do
    note
    |> cast(attrs, [:owner_user_id, :username, :note])
    |> validate_required([:owner_user_id, :username])
    |> validate_length(:note, max: 2000)
    |> unique_constraint([:owner_user_id, :username])
  end
end
