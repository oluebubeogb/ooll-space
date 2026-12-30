defmodule Ooll.DeveloperValuation.SalaryExpectation do
  @moduledoc """
  Optional salary expectation supplied by a claimed developer. It may gently
  move the bounds of the evidence-based range (at most 10% of the benchmark
  band) but never replaces the benchmark. It is private unless the developer
  makes it public.
  """
  use Ecto.Schema
  import Ecto.Changeset
  import Ecto.Query

  schema "developer_salary_expectations" do
    belongs_to :user, Ooll.Accounts.User
    field :amount, :integer
    field :currency, :string, default: "NGN"
    field :period, :string, default: "monthly"
    field :employment_type, :string, default: "employee"
    field :work_arrangement, :string, default: "any"
    field :location_preference, :string
    field :negotiable, :boolean, default: false
    field :is_public, :boolean, default: false

    timestamps(type: :utc_datetime)
  end

  def currencies, do: ~w(USD NGN KES ZAR GHS EGP INR EUR GBP CAD AUD AED BRL SGD)
  def periods, do: ~w(monthly annual)
  def employment_types, do: ~w(employee contract freelance)
  def arrangements, do: ~w(any remote hybrid onsite)

  def for_user(user_id) when is_integer(user_id) do
    Ooll.Repo.one(from e in __MODULE__, where: e.user_id == ^user_id, limit: 1)
  end

  def for_user(_), do: nil

  def changeset(expectation, attrs) do
    expectation
    |> cast(attrs, [
      :user_id,
      :amount,
      :currency,
      :period,
      :employment_type,
      :work_arrangement,
      :location_preference,
      :negotiable,
      :is_public
    ])
    |> validate_required([:user_id, :amount, :currency, :period, :employment_type, :work_arrangement])
    |> validate_number(:amount, greater_than: 0, less_than: 100_000_000_000)
    |> validate_inclusion(:currency, currencies())
    |> validate_inclusion(:period, periods())
    |> validate_inclusion(:employment_type, employment_types())
    |> validate_inclusion(:work_arrangement, arrangements())
    |> validate_length(:location_preference, max: 120)
    |> unique_constraint(:user_id)
  end
end
