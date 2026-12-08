defmodule Ooll.Feeds.Affinity do
  @moduledoc "How much a user frequents a project, genre or space. Decays over time."
  use Ecto.Schema

  @primary_key false
  schema "affinities" do
    field :user_id, :integer, primary_key: true
    field :subject_type, :string, primary_key: true
    field :subject_id, :integer, primary_key: true
    field :score, :float, default: 0.0
    field :updated_at, :utc_datetime
  end
end
