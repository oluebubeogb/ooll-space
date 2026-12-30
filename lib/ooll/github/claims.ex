defmodule Ooll.GitHub.Claims do
  @moduledoc """
  Secure profile claiming. A claim succeeds only when the fresh GitHub OAuth
  callback returns the exact numeric GitHub user ID stored on the profile,
  and the profile is still unclaimed and not suppressed.
  """
  import Ecto.Query
  alias Ooll.Repo
  alias Ooll.Accounts.{Identity, User}
  alias Ooll.GitHub.{ClaimAttempt, Profile}

  @ttl_minutes 10

  def start_claim(%Profile{} = profile, %User{} = user) do
    cond do
      profile.suppressed_at != nil ->
        {:error, :suppressed}

      profile.claimed_by_user_id != nil ->
        {:error, :already_claimed}

      true ->
        now = DateTime.utc_now(:second)

        attrs = %{
          github_profile_id: profile.id,
          ooll_user_id: user.id,
          provider: "github",
          status: "pending",
          expires_at: DateTime.add(now, @ttl_minutes * 60, :second)
        }

        %ClaimAttempt{}
        |> ClaimAttempt.changeset(attrs)
        |> Repo.insert()
    end
  end

  @doc "Removes pending claim attempts that passed their expiry time."
  def cleanup_expired do
    now = DateTime.utc_now(:second)

    Repo.delete_all(
      from a in ClaimAttempt,
        where: a.status == "pending" and a.expires_at < ^now
    )
  end

  def get_attempt(id) do
    case Integer.parse(to_string(id)) do
      {n, ""} -> Repo.get(ClaimAttempt, n)
      _ -> nil
    end
  end

  @doc """
  Completes a pending claim atomically. Returns `{:ok, profile}` or
  `{:error, reason}`. Two concurrent claims cannot both succeed because the
  profile row is locked and re-checked inside the transaction.
  """
  def complete_claim(%ClaimAttempt{} = attempt, %User{} = user, github_user_id) do
    now = DateTime.utc_now(:second)

    Repo.transaction(fn ->
      attempt =
        Repo.one(
          from a in ClaimAttempt,
            where: a.id == ^attempt.id,
            lock: "FOR UPDATE"
        )

      cond do
        attempt == nil ->
          Repo.rollback(:invalid_attempt)

        attempt.status != "pending" ->
          Repo.rollback(:invalid_attempt)

        attempt.ooll_user_id != user.id ->
          Repo.rollback(:invalid_attempt)

        DateTime.compare(attempt.expires_at, now) != :gt ->
          Repo.rollback(:expired)

        true ->
          claim_profile(attempt, user, github_user_id, now)
      end
    end)
  end

  defp claim_profile(attempt, user, github_user_id, now) do
    profile =
      Repo.one(
        from p in Profile,
          where: p.id == ^attempt.github_profile_id,
          lock: "FOR UPDATE"
      )

    uid = github_user_id |> to_string() |> String.trim()

    cond do
      profile == nil ->
        Repo.rollback(:not_found)

      profile.suppressed_at != nil ->
        Repo.rollback(:suppressed)

      profile.claimed_by_user_id != nil ->
        Repo.rollback(:already_claimed)

      github_user_id == nil or uid == "" or uid != to_string(profile.github_user_id) ->
        Repo.rollback(:mismatch)

      true ->
        linked = Repo.get_by(Identity, provider: "github", uid: uid)
        mine = Repo.get_by(Identity, provider: "github", user_id: user.id)

        cond do
          linked != nil and linked.user_id != user.id ->
            Repo.rollback(:linked_elsewhere)

          mine != nil and mine.uid != uid ->
            Repo.rollback(:account_has_other_github)

          true ->
            if linked == nil do
              %Identity{}
              |> Identity.changeset(%{
                provider: "github",
                uid: uid,
                user_id: user.id,
                data: %{"login" => profile.login, "avatar_url" => profile.avatar_url}
              })
              |> Repo.insert!()
            end

            profile =
              profile
              |> Ecto.Changeset.change(claimed_by_user_id: user.id, claimed_at: now)
              |> Repo.update!()

            attempt
            |> Ecto.Changeset.change(
              status: "consumed",
              consumed_at: now,
              verified_github_user_id: profile.github_user_id
            )
            |> Repo.update!()

            profile
        end
    end
  end
end
