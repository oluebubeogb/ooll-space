defmodule Ooll.Investors.WatchlistItem do
  @moduledoc "An investor's saved project with a private note."
  use Ecto.Schema

  schema "watchlist_items" do
    belongs_to :user, Ooll.Accounts.User
    belongs_to :project, Ooll.Projects.Project
    field :note, :string
    timestamps(type: :utc_datetime)
  end
end
