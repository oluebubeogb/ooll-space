defmodule Ooll.Workers.ValuationRefresh do
  @moduledoc """
  Daily: refreshes opted-in valuations that are at least 30 days old. The
  owner can turn refresh off. Entitlement and rate-limit checks still run
  inside DeveloperValuation.refresh/2.
  """
  use Oban.Worker, queue: :github

  import Ecto.Query

  alias Ooll.Repo
  alias Ooll.Accounts.User
  alias Ooll.DeveloperValuation
  alias Ooll.DeveloperValuation.{Entitlements, Valuation}

  @stale_days 30

  @impl true
  def perform(_job) do
    if Entitlements.enabled?() do
      cutoff = DateTime.add(DateTime.utc_now(:second), -@stale_days * 86_400, :second)

      user_ids =
        Repo.all(
          from v in Valuation,
            where: v.refresh_enabled == true and is_nil(v.hidden_at) and v.generated_at < ^cutoff,
            group_by: v.ooll_user_id,
            select: v.ooll_user_id,
            limit: 25
        )

      Enum.each(user_ids, fn user_id ->
        with %User{} = user <- Repo.get(User, user_id),
             {:ok, _valuation} <- DeveloperValuation.refresh(user) do
          :ok
        else
          _ -> :ok
        end
      end)
    end

    :ok
  end
end
