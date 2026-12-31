defmodule Ooll.Accounts do
  @moduledoc """
  The Accounts context.
  """

  import Ecto.Query, warn: false
  alias Ooll.Repo

  alias Ooll.Accounts.{User, UserToken, UserNotifier}

  ## Database getters

  @doc """
  Gets a user by email.

  ## Examples

      iex> get_user_by_email("foo@example.com")
      %User{}

      iex> get_user_by_email("unknown@example.com")
      nil

  """
  def get_user_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: email)
  end

  @doc """
  Finds a user by email or username. An identifier containing "@" is treated as
  an email, anything else as a username. Both columns are citext, so the match
  ignores case (usernames are also stored lowercased).
  """
  def get_user_by_login(identifier) when is_binary(identifier) do
    identifier = String.trim(identifier)

    if String.contains?(identifier, "@") do
      Repo.get_by(User, email: identifier)
    else
      Repo.get_by(User, username: identifier)
    end
  end

  @doc "Like get_user_by_email_and_password/2, but accepts an email or a username."
  def get_user_by_login_and_password(identifier, password)
      when is_binary(identifier) and is_binary(password) do
    user = get_user_by_login(identifier)
    if User.valid_password?(user, password) and is_nil(user.banned_at), do: user
  end

  @doc """
  Gets a user by email and password.

  ## Examples

      iex> get_user_by_email_and_password("foo@example.com", "correct_password")
      %User{}

      iex> get_user_by_email_and_password("foo@example.com", "invalid_password")
      nil

  """
  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = Repo.get_by(User, email: email)
    if User.valid_password?(user, password) and is_nil(user.banned_at), do: user
  end

  @doc "Signs a user out everywhere (used when banning)."
  def delete_all_tokens(%User{id: uid}) do
    Repo.delete_all(from t in UserToken, where: t.user_id == ^uid)
    :ok
  end

  @doc """
  Gets a single user.

  Raises `Ecto.NoResultsError` if the User does not exist.

  ## Examples

      iex> get_user!(123)
      %User{}

      iex> get_user!(456)
      ** (Ecto.NoResultsError)

  """
  def get_user!(id), do: Repo.get!(User, id)

  ## User registration

  @doc """
  Registers a user.

  ## Examples

      iex> register_user(%{field: value})
      {:ok, %User{}}

      iex> register_user(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def register_user(attrs) do
    %User{}
    |> User.registration_changeset(attrs)
    |> Repo.insert()
    |> tap(fn
      {:ok, user} -> maybe_promote_super_admin(user)
      _ -> :ok
    end)
  end

  def change_user_registration(user \\ %User{}, attrs \\ %{}, opts \\ []) do
    User.registration_changeset(user, attrs, Keyword.put(opts, :hash_password, false))
  end

  @doc "The account whose email equals SUPER_ADMIN_EMAIL becomes admin automatically."
  def maybe_promote_super_admin(%User{email: email} = user) do
    case Application.get_env(:ooll, :app)[:super_admin_email] do
      admin when is_binary(admin) and admin != "" ->
        if String.downcase(admin) == String.downcase(email) and not user.is_admin,
          do: promote_admin(email),
          else: {:ok, user}

      _ ->
        {:ok, user}
    end
  end

  def promote_admin(email) do
    case get_user_by_email(email) do
      nil -> {:error, :not_found}
      user -> user |> User.admin_changeset(%{is_admin: true, verified: true}) |> Repo.update()
    end
  end

  ## Profiles

  def get_user_by_username(username) when is_binary(username) do
    Repo.one(
      from u in User, where: u.username == ^String.downcase(username) and is_nil(u.banned_at)
    )
  end

  def change_profile(user, attrs \\ %{}),
    do: User.profile_changeset(user, attrs, validate_unique: false)

  def update_profile(user, attrs) do
    user |> User.profile_changeset(attrs) |> Repo.update()
  end

  def update_avatar(user, key) do
    old = user.avatar_key

    with {:ok, u} <- user |> User.avatar_changeset(key) |> Repo.update() do
      Ooll.Media.delete(old)
      {:ok, u}
    end
  end

  @doc """
  Downloads an avatar image from a provider URL (for example GitHub) and stores
  it with the normal avatar variants. Best effort: it returns `{:ok, user}`
  unchanged when the user already has an avatar, or on any download or image
  error, so sign-in never fails because of the avatar.
  """
  def import_remote_avatar(user, url)

  def import_remote_avatar(%User{avatar_key: key} = user, _url)
      when is_binary(key) and key != "",
      do: {:ok, user}

  def import_remote_avatar(%User{} = user, url) when is_binary(url) and url != "" do
    try do
      with true <- String.starts_with?(url, "https://"),
           {:ok, %Req.Response{status: 200} = resp} <-
             Req.get(url, receive_timeout: 5000, retry: false),
           content_type <- content_type(resp),
           {:ok, ext} <- image_ext(content_type),
           body when is_binary(body) and byte_size(body) > 0 and byte_size(body) <= 2_000_000 <-
             resp.body do
        path =
          Path.join(
            System.tmp_dir!(),
            "oauth-avatar-" <>
              Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false) <> ext
          )

        File.write!(path, body)

        try do
          case Ooll.Media.store(path, :avatar) do
            {:ok, %{key: key}} -> update_avatar(user, key)
            _ -> {:ok, user}
          end
        after
          File.rm(path)
        end
      else
        _ -> {:ok, user}
      end
    rescue
      _ -> {:ok, user}
    catch
      _, _ -> {:ok, user}
    end
  end

  def import_remote_avatar(%User{} = user, _url), do: {:ok, user}

  defp content_type(%Req.Response{} = resp) do
    case Req.Response.get_header(resp, "content-type") do
      [type | _] -> type |> String.split(";") |> hd() |> String.trim() |> String.downcase()
      _ -> ""
    end
  end

  defp image_ext("image/jpeg"), do: {:ok, ".jpg"}
  defp image_ext("image/jpg"), do: {:ok, ".jpg"}
  defp image_ext("image/png"), do: {:ok, ".png"}
  defp image_ext("image/webp"), do: {:ok, ".webp"}
  defp image_ext("image/gif"), do: {:ok, ".gif"}
  defp image_ext(_), do: :error

  def search_users(term, limit \\ 6) do
    like = "%#{String.replace(term, ~r/[%_\\]/, "")}%"

    Repo.all(
      from u in User,
        where: is_nil(u.banned_at) and (ilike(u.name, ^like) or ilike(u.username, ^like)),
        order_by: [desc: u.verified, desc: u.inputs_count],
        limit: ^limit
    )
  end

  ## Admin

  def list_users(term \\ nil, offset \\ 0, limit \\ 50) do
    q = from u in User, order_by: [desc: u.inserted_at], offset: ^offset, limit: ^limit

    q =
      if term in [nil, ""] do
        q
      else
        like = "%#{String.replace(term, ~r/[%_\\]/, "")}%"
        where(q, [u], ilike(u.name, ^like) or ilike(u.username, ^like) or ilike(u.email, ^like))
      end

    Repo.all(q)
  end

  def admin_update(user, attrs), do: user |> User.admin_changeset(attrs) |> Repo.update()

  ## OAuth (Google / GitHub)

  alias Ooll.Accounts.Identity

  @doc """
  Finds the user linked to an OAuth identity, links by verified email, or
  creates a new confirmed account.
  """
  def login_with_oauth(provider, %{"sub" => uid} = info) do
    email = info["email"]

    case Repo.get_by(Identity, provider: provider, uid: to_string(uid)) |> Repo.preload(:user) do
      %Identity{user: %User{} = user} ->
        {:ok, user}

      nil when is_binary(email) ->
        user =
          case get_user_by_email(email) do
            nil -> create_oauth_user(info)
            user -> {:ok, user}
          end

        with {:ok, user} <- user,
             {:ok, _} <-
               %Identity{}
               |> Identity.changeset(%{
                 provider: provider,
                 uid: to_string(uid),
                 user_id: user.id,
                 data: Map.take(info, ["name", "picture", "preferred_username"])
               })
               |> Repo.insert() do
          {:ok, user}
        end

      nil ->
        {:error, :email_required}
    end
  end

  defp create_oauth_user(info) do
    base =
      (info["preferred_username"] || info["email"] |> String.split("@") |> hd())
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9_]/, "")
      |> String.slice(0, 18)
      |> then(&if(String.length(&1) < 3, do: "user" <> &1, else: &1))

    username = unique_username(base)

    %User{confirmed_at: DateTime.utc_now(:second), avatar_color: User.random_avatar_color()}
    |> Ecto.Changeset.change(
      email: info["email"],
      name: info["name"] || username,
      username: username
    )
    |> Ecto.Changeset.unique_constraint(:email)
    |> Ecto.Changeset.unique_constraint(:username)
    |> Repo.insert()
    |> tap(fn
      {:ok, u} -> maybe_promote_super_admin(u)
      _ -> :ok
    end)
  end

  defp unique_username(base, n \\ 0) do
    candidate = if n == 0, do: base, else: "#{base}#{n}"

    if Repo.exists?(from u in User, where: u.username == ^candidate),
      do: unique_username(base, n + 1),
      else: candidate
  end

  ## Settings

  @doc """
  Checks whether the user is in sudo mode.

  The user is in sudo mode when the last authentication was done no further
  than 20 minutes ago. The limit can be given as second argument in minutes.
  """
  def sudo_mode?(user, minutes \\ -20)

  def sudo_mode?(%User{authenticated_at: ts}, minutes) when is_struct(ts, DateTime) do
    DateTime.after?(ts, DateTime.utc_now() |> DateTime.add(minutes, :minute))
  end

  def sudo_mode?(_user, _minutes), do: false

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user email.

  See `Ooll.Accounts.User.email_changeset/3` for a list of supported options.

  ## Examples

      iex> change_user_email(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_email(user, attrs \\ %{}, opts \\ []) do
    User.email_changeset(user, attrs, opts)
  end

  @doc """
  Updates the user email using the given token.

  If the token matches, the user email is updated and the token is deleted.
  """
  def update_user_email(user, token) do
    context = "change:#{user.email}"

    Repo.transact(fn ->
      with {:ok, query} <- UserToken.verify_change_email_token_query(token, context),
           %UserToken{sent_to: email} <- Repo.one(query),
           {:ok, user} <- Repo.update(User.email_changeset(user, %{email: email})),
           {_count, _result} <-
             Repo.delete_all(from(UserToken, where: [user_id: ^user.id, context: ^context])) do
        {:ok, user}
      else
        _ -> {:error, :transaction_aborted}
      end
    end)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user password.

  See `Ooll.Accounts.User.password_changeset/3` for a list of supported options.

  ## Examples

      iex> change_user_password(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_password(user, attrs \\ %{}, opts \\ []) do
    User.password_changeset(user, attrs, opts)
  end

  @doc """
  Updates the user password.

  Returns a tuple with the updated user, as well as a list of expired tokens.

  ## Examples

      iex> update_user_password(user, %{password: ...})
      {:ok, {%User{}, [...]}}

      iex> update_user_password(user, %{password: "too short"})
      {:error, %Ecto.Changeset{}}

  """
  def update_user_password(user, attrs) do
    user
    |> User.password_changeset(attrs)
    |> update_user_and_delete_all_tokens()
  end

  ## Session

  @doc """
  Generates a session token.
  """
  def generate_user_session_token(user) do
    {token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token)
    token
  end

  @doc """
  Gets the user with the given signed token.

  If the token is valid `{user, token_inserted_at}` is returned, otherwise `nil` is returned.
  """
  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)

    case Repo.one(query) do
      {%User{banned_at: b}, _} when not is_nil(b) -> nil
      other -> other
    end
  end

  @doc """
  Gets the user with the given magic link token.
  """
  def get_user_by_magic_link_token(token) do
    with {:ok, query} <- UserToken.verify_magic_link_token_query(token),
         {user, _token} <- Repo.one(query) do
      user
    else
      _ -> nil
    end
  end

  @doc """
  Logs the user in by magic link.

  There are three cases to consider:

  1. The user has already confirmed their email. They are logged in
     and the magic link is expired.

  2. The user has not confirmed their email and no password is set.
     In this case, the user gets confirmed, logged in, and all tokens -
     including session ones - are expired. In theory, no other tokens
     exist but we delete all of them for best security practices.

  3. The user has not confirmed their email but a password is set.
     This cannot happen in the default implementation but may be the
     source of security pitfalls. See the "Mixing magic link and password registration" section of
     `mix help phx.gen.auth`.
  """
  def login_user_by_magic_link(token) do
    {:ok, query} = UserToken.verify_magic_link_token_query(token)

    case Repo.one(query) do
      # Accounts registered with a password: the link only confirms the email.
      # We don't log the visitor in, so a password chosen by someone else can't
      # be used for session fixation; they log in with the password afterwards.
      {%User{confirmed_at: nil, hashed_password: hash} = user, _token} when not is_nil(hash) ->
        {:ok, {user, _}} = user |> User.confirm_changeset() |> update_user_and_delete_all_tokens()
        {:confirmed_only, user}

      {%User{confirmed_at: nil} = user, _token} ->
        user
        |> User.confirm_changeset()
        |> update_user_and_delete_all_tokens()

      {user, token} ->
        Repo.delete!(token)
        {:ok, {user, []}}

      nil ->
        {:error, :not_found}
    end
  end

  @doc ~S"""
  Delivers the update email instructions to the given user.

  ## Examples

      iex> deliver_user_update_email_instructions(user, current_email, &url(~p"/users/settings/confirm-email/#{&1}"))
      {:ok, %{to: ..., body: ...}}

  """
  def deliver_user_update_email_instructions(%User{} = user, current_email, update_email_url_fun)
      when is_function(update_email_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "change:#{current_email}")

    Repo.insert!(user_token)
    UserNotifier.deliver_update_email_instructions(user, update_email_url_fun.(encoded_token))
  end

  @doc """
  Delivers the magic link login instructions to the given user.
  """
  def deliver_login_instructions(%User{} = user, magic_link_url_fun)
      when is_function(magic_link_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "login")
    Repo.insert!(user_token)
    UserNotifier.deliver_login_instructions(user, magic_link_url_fun.(encoded_token))
  end

  @doc """
  Deletes the signed token with the given context.
  """
  def delete_user_session_token(token) do
    Repo.delete_all(from(UserToken, where: [token: ^token, context: "session"]))
    :ok
  end

  ## Token helper

  defp update_user_and_delete_all_tokens(changeset) do
    Repo.transact(fn ->
      with {:ok, user} <- Repo.update(changeset) do
        tokens_to_expire = Repo.all_by(UserToken, user_id: user.id)

        Repo.delete_all(from(t in UserToken, where: t.id in ^Enum.map(tokens_to_expire, & &1.id)))

        {:ok, {user, tokens_to_expire}}
      end
    end)
  end
end
