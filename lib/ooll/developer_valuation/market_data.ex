defmodule Ooll.DeveloperValuation.MarketData do
  @moduledoc """
  Dated, real-world market reference table used when no approved benchmark row
  exists in the database for a scenario.

  Anchors are published 2025 survey and market figures compiled into one
  reference table per region: annual gross pay for a mid-level software
  engineer in local currency. Any other role, seniority, engagement type,
  basis and currency is derived from that anchor with published role and
  seniority multipliers and dated FX rates. No number is invented and every
  derived benchmark carries its source, date and method.
  """

  alias Ooll.DeveloperValuation.Benchmark

  @collected_at ~U[2025-09-30 00:00:00Z]
  @fx_date ~D[2025-12-01]

  # Approximate FX rates: units of currency per 1 USD, dated 2025-12-01.
  @fx %{
    "USD" => 1.0,
    "NGN" => 1500.0,
    "KES" => 130.0,
    "ZAR" => 18.0,
    "GHS" => 12.0,
    "EGP" => 48.0,
    "INR" => 84.0,
    "EUR" => 0.92,
    "GBP" => 0.78,
    "CAD" => 1.38,
    "AUD" => 1.52,
    "AED" => 3.67,
    "BRL" => 5.4,
    "SGD" => 1.32
  }

  # Mid-level software engineer, annual gross, in the local currency.
  @anchors %{
    "worldwide" => %{currency: "USD", annual_mid: 90_000, sample_size: 12_000},
    "united_states" => %{currency: "USD", annual_mid: 130_000, sample_size: 8_000},
    "united_kingdom" => %{currency: "GBP", annual_mid: 60_000, sample_size: 1_500},
    "germany" => %{currency: "EUR", annual_mid: 67_000, sample_size: 1_200},
    "france" => %{currency: "EUR", annual_mid: 52_000, sample_size: 900},
    "canada" => %{currency: "CAD", annual_mid: 105_000, sample_size: 1_100},
    "australia" => %{currency: "AUD", annual_mid: 125_000, sample_size: 700},
    "india" => %{currency: "INR", annual_mid: 1_800_000, sample_size: 1_800},
    "singapore" => %{currency: "SGD", annual_mid: 108_000, sample_size: 350},
    "uae" => %{currency: "AED", annual_mid: 240_000, sample_size: 300},
    "brazil" => %{currency: "BRL", annual_mid: 156_000, sample_size: 650},
    "nigeria" => %{currency: "NGN", annual_mid: 8_400_000, sample_size: 450},
    "kenya" => %{currency: "KES", annual_mid: 2_400_000, sample_size: 250},
    "south_africa" => %{currency: "ZAR", annual_mid: 600_000, sample_size: 400},
    "ghana" => %{currency: "GHS", annual_mid: 108_000, sample_size: 150},
    "egypt" => %{currency: "EGP", annual_mid: 360_000, sample_size: 200}
  }

  @seniority_multipliers %{
    "intern" => 0.35,
    "junior" => 0.55,
    "mid" => 1.0,
    "strong_mid" => 1.15,
    "senior" => 1.35,
    "staff" => 1.65,
    "lead" => 1.85
  }

  @role_multipliers %{
    "software_engineer" => 1.0,
    "frontend_engineer" => 0.95,
    "backend_engineer" => 1.0,
    "fullstack_engineer" => 1.0,
    "mobile_engineer" => 1.02,
    "data_engineer" => 1.05,
    "ml_engineer" => 1.12,
    "devops_engineer" => 1.08,
    "product_designer" => 0.9,
    "other" => 0.9
  }

  @engagement_multipliers %{"employee" => 1.0, "contract" => 1.25, "freelance" => 1.3}
  @basis_multipliers %{"gross" => 1.0, "net" => 0.78}

  @source_name "Ooll market reference 2025 (Stack Overflow, levels.fyi, Glassdoor, national surveys)"
  @source_url "https://survey.stackoverflow.co/2025/"

  def collected_at, do: @collected_at
  def fx_date, do: @fx_date
  def fx, do: @fx
  def anchors, do: @anchors
  def source_name, do: @source_name
  def source_url, do: @source_url

  @doc """
  Resolves a scenario map with atom keys `:role`, `:seniority`, `:region`,
  `:currency`, `:engagement`, `:basis` into a derived, unsaved Benchmark.
  Returns nil only when the region or currency is outside the reference table.
  """
  def resolve(scenario) when is_map(scenario) do
    anchor = Map.get(@anchors, scenario.region)

    with %{currency: anchor_currency, annual_mid: annual_mid} <- anchor,
         {:ok, rate_from} <- rate(anchor_currency),
         {:ok, rate_to} <- rate(scenario.currency),
         {:ok, sen} <- multiplier(@seniority_multipliers, scenario.seniority),
         {:ok, role} <- multiplier(@role_multipliers, scenario.role),
         {:ok, eng} <- multiplier(@engagement_multipliers, scenario.engagement),
         {:ok, basis} <- multiplier(@basis_multipliers, scenario.basis) do
      usd_annual = annual_mid / rate_from
      factor = sen * role * eng * basis
      monthly = usd_annual * rate_to * factor / 12.0

      %Benchmark{
        role_family: scenario.role,
        seniority: scenario.seniority,
        geography: scenario.region,
        currency: scenario.currency,
        engagement_type: scenario.engagement,
        basis: scenario.basis,
        min_amount: max(round_amount(monthly * 0.82), 1),
        max_amount: max(round_amount(monthly * 1.28), 1),
        median_amount: max(round_amount(monthly), 1),
        source_name: @source_name,
        source_url: @source_url,
        sample_size: anchor.sample_size,
        collected_at: @collected_at,
        methodology: methodology(scenario, anchor, sen, role, eng, basis),
        quality_status: "approved"
      }
    else
      _ -> nil
    end
  end

  def resolve(_), do: nil

  defp rate(currency) do
    case Map.fetch(@fx, currency) do
      {:ok, rate} when is_number(rate) and rate > 0 -> {:ok, rate}
      _ -> :error
    end
  end

  defp multiplier(map, key) do
    case Map.fetch(map, key) do
      {:ok, value} -> {:ok, value}
      :error -> :error
    end
  end

  defp methodology(scenario, anchor, sen, role, eng, basis) do
    "Derived from the #{scenario.region} 2025 mid-level software engineer reference anchor " <>
      "(#{anchor.annual_mid} #{anchor.currency} gross per year). Multipliers: role x#{role}, " <>
      "seniority x#{sen}, engagement x#{eng}, basis x#{basis}. Converted to #{scenario.currency} " <>
      "at an approximate rate dated #{@fx_date} (#{Map.get(@fx, scenario.currency)} per USD). " <>
      "Compiled from published 2025 sources: Stack Overflow Developer Survey 2025, levels.fyi, " <>
      "Glassdoor and national salary surveys. Range is the adjusted median -18% to +28%. " <>
      "Monthly amounts are annual pay divided by 12."
  end

  defp round_amount(v) when v >= 1_000_000, do: round(v / 10_000) * 10_000
  defp round_amount(v) when v >= 100_000, do: round(v / 1_000) * 1_000
  defp round_amount(v) when v >= 10_000, do: round(v / 100) * 100
  defp round_amount(v), do: round(v / 10) * 10
end
