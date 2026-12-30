defmodule Ooll.DeveloperValuation.Entitlements do
  @moduledoc """
  Server-side Free/Premium checks for Developer Valuation. An admin switch
  (`valuation_paywall_enabled`, off by default) controls the split. While the
  switch is off, every user gets the full Premium report. When it is on, a user
  is Premium only if `premium_until` on the user record is in the future.
  Frontend hiding is never the access control.
  """

  alias Ooll.GitHub.Settings

  @free_refresh_hours 24
  @premium_refresh_hours 1
  @paywall_key "valuation_paywall_enabled"

  def enabled?, do: Application.get_env(:ooll, :developer_valuation_enabled, true) != false

  @doc "True when the admin turned on the Free/Premium split."
  def paywall_enabled?, do: Settings.get(@paywall_key) == true

  @doc "Admin switch for the Free/Premium split. Off means everyone sees everything."
  def set_paywall(enabled?) when is_boolean(enabled?) do
    Settings.put(@paywall_key, enabled?)
  end

  def plan(%{premium_until: %DateTime{} = until}) do
    cond do
      not paywall_enabled?() -> :premium
      DateTime.compare(until, DateTime.utc_now(:second)) == :gt -> :premium
      true -> :free
    end
  end

  def plan(_), do: if(paywall_enabled?(), do: :free, else: :premium)

  def premium?(user), do: plan(user) == :premium

  def refresh_interval_hours(user) do
    if premium?(user), do: @premium_refresh_hours, else: @free_refresh_hours
  end

  def free_refresh_hours, do: @free_refresh_hours
  def premium_refresh_hours, do: @premium_refresh_hours
end
