defmodule Ooll.DeveloperValuation.Featured do
  @moduledoc """
  Admin-picked developers that show in the featured list on the public
  Valuation page. Only public (non-suppressed) GitHub profiles can be featured.
  """
  use Ecto.Schema
  import Ecto.Changeset
  import Ecto.Query

  alias Ooll.Accounts
  alias Ooll.DeveloperValuation.Valuation
  alias Ooll.GitHub
  alias Ooll.GitHub.{Discovery, Profile}
  alias Ooll.Repo

  schema "featured_valuations" do
    field :rank, :integer, default: 0
    field :note, :string

    belongs_to :profile, Profile, foreign_key: :github_profile_id
    belongs_to :added_by, Accounts.User, foreign_key: :added_by_user_id

    timestamps(type: :utc_datetime)
  end

  def changeset(featured, attrs) do
    featured
    |> cast(attrs, [:rank, :note])
    |> validate_length(:note, max: 140)
  end

  @doc "Featured developers, lowest rank first. Suppressed profiles are skipped."
  def list do
    Repo.all(
      from f in __MODULE__,
        join: p in assoc(f, :profile),
        where: is_nil(p.suppressed_at),
        order_by: [asc: f.rank, asc: f.id],
        preload: [profile: [:claimed_by]]
    )
  end

  def featured?(profile_id) when is_integer(profile_id) do
    Repo.exists?(from f in __MODULE__, where: f.github_profile_id == ^profile_id)
  end

  def featured?(_), do: false

  @doc """
  Adds or updates a featured developer by GitHub login or profile URL.
  An unknown login is imported first when discovery is on.
  """
  def feature(login, attrs \\ %{}, added_by \\ nil) do
    with {:ok, profile} <- find_or_import(login) do
      existing = Repo.get_by(__MODULE__, github_profile_id: profile.id)

      record =
        existing ||
          %__MODULE__{
            github_profile_id: profile.id,
            added_by_user_id: added_by && added_by.id
          }

      changeset =
        changeset(record, %{
          rank: attrs["rank"] || attrs[:rank] || 0,
          note: String.trim(to_string(attrs["note"] || attrs[:note] || ""))
        })

      case Repo.insert_or_update(changeset) do
        {:ok, featured} -> {:ok, Repo.preload(featured, profile: [:claimed_by])}
        {:error, cs} -> {:error, cs}
      end
    end
  end

  def remove(id) when is_integer(id) do
    Repo.delete_all(from f in __MODULE__, where: f.id == ^id)
  end

  def remove(_), do: {0, nil}

  @doc "The latest visible valuation snapshot stored for a profile, if any."
  def latest_valuation(%Profile{id: id}) when is_integer(id) do
    Repo.one(
      from v in Valuation,
        where: v.github_profile_id == ^id and is_nil(v.hidden_at),
        order_by: [desc: v.generated_at, desc: v.id],
        limit: 1
    )
  end

  def latest_valuation(_), do: nil

  defp find_or_import(login) do
    case GitHub.URL.parse(to_string(login)) do
      {:ok, %{type: :profile, login: login}} ->
        case stored_profile(login) do
          %Profile{} = profile -> {:ok, profile}
          nil -> import_profile(login)
        end

      _ ->
        {:error, :invalid_login}
    end
  end

  defp stored_profile(login) do
    Repo.one(
      from p in Profile,
        where: ilike(p.login, ^login) and is_nil(p.suppressed_at),
        order_by: [desc: p.id],
        limit: 1
    )
  end

  defp import_profile(login) do
    if Discovery.enabled?() do
      try do
        case Discovery.import_url(login) do
          {:ok, %Profile{} = profile} -> {:ok, profile}
          _ -> {:error, :import_failed}
        end
      rescue
        _ -> {:error, :import_failed}
      catch
        _, _ -> {:error, :import_failed}
      end
    else
      {:error, :not_found}
    end
  end
end
