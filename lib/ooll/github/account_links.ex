defmodule Ooll.GitHub.AccountLinks do
  @moduledoc """
  Links unclaimed GitHub-discovered profiles to Ooll accounts when the same
  person is clearly identified: an existing GitHub identity, a matching email,
  or a matching username. Ambiguous matches are reported to admins instead of
  being linked.
  """
  import Ecto.Query
  alias Ooll.Accounts.{Identity, User}
  alias Ooll.GitHub.{Discovery, Profile}
  alias Ooll.Repo

  @doc """
  Tries to link one profile to an Ooll user. Returns `{:link, profile, user, reason}`,
  `{:conflict, profile, user, reason}` or `:none`.
  """
  def reconcile(%Profile{} = profile, opts \\ []) do
    cond do
      profile.suppressed_at != nil ->
        :none

      profile.claimed_by_user_id != nil ->
        :none

      true ->
        uid = to_string(profile.github_user_id)
        email = opts[:email] || profile_email(profile)
        identity = Repo.get_by(Identity, provider: "github", uid: uid)

        cond do
          identity != nil ->
            case Repo.get(User, identity.user_id) do
              %User{} = user -> claim(profile, user, uid, "github identity")
              _ -> :none
            end

          (user = user_by_email(email)) != nil ->
            link_or_conflict(profile, user, uid, "email match")

          (user = user_by_username(profile.login)) != nil ->
            link_or_conflict(profile, user, uid, "username match")

          true ->
            :none
        end
    end
  end

  @doc """
  Called after a GitHub OAuth sign-in. Links the user's GitHub profile to their
  Ooll account, importing the profile when it is not stored yet. Best effort.
  """
  def link_on_sign_in(%User{} = user, uid, login, _email) when is_binary(uid) and uid != "" do
    wanted_id = to_int(uid)

    profile =
      Repo.get_by(Profile, github_user_id: wanted_id) ||
        profile_by_login(login) ||
        maybe_import(login)

    case profile do
      nil ->
        :ok

      %Profile{suppressed_at: suppressed} when suppressed != nil ->
        :ok

      %Profile{} = profile ->
        cond do
          profile.claimed_by_user_id not in [nil, user.id] ->
            conflict(
              profile,
              user,
              "github sign-in",
              "GitHub sign-in matched a profile claimed by another account"
            )

          to_string(profile.github_user_id) != to_string(uid) ->
            conflict(
              profile,
              user,
              "github sign-in",
              "GitHub sign-in ID does not match the stored profile"
            )

          true ->
            claim(profile, user, to_string(profile.github_user_id), "github sign-in")
        end
    end
  end

  def link_on_sign_in(_user, _uid, _login, _email), do: :ok

  # ---------------------------------------------------------------- helpers

  defp link_or_conflict(%Profile{} = profile, %User{} = user, uid, reason) do
    cond do
      user.banned_at != nil ->
        :none

      true ->
        other = Repo.get_by(Identity, provider: "github", uid: uid)
        mine = Repo.get_by(Identity, provider: "github", user_id: user.id)

        cond do
          other != nil and other.user_id != user.id ->
            conflict(profile, user, reason, "GitHub account is linked to another Ooll account")

          mine != nil and mine.uid != uid ->
            conflict(profile, user, reason, "Ooll account is linked to a different GitHub account")

          true ->
            claim(profile, user, uid, reason)
        end
    end
  end

  defp claim(%Profile{} = profile, %User{} = user, uid, reason) do
    if user.banned_at != nil do
      :none
    else
      mine = Repo.get_by(Identity, provider: "github", user_id: user.id)

      cond do
        mine != nil and mine.uid != uid ->
          conflict(profile, user, reason, "Ooll account is linked to a different GitHub account")

        true ->
          ensure_identity(user, uid, profile)
          now = DateTime.utc_now(:second)

          {count, _} =
            Repo.update_all(
              from(p in Profile,
                where:
                  p.id == ^profile.id and is_nil(p.claimed_by_user_id) and
                    is_nil(p.suppressed_at)
              ),
              set: [claimed_by_user_id: user.id, claimed_at: now, updated_at: now]
            )

          case count do
            1 ->
              updated = Repo.get!(Profile, profile.id)
              announce_link(updated, user, reason)
              {:link, updated, user, reason}

            _ ->
              :none
          end
      end
    end
  end

  defp ensure_identity(%User{} = user, uid, %Profile{} = profile) do
    case Repo.get_by(Identity, provider: "github", uid: uid) do
      nil ->
        case Repo.get_by(Identity, provider: "github", user_id: user.id) do
          nil ->
            %Identity{}
            |> Identity.changeset(%{
              provider: "github",
              uid: uid,
              user_id: user.id,
              data: %{"login" => profile.login, "avatar_url" => profile.avatar_url}
            })
            |> Repo.insert()
            |> case do
              {:ok, _} -> :ok
              {:error, _} -> :ok
            end

          _ ->
            :ok
        end

      _ ->
        :ok
    end
  end

  defp conflict(%Profile{} = profile, %User{} = user, reason, detail) do
    Ooll.Notifications.notify_admins_once("github_profile_conflict", %{
      "profile_id" => profile.id,
      "login" => profile.login,
      "username" => user.username,
      "reason" => reason,
      "message" =>
        "GitHub profile @#{profile.login} conflicts with Ooll account @#{user.username} (#{reason}). #{detail}.",
      "body" => "The profile was not linked. Review it in Developer discovery."
    })

    {:conflict, profile, user, reason}
  end

  defp announce_link(%Profile{} = profile, %User{} = user, reason) do
    Ooll.Notifications.notify_admins_once("github_profile_linked", %{
      "profile_id" => profile.id,
      "login" => profile.login,
      "username" => user.username,
      "reason" => reason,
      "message" =>
        "GitHub profile @#{profile.login} was auto-linked to Ooll account @#{user.username} (#{reason}).",
      "body" => "Open the profile in Developer discovery to review the link."
    })
  end

  defp user_by_email(email) when is_binary(email) do
    email = String.trim(email)

    if String.contains?(email, "@") do
      Repo.one(
        from u in User,
          where: u.email == ^email and is_nil(u.banned_at),
          limit: 1
      )
    end
  end

  defp user_by_email(_), do: nil

  defp user_by_username(login) when is_binary(login) do
    login = login |> String.trim() |> String.downcase()

    if login == "" do
      nil
    else
      Repo.one(
        from u in User,
          where: u.username == ^login and is_nil(u.banned_at),
          limit: 1
      )
    end
  end

  defp user_by_username(_), do: nil

  defp profile_by_login(login) when is_binary(login) and login != "",
    do: Repo.get_by(Profile, login: login)

  defp profile_by_login(_), do: nil

  defp maybe_import(login) when is_binary(login) and login != "" do
    if Discovery.enabled?() do
      try do
        case Discovery.import_url(login) do
          {:ok, profile} -> profile
          _ -> nil
        end
      rescue
        _ -> nil
      catch
        _, _ -> nil
      end
    end
  end

  defp maybe_import(_), do: nil

  defp profile_email(%Profile{profile_payload: payload}) when is_map(payload),
    do: payload["email"]

  defp profile_email(_), do: nil

  defp to_int(v) when is_integer(v), do: v

  defp to_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, _} -> n
      _ -> 0
    end
  end

  defp to_int(_), do: 0
end
