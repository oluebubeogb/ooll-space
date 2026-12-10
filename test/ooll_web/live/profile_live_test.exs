defmodule OollWeb.ProfileLiveTest do
  use OollWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ecto.Query
  import Ooll.AccountsFixtures

  alias Ooll.Feeds.Affinity
  alias Ooll.Repo

  defp affinities(user_id) do
    Repo.all(
      from a in Affinity, where: a.user_id == ^user_id, select: {a.subject_type, a.subject_id}
    )
  end

  test "connected mount as a logged-in visitor viewing someone else's profile", %{conn: conn} do
    viewer = user_fixture()
    profile = user_fixture()

    {:ok, lv, _html} = conn |> log_in_user(viewer) |> live(~p"/u/#{profile.username}")
    assert render(lv) =~ profile.username
    assert {"user", profile.id} in affinities(viewer.id)
  end

  test "viewing your own profile does not record an affinity", %{conn: conn} do
    me = user_fixture()
    {:ok, lv, _html} = conn |> log_in_user(me) |> live(~p"/u/#{me.username}")
    assert render(lv) =~ me.username
    assert affinities(me.id) == []
  end

  test "anonymous visitors can open a profile (connected)", %{conn: conn} do
    profile = user_fixture()
    {:ok, lv, _html} = live(conn, ~p"/u/#{profile.username}")
    assert render(lv) =~ profile.username
  end
end
