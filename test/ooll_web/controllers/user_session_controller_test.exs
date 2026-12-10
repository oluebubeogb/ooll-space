defmodule OollWeb.UserSessionControllerTest do
  use OollWeb.ConnCase, async: true

  import Ooll.AccountsFixtures
  alias Ooll.Accounts

  describe "POST /users/log-in (password)" do
    test "logs a confirmed user in", %{conn: conn} do
      user = user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/"

      html = conn |> get(~p"/") |> html_response(200)
      assert html =~ "@#{user.username}"
      assert html =~ ~p"/users/log-out"
    end

    test "sets the remember-me cookie", %{conn: conn} do
      user = user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "email" => user.email,
            "password" => valid_user_password(),
            "remember_me" => "true"
          }
        })

      assert conn.resp_cookies["_ooll_web_user_remember_me"]
    end

    test "honours the return-to path", %{conn: conn} do
      user = user_fixture()

      conn =
        conn
        |> init_test_session(user_return_to: "/foo/bar")
        |> post(~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/foo/bar"
    end

    test "rejects bad credentials without revealing whether the email exists", %{conn: conn} do
      user = user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => "wrong password!"}
        })

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "Invalid email or username, or password"

      assert redirected_to(conn) == ~p"/users/log-in"
      refute get_session(conn, :user_token)
    end

    test "an unconfirmed account must confirm first", %{conn: conn} do
      user = unconfirmed_user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      refute get_session(conn, :user_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Confirm your email first"
    end

    test "a banned user cannot log in", %{conn: conn} do
      user = user_fixture()
      {:ok, _} = Accounts.admin_update(user, %{banned_at: DateTime.utc_now(:second)})

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      refute get_session(conn, :user_token)
    end
  end

  describe "POST /users/log-in (email or username)" do
    test "logs in with the username", %{conn: conn} do
      user = user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.username, "password" => valid_user_password()}
        })

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/"
    end

    test "username lookup ignores case and surrounding spaces", %{conn: conn} do
      user = user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "email" => "  " <> String.upcase(user.username) <> " ",
            "password" => valid_user_password()
          }
        })

      assert get_session(conn, :user_token)
    end

    test "a wrong password with a valid username gives the same generic error", %{conn: conn} do
      user = user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.username, "password" => "wrong password!"}
        })

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "Invalid email or username, or password"

      refute get_session(conn, :user_token)
    end
  end

  describe "POST /users/log-in (magic link)" do
    test "logs a confirmed user in", %{conn: conn} do
      user = user_fixture()
      {token, _} = generate_user_magic_link_token(user)
      conn = post(conn, ~p"/users/log-in", %{"user" => %{"token" => token}})
      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/"
    end

    test "only confirms an unconfirmed password account (no session)", %{conn: conn} do
      user = unconfirmed_user_fixture()
      {token, _} = generate_user_magic_link_token(user)

      conn =
        post(conn, ~p"/users/log-in", %{"user" => %{"token" => token}, "_action" => "confirmed"})

      refute get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Email confirmed"
      assert Accounts.get_user!(user.id).confirmed_at
    end

    test "rejects an invalid link", %{conn: conn} do
      conn = post(conn, ~p"/users/log-in", %{"user" => %{"token" => "invalid"}})
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "invalid or it has expired"
      assert redirected_to(conn) == ~p"/users/log-in"
    end
  end

  describe "DELETE /users/log-out" do
    test "logs the user out", %{conn: conn} do
      conn = conn |> log_in_user(user_fixture()) |> delete(~p"/users/log-out")
      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :user_token)
    end
  end
end
