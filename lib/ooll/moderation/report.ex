defmodule Ooll.Moderation.Report do
  @moduledoc false
  use Ecto.Schema
  import Ecto.Changeset

  @reasons ~w(spam abuse scam nsfw impersonation other)
  def reasons, do: @reasons

  schema "reports" do
    belongs_to :reporter, Ooll.Accounts.User
    field :subject_type, :string
    field :subject_id, :integer
    field :reason, :string
    field :details, :string
    field :status, :string, default: "open"
    belongs_to :resolved_by, Ooll.Accounts.User
    field :resolved_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end

  def changeset(report, attrs) do
    report
    |> cast(attrs, [:subject_type, :subject_id, :reason, :details])
    |> validate_required([:subject_type, :subject_id, :reason])
    |> validate_inclusion(:subject_type, ~w(project input comment user space message github_profile))
    |> validate_inclusion(:reason, @reasons)
    |> validate_length(:details, max: 1000)
  end
end
