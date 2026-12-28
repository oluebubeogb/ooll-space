defmodule Ooll.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  schema "users" do
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :confirmed_at, :utc_datetime
    field :authenticated_at, :utc_datetime, virtual: true

    field :username, :string
    field :name, :string
    field :headline, :string
    field :bio, :string
    field :location, :string
    field :country, :string
    field :skills, {:array, :string}, default: []
    field :roles, {:array, :string}, default: []
    field :links, {:array, :map}, default: []
    field :avatar_key, :string
    field :avatar_color, :string
    field :verified, :boolean, default: false
    field :premium_until, :utc_datetime
    field :kind, :string, default: "person"
    field :is_admin, :boolean, default: false
    field :is_investor, :boolean, default: false
    field :phone, :string
    field :phone_confirmed_at, :utc_datetime
    field :banned_at, :utc_datetime
    field :inputs_count, :integer, default: 0
    field :threads_count, :integer, default: 0
    field :email_notifications, :boolean, default: true

    timestamps(type: :utc_datetime)
  end

  @doc """
  A user changeset for registering or changing the email.

  It requires the email to change otherwise an error is added.

  ## Options

    * `:validate_unique` - Set to false if you don't want to validate the
      uniqueness of the email, useful when displaying live validations.
      Defaults to `true`.
  """
  def email_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:email])
    |> validate_email(opts)
  end

  defp validate_email(changeset, opts) do
    changeset =
      changeset
      |> validate_required([:email])
      |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
        message: "must have the @ sign and no spaces"
      )
      |> validate_length(:email, max: 160)

    if Keyword.get(opts, :validate_unique, true) do
      changeset
      |> unsafe_validate_unique(:email, Ooll.Repo)
      |> unique_constraint(:email)
      |> validate_email_changed()
    else
      changeset
    end
  end

  defp validate_email_changed(changeset) do
    if get_field(changeset, :email) && get_change(changeset, :email) == nil do
      add_error(changeset, :email, "did not change")
    else
      changeset
    end
  end

  @reserved_usernames ~w(admin root api app www mail help support settings ooll space spaces about
    login logout register users user u p g s t me you new inputs input projects project genres genre
    discover trending saved messages dm dms notifications teams team search health uploads assets)

  @doc "Changeset used at sign-up: name, username, email and password."
  def registration_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:name, :username])
    |> validate_name()
    |> validate_username(opts)
    |> then(&email_changeset_no_change_check(&1, attrs, opts))
    |> password_changeset(attrs, opts)
    |> put_change(:avatar_color, random_avatar_color())
  end

  defp email_changeset_no_change_check(changeset, attrs, opts) do
    changeset
    |> cast(attrs, [:email])
    |> validate_required([:email])
    |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
      message: "must have the @ sign and no spaces"
    )
    |> validate_length(:email, max: 160)
    |> then(fn cs ->
      if Keyword.get(opts, :validate_unique, true),
        do: cs |> unsafe_validate_unique(:email, Ooll.Repo) |> unique_constraint(:email),
        else: cs
    end)
  end

  @doc "Profile fields a user can edit themselves."
  def profile_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [
      :name,
      :username,
      :headline,
      :bio,
      :location,
      :country,
      :skills,
      :roles,
      :links,
      :email_notifications
    ])
    |> normalize_list(:skills)
    |> normalize_list(:roles)
    |> validate_name()
    |> validate_username(opts)
    |> validate_length(:headline, max: 140)
    |> validate_length(:bio, max: 2000)
    |> validate_length(:location, max: 80)
    |> validate_format(:country, ~r/^[A-Z]{2}$/, message: "use a 2-letter country code")
  end

  def avatar_changeset(user, key), do: change(user, avatar_key: key)

  def admin_changeset(user, attrs) do
    cast(user, attrs, [:verified, :premium_until, :is_admin, :is_investor, :banned_at, :kind])
  end

  defp normalize_list(changeset, field) do
    case get_change(changeset, field) do
      nil ->
        changeset

      list ->
        list =
          list
          |> Enum.flat_map(&String.split(&1, ","))
          |> Enum.map(&String.trim/1)
          |> Enum.reject(&(&1 == ""))
          |> Enum.uniq()
          |> Enum.take(15)

        put_change(changeset, field, list)
    end
  end

  defp validate_name(changeset) do
    changeset
    |> validate_required([:name])
    |> validate_length(:name, min: 2, max: 60)
  end

  defp validate_username(changeset, opts) do
    changeset =
      changeset
      |> validate_required([:username])
      |> update_change(:username, &String.downcase/1)
      |> validate_format(:username, ~r/^[a-z0-9_]{3,24}$/,
        message: "3 to 24 lowercase letters, numbers or _"
      )
      |> validate_exclusion(:username, @reserved_usernames, message: "is reserved")

    if Keyword.get(opts, :validate_unique, true) do
      changeset
      |> unsafe_validate_unique(:username, Ooll.Repo)
      |> unique_constraint(:username)
    else
      changeset
    end
  end

  @avatar_colors ~w(c0 c1 c2 c3 c4 c5 c6 c7 c8 c9 c10 c11)
  def random_avatar_color, do: Enum.random(@avatar_colors)

  def display_name(%__MODULE__{name: name, username: u}) when name in [nil, ""], do: u
  def display_name(%__MODULE__{name: name}), do: name

  def initials(%__MODULE__{} = user) do
    user
    |> display_name()
    |> to_string()
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(2)
    |> Enum.map_join(&String.first/1)
    |> String.upcase()
  end

  @doc """
  A user changeset for changing the password.

  It is important to validate the length of the password, as long passwords may
  be very expensive to hash for certain algorithms.

  ## Options

    * `:hash_password` - Hashes the password so it can be stored securely
      in the database and ensures the password field is cleared to prevent
      leaks in the logs. If password hashing is not needed and clearing the
      password field is not desired (like when using this changeset for
      validations on a LiveView form), this option can be set to `false`.
      Defaults to `true`.
  """
  def password_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password(opts)
  end

  defp validate_password(changeset, opts) do
    changeset
    |> validate_required([:password])
    |> validate_length(:password, min: 12, max: 72)
    # Examples of additional password validation:
    # |> validate_format(:password, ~r/[a-z]/, message: "at least one lower case character")
    # |> validate_format(:password, ~r/[A-Z]/, message: "at least one upper case character")
    # |> validate_format(:password, ~r/[!?@#$%^&*_0-9]/, message: "at least one digit or punctuation character")
    |> maybe_hash_password(opts)
  end

  defp maybe_hash_password(changeset, opts) do
    hash_password? = Keyword.get(opts, :hash_password, true)
    password = get_change(changeset, :password)

    if hash_password? && password && changeset.valid? do
      changeset
      # If using Bcrypt, then further validate it is at most 72 bytes long
      |> validate_length(:password, max: 72, count: :bytes)
      # Hashing could be done with `Ecto.Changeset.prepare_changes/2`, but that
      # would keep the database transaction open longer and hurt performance.
      |> put_change(:hashed_password, Bcrypt.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  @doc """
  Confirms the account by setting `confirmed_at`.
  """
  def confirm_changeset(user) do
    now = DateTime.utc_now(:second)
    change(user, confirmed_at: now)
  end

  @doc """
  Verifies the password.

  If there is no user or the user doesn't have a password, we call
  `Bcrypt.no_user_verify/0` to avoid timing attacks.
  """
  def valid_password?(%Ooll.Accounts.User{hashed_password: hashed_password}, password)
      when is_binary(hashed_password) and byte_size(password) > 0 do
    Bcrypt.verify_pass(password, hashed_password)
  end

  def valid_password?(_, _) do
    Bcrypt.no_user_verify()
    false
  end
end
