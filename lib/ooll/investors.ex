defmodule Ooll.Investors do
  @moduledoc "Investor watchlist with private notes."
  import Ecto.Query
  alias Ooll.Repo
  alias Ooll.Investors.WatchlistItem

  def watching_ids(nil), do: MapSet.new()

  def watching_ids(user_id) do
    Repo.all(from w in WatchlistItem, where: w.user_id == ^user_id, select: w.project_id)
    |> MapSet.new()
  end

  def toggle(user_id, project_id) do
    case Repo.get_by(WatchlistItem, user_id: user_id, project_id: project_id) do
      nil ->
        Repo.insert!(%WatchlistItem{user_id: user_id, project_id: project_id})
        true

      w ->
        Repo.delete!(w)
        false
    end
  end

  def list(user_id) do
    Repo.all(
      from w in WatchlistItem,
        where: w.user_id == ^user_id,
        order_by: [desc: w.updated_at],
        preload: [project: [:owner]]
    )
  end

  def save_note(user_id, project_id, note) do
    item =
      Repo.get_by(WatchlistItem, user_id: user_id, project_id: project_id) ||
        %WatchlistItem{user_id: user_id, project_id: project_id}

    item
    |> Ecto.Changeset.change(note: String.slice(note || "", 0, 4000))
    |> Repo.insert_or_update()
  end
end
