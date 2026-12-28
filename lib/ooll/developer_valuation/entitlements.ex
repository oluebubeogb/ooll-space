defmodule Ooll.DeveloperValuation.Entitlements do
  @moduledoc """
  Server-side Free/Premium checks for Developer Valuation. Premium reads the
  `premium_until` field on the existing user record. A future timestamp means
  Premium; nil or a past timestamp means Free. Frontend hiding is never the
  access control.
  """

  @free_refresh_hours 24
  @premium_refresh_hours 1

  def enabled?, do: Application.get_env(:ooll, :developer_valuation_enabled, true) != false

  def plan(%{premium_until: %DateTime{} = until}) do
    if DateTime.compare(until, DateTime.utc_now(:second)) == :gt, do: :premium, else: :free
  end

  def plan(_), do: :free

  def premium?(user), do: plan(user) == :premium

  def refresh_interval_hours(user) do
    if premium?(user), do: @premium_refresh_hours, else: @free_refresh_hours
  end

  def free_refresh_hours, do: @free_refresh_hours
  def premium_refresh_hours, do: @premium_refresh_hours
end
