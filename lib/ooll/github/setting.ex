defmodule Ooll.GitHub.Setting do
  @moduledoc "One admin-tunable GitHub discovery setting (key/value store)."
  use Ecto.Schema
  import Ecto.Changeset

  schema "github_settings" do
    field :key, :string
    field :value, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(setting, attrs) do
    setting
    |> cast(attrs, [:key, :value])
    |> validate_required([:key, :value])
    |> unique_constraint(:key)
  end
end
