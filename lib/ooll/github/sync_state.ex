defmodule Ooll.GitHub.SyncState do
  @moduledoc "Cursor, ETag and last error for one GitHub API endpoint."
  use Ecto.Schema
  import Ecto.Changeset

  schema "github_sync_states" do
    field :entity_type, :string
    field :entity_id, :integer
    field :endpoint, :string
    field :cursor, :string
    field :etag, :string
    field :last_success_at, :utc_datetime
    field :last_error_at, :utc_datetime
    field :error_code, :string

    timestamps(type: :utc_datetime)
  end

  def changeset(state, attrs) do
    state
    |> cast(attrs, [
      :entity_type,
      :entity_id,
      :endpoint,
      :cursor,
      :etag,
      :last_success_at,
      :last_error_at,
      :error_code
    ])
    |> validate_required([:entity_type, :entity_id, :endpoint])
    |> unique_constraint([:entity_type, :entity_id, :endpoint],
      name: :github_sync_states_unique
    )
  end
end
