defmodule OollWeb.PagesLiveTest do
  use OollWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ooll.AccountsFixtures
  import Ooll.DomainFixtures
  alias Ooll.{Repo, Spaces}

  setup do
    owner = user_fixture()
    project = project_fixture(owner, %{title: "FITTapp", pitch: "Fitness for Nigerian gyms"})

    input =
      input_fixture(owner, project, %{
        "title" => "Water reminders are live",
        "changes_text" => "+ reminders\n- email wall"
      })

    %{owner: owner, project: project, input: input}
  end

  describe "feed" do
    test "anonymous visitors see trending items", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/")
      assert html =~ "Water reminders are live"
    end

    test "tabs render", %{conn: conn} do
      for path <- [
            ~p"/trending",
            ~p"/latest",
            ~p"/genres",
            ~p"/discover",
            ~p"/spaces",
            ~p"/search?q=water"
          ] do
        assert {:ok, _lv, _html} = live(conn, path)
      end
    end
  end

  describe "short links" do
    test "ooll.space/<id> opens the input linked to its project", %{conn: conn, input: i} do
      {:ok, _lv, html} = live(conn, "/#{i.short_id}")
      assert html =~ "Water reminders are live"
      assert html =~ "FITTapp"
      assert html =~ "reminders"
    end

    test "unknown ids are a 404", %{conn: conn} do
      assert_error_sent 404, fn -> get(conn, "/zz99zz99") end
    end

    test "OG meta describes the input", %{conn: conn, input: i} do
      html = conn |> get("/#{i.short_id}") |> html_response(200)
      assert html =~ ~s(property="og:title" content="Water reminders are live)
      assert html =~ "twitter:card"
    end
  end

  describe "reactions from the page" do
    test "anonymous react sends you to log in", %{conn: conn, input: i} do
      {:ok, lv, _} = live(conn, "/#{i.short_id}")

      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               render_click(lv, "react", %{"type" => "input", "id" => "#{i.id}", "v" => "1"})
    end

    test "logged-in + then - is exclusive", %{conn: conn, input: i} do
      viewer = user_fixture()
      {:ok, lv, _} = conn |> log_in_user(viewer) |> live("/#{i.short_id}")
      render_click(lv, "react", %{"type" => "input", "id" => "#{i.id}", "v" => "1"})
      render_click(lv, "react", %{"type" => "input", "id" => "#{i.id}", "v" => "-1"})
      i = Repo.reload!(i)
      assert {i.likes_count, i.dislikes_count} == {0, 1}
    end
  end

  describe "threads" do
    test "a logged-in user can add to the thread", %{conn: conn, input: i} do
      viewer = user_fixture()
      {:ok, lv, _} = conn |> log_in_user(viewer) |> live("/#{i.short_id}")
      lv |> form("#thread-composer", %{"body" => "Does it work offline?"}) |> render_submit()
      assert render(lv) =~ "Does it work offline?"
      assert Repo.reload!(i).comments_count == 1
    end

    test "deep comments get a continue-this-thread page", %{conn: conn, owner: o, input: i} do
      c =
        Enum.reduce(1..7, nil, fn n, parent ->
          comment_fixture(o, i, parent && parent.id, "level #{n}")
        end)

      {:ok, _lv, html} = live(conn, "/#{i.short_id}")
      assert html =~ "Continue this thread"
      {:ok, _lv, html} = live(conn, "/#{i.short_id}/c/#{c.parent_id}")
      assert html =~ "level 7"
    end
  end

  describe "project page" do
    test "shows the project and lets members post an input", %{conn: conn, owner: o, project: p} do
      {:ok, lv, html} = conn |> log_in_user(o) |> live(~p"/p/#{p.slug}")
      assert html =~ "FITTapp"

      lv |> element("#composer-form") |> render_change(%{"input" => %{"title" => "Day 2"}})

      lv
      |> form("#composer-form", input: %{title: "Day 2: rep counter", body: "Bigger tap targets"})
      |> render_submit()

      assert render(lv) =~ "Day 2: rep counter"
    end

    test "external links open in a new tab safely", %{conn: conn, owner: o} do
      p =
        project_fixture(o, %{
          links_text: "https://github.com/ooll/fittapp",
          description: "See [site](https://example.org)"
        })

      html = conn |> get(~p"/p/#{p.slug}") |> html_response(200)

      links = Regex.scan(~r/<a ([^>]*href="https?:\/\/(?!localhost)[^"]*"[^>]*)>/, html)
      assert length(links) >= 2

      for [_, attrs] <- links do
        assert attrs =~ ~s(target="_blank"), attrs
        assert attrs =~ "noopener", attrs
      end
    end
  end

  describe "access control" do
    test "admin is for admins", %{conn: conn} do
      assert {:error, {:redirect, _}} = conn |> log_in_user(user_fixture()) |> live(~p"/admin")
    end

    test "private spaces hide their messages from strangers", %{conn: conn, owner: o} do
      {:ok, space} = Spaces.create_space(o, %{name: "Harth Team", visibility: "private"})
      {:ok, _lv, html} = conn |> log_in_user(user_fixture()) |> live(~p"/s/#{space.slug}")
      assert html =~ "private" or html =~ "Request"
      refute html =~ "chat-input"
    end

    test "messages require login", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/messages")
    end
  end
end
