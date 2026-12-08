defmodule Ooll.Notifications.Notification do
  @moduledoc false
  use Ecto.Schema

  schema "notifications" do
    belongs_to :user, Ooll.Accounts.User
    belongs_to :actor, Ooll.Accounts.User
    field :kind, :string
    field :data, :map, default: %{}
    field :url, :string
    field :read_at, :utc_datetime
    field :emailed_at, :utc_datetime
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
