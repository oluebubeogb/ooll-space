defmodule Ooll.DeveloperValuation.Benchmark do
  @moduledoc "A dated, sourced market compensation benchmark for one cohort."
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(approved pending rejected)
  @bases ~w(gross net)
  @engagements ~w(employee contract freelance)

  schema "market_benchmarks" do
    field :role_family, :string
    field :seniority, :string
    field :geography, :string
    field :currency, :string
    field :engagement_type, :string, default: "employee"
    field :basis, :string, default: "gross"
    field :min_amount, :integer
    field :max_amount, :integer
    field :median_amount, :integer
    field :source_name, :string
    field :source_url, :string
    field :sample_size, :integer
    field :collected_at, :utc_datetime
    field :methodology, :string
    field :quality_status, :string, default: "pending"

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def bases, do: @bases
  def engagements, do: @engagements

  def changeset(benchmark, attrs) do
    benchmark
    |> cast(attrs, [
      :role_family,
      :seniority,
      :geography,
      :currency,
      :engagement_type,
      :basis,
      :min_amount,
      :max_amount,
      :median_amount,
      :source_name,
      :source_url,
      :sample_size,
      :collected_at,
      :methodology,
      :quality_status
    ])
    |> validate_required([
      :role_family,
      :seniority,
      :geography,
      :currency,
      :engagement_type,
      :basis,
      :source_name,
      :collected_at
    ])
    |> validate_inclusion(:quality_status, @statuses)
    |> validate_inclusion(:basis, @bases)
    |> validate_inclusion(:engagement_type, @engagements)
    |> validate_length(:currency, is: 3)
    |> validate_length(:source_name, max: 200)
    |> validate_length(:methodology, max: 2000)
    |> validate_number(:min_amount, greater_than_or_equal_to: 0)
    |> validate_number(:max_amount, greater_than_or_equal_to: 0)
    |> validate_number(:median_amount, greater_than_or_equal_to: 0)
    |> validate_number(:sample_size, greater_than_or_equal_to: 0)
    |> validate_range()
  end

  defp validate_range(changeset) do
    min = get_field(changeset, :min_amount)
    max = get_field(changeset, :max_amount)
    median = get_field(changeset, :median_amount)

    changeset =
      if is_integer(min) and is_integer(max) and max < min do
        add_error(changeset, :max_amount, "must be greater than or equal to the minimum")
      else
        changeset
      end

    if is_integer(min) and is_integer(max) and is_integer(median) and
         (median < min or median > max) do
      add_error(changeset, :median_amount, "must sit inside the range")
    else
      changeset
    end
  end
end
