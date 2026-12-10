defmodule OollWeb.AuthLiveTest do
  use OollWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ooll.AccountsFixtures
  alias Ooll.Accounts

  describe "registration" do
    test "renders the form", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/register")
      assert html =~ "Join ooll.space"
      assert html =~ "Username"
    end

    test "creates an unconfirmed account and asks to confirm", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")
      email = unique_user_email()

      {:ok, _lv, html} =
        lv
        |> form("#registration_form",
          user: %{
            name: "Ada Obi",
            username: "adaobi",
            email: email,
            password: valid_user_password()
          }
        )
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "We sent a confirmation link"
      user = Accounts.get_user_by_email(email)
      assert user.username == "adaobi"
      refute user.confirmed_at
    end

    test "shows validation errors", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      html =
        lv
        |> form("#registration_form", user: %{email: "bad", password: "short"})
        |> render_change()

      assert html =~ "must have the @ sign and no spaces"
    end

    test "redirects when already logged in", %{conn: conn} do
      assert {:error, {:redirect, _}} =
               conn |> log_in_user(user_fixture()) |> live(~p"/users/register")
    end
  end

  describe "login" do
    test "renders password and magic link forms", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/log-in")
      assert html =~ "login_form_password"
      assert html =~ "login_form_magic"
    end

    test "magic link request never discloses whether an email exists", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      {:ok, _lv, html} =
        lv
        |> form("#login_form_magic", user: %{email: "nobody@example.com"})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "If your email is registered"
    end

    test "login form accepts an email or a username", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/log-in")
      assert html =~ "Email or username"
      refute html =~ ~s(type="email")
    end

    test "magic link request accepts a username and emails that user", %{conn: conn} do
      user = user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      {:ok, _lv, html} =
        lv
        |> form("#login_form_magic", user: %{email: String.upcase(user.username)})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "If your email is registered"
      assert_received {:email, email}
      assert [{_, to}] = email.to
      assert to == user.email
    end
  end

  describe "confirmation page" do
    test "renders for a valid token and rejects an invalid one", %{conn: conn} do
      user = unconfirmed_user_fixture()
      {token, _} = generate_user_magic_link_token(user)
      {:ok, _lv, html} = live(conn, ~p"/users/log-in/#{token}")
      assert html =~ "confirmation_form"

      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               live(build_conn(), ~p"/users/log-in/not-a-token")
    end
  end

  describe "settings" do
    setup :register_and_log_in_user

    test "saves the profile", %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings")

      html =
        lv
        |> form("#profile_form", profile: %{headline: "Building a clinic queue app"})
        |> render_submit()

      assert html =~ "Profile saved"
      assert Accounts.get_user!(user.id).headline == "Building a clinic queue app"
    end

    test "email change needs a recent login", %{conn: conn} do
      {:ok, lv, _} = live(conn, ~p"/users/settings")

      html =
        lv
        |> form("#email_form", user: %{email: unique_user_email()})
        |> render_submit()

      assert html =~ "A link to confirm your email change" or html =~ "Log in again"
    end

    test "requires login", %{} do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} =
               live(build_conn(), ~p"/users/settings")
    end
  end
end
