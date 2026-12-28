defmodule Ooll.GitHub.ImportRun do
  @moduledoc "One admin-triggered import batch (manual, search or scheduled)."
  use Ecto.Schema
  import Ecto.Changeset

  schema "github_import_runs" do
    belongs_to :admin, Ooll.Accounts.User, foreign_key: :initiated_by_admin_id
    field :input_type, :string, default: "search"
    field :query, :map, default: %{}
    field :status, :string, default: "running"
    field :counters, :map, default: %{}
    field :started_at, :utc_datetime
    field :completed_at, :utc_datetime
    field :error_summary, :string

    timestamps(type: :utc_datetime)
  end

  def changeset(run, attrs) do
    run
    |> cast(attrs, [
      :initiated_by_admin_id,
      :input_type,
      :query,
      :status,
      :counters,
      :started_at,
      :completed_at,
      :error_summary
    ])
    |> validate_required([:input_type, :status])
  end
end
