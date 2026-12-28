defmodule Ooll.GitHubDiscoveryTest do
  use Ooll.DataCase, async: false

  import Ooll.AccountsFixtures

  alias Ooll.GitHub.{Activity, Claims, Discovery, Publishing, Settings, URL}

  defmodule StubClient do
    def get_user("octocat"), do: {:ok, user()}
    def get_user("mona"), do: {:ok, user2()}
    def get_user(_), do: {:error, :not_found}

    def get_repo("octocat", "hello-world"), do: {:ok, %{"id" => 10}}
    def get_repo(_, _), do: {:error, :not_found}

    def list_user_repos("octocat"), do: {:ok, [repo()]}
    def list_user_repos("mona"), do: {:ok, [repo2()]}
    def list_user_repos(_), do: {:ok, []}

    def search_repos(_query, _opts \\ []) do
      {:ok, %{"total_count" => 2, "items" => [repo(), repo2()]}}
    end

    def list_contributors(owner, repo, _opts \\ [])

    def list_contributors("octocat", "hello-world", _opts) do
      {:ok,
       [
         %{"id" => 583_231, "login" => "octocat", "type" => "User", "contributions" => 40},
         %{"id" => 2, "login" => "mona", "type" => "User", "contributions" => 3}
       ]}
    end

    def list_contributors(_, _, _), do: {:ok, []}

    def list_releases(owner, repo, _opts \\ [])

    def list_releases("octocat", "hello-world", _opts) do
      at = DateTime.utc_now(:second) |> DateTime.add(-3600, :second) |> DateTime.to_iso8601()

      {:ok,
       [
         %{
           "id" => 9001,
           "tag_name" => "v1.0.0",
           "name" => "First release",
           "body" => "Notes <script>alert(1)</script>",
           "draft" => false,
           "prerelease" => false,
           "html_url" => "https://github.com/octocat/hello-world/releases/tag/v1.0.0",
           "published_at" => at
         }
       ], %{etag: "etag-releases"}}
    end

    def list_releases(_, _, _), do: {:ok, [], %{}}

    def list_commits(owner, repo, _opts \\ [])

    def list_commits("octocat", "hello-world", _opts) do
      at1 = DateTime.utc_now(:second) |> DateTime.add(-1800, :second) |> DateTime.to_iso8601()
      at2 = DateTime.utc_now(:second) |> DateTime.add(-2400, :second) |> DateTime.to_iso8601()

      {:ok,
       [
         %{
           "sha" => "aaa111",
           "author" => %{"login" => "octocat", "type" => "User"},
           "commit" => %{"message" => "Add feature\n\nDetails", "author" => %{"date" => at1}}
         },
         %{
           "sha" => "bbb222",
           "author" => %{"login" => "octocat", "type" => "User"},
           "commit" => %{"message" => "Merge pull request #2", "author" => %{"date" => at2}}
         },
         %{
           "sha" => "ccc333",
           "author" => %{"login" => "dependabot[bot]", "type" => "Bot"},
           "commit" => %{"message" => "Bump deps", "author" => %{"date" => at2}}
         }
       ], %{etag: "etag-commits"}}
    end

    def list_commits(_, _, _), do: {:ok, [], %{}}

    def list_org_members(org, _opts \\ [])
    def list_org_members("acme", _opts), do: {:ok, [%{"id" => 583_231, "login" => "octocat"}]}
    def list_org_members(_, _), do: {:ok, []}

    def get_authenticated_user(_token), do: {:error, :no_token}

    def user2 do
      %{
        "id" => 2,
        "login" => "mona",
        "name" => "Mona Lisa",
        "avatar_url" => "https://avatars.githubusercontent.com/u/2",
        "html_url" => "https://github.com/mona",
        "public_repos" => 2
      }
    end

    def repo2 do
      %{
        "id" => 777,
        "name" => "octo-app",
        "full_name" => "mona/octo-app",
        "description" => "App",
        "html_url" => "https://github.com/mona/octo-app",
        "language" => "Elixir",
        "topics" => ["elixir", "phoenix"],
        "stargazers_count" => 9,
        "forks_count" => 0,
        "fork" => false,
        "archived" => false,
        "pushed_at" => "2026-01-02T10:00:00Z",
        "default_branch" => "main",
        "created_at" => "2020-01-01T00:00:00Z",
        "owner" => %{"id" => 2}
      }
    end

    def user do
      %{
        "id" => 583_231,
        "login" => Application.get_env(:ooll, :github_stub_login, "octocat"),
        "name" => "The Octocat",
        "bio" => "GitHub mascot",
        "avatar_url" => "https://avatars.githubusercontent.com/u/583231",
        "html_url" => "https://github.com/octocat",
        "location" => "San Francisco",
        "public_repos" => 8
      }
    end

    def repo do
      %{
        "id" => 129_626_6,
        "name" => "hello-world",
        "full_name" => "octocat/hello-world",
        "description" => "My first repository",
        "html_url" => "https://github.com/octocat/hello-world",
        "language" => "Elixir",
        "topics" => ["elixir"],
        "stargazers_count" => 4,
        "forks_count" => 1,
        "fork" => false,
        "archived" => false,
        "pushed_at" => "2026-01-02T10:00:00Z",
        "default_branch" => "main",
        "created_at" => "2020-01-01T00:00:00Z",
        "owner" => %{"id" => 583_231}
      }
    end
  end

  defmodule OrgStub do
    def get_user("acme"), do: {:ok, Application.get_env(:ooll, :github_org_stub)}
    def get_user("octocat"), do: {:ok, Ooll.GitHubDiscoveryTest.StubClient.user()}
    def get_user(_), do: {:error, :not_found}
    def get_repo(_, _), do: {:error, :not_found}

    def list_user_repos("octocat"),
      do: {:ok, [Ooll.GitHubDiscoveryTest.StubClient.repo()]}

    def list_user_repos(_), do: {:ok, []}

    def list_org_members(org, opts \\ [])
    def list_org_members("acme", _opts), do: {:ok, [%{"id" => 583_231, "login" => "octocat"}]}
    def list_org_members(_, _), do: {:ok, []}
  end

  setup do
    previous = Application.get_env(:ooll, :github_client)
    Application.put_env(:ooll, :github_client, StubClient)

    on_exit(fn ->
      Application.delete_env(:ooll, :github_stub_login)

      if previous,
        do: Application.put_env(:ooll, :github_client, previous),
        else: Application.delete_env(:ooll, :github_client)
    end)

    :ok
  end

  describe "URL.parse/1" do
    test "accepts profile URLs and usernames" do
      assert {:ok, %{type: :profile, login: "octocat"}} = URL.parse("https://github.com/octocat")
      assert {:ok, %{type: :profile, login: "octocat"}} = URL.parse("octocat")
    end

    test "accepts repository URLs" do
      assert {:ok, %{type: :repository, owner: "octocat", repo: "hello-world"}} =
               URL.parse("https://github.com/octocat/hello-world")

      assert {:ok, %{type: :repository, repo: "hello-world"}} =
               URL.parse("https://github.com/octocat/hello-world.git")
    end

    test "rejects lookalike hosts and malformed input" do
      assert {:error, :unsupported_host} = URL.parse("https://github.com.evil.example/octocat")
      assert {:error, :empty} = URL.parse("   ")
      assert {:error, :invalid_input} = URL.parse("bad user!")
      assert {:error, :unsupported_url} = URL.parse("https://github.com/octocat/hello-world/tree/main")
    end
  end

  describe "import" do
    test "imports one unclaimed profile and is idempotent" do
      assert {:ok, first} = Discovery.import_url("https://github.com/octocat")
      assert first.github_user_id == 583_231
      assert first.claimed_by_user_id == nil

      assert {:ok, second} = Discovery.import_url("octocat")
      assert second.id == first.id
      assert Repo.aggregate(Ooll.GitHub.Profile, :count) == 1
      assert Repo.aggregate(Ooll.GitHub.Repository, :count) == 1
      assert length(Repo.preload(second, :repositories).repositories) == 1
    end

    test "keeps the same profile after a username change with the same numeric ID" do
      assert {:ok, profile} = Discovery.import_url("octocat")
      Application.put_env(:ooll, :github_stub_login, "octocat-renamed")

      assert {:ok, updated} = Discovery.import_url("octocat")
      assert updated.id == profile.id
      assert updated.login == "octocat-renamed"
      assert Repo.aggregate(Ooll.GitHub.Profile, :count) == 1
    end

    test "suppression blocks future imports and hides the public profile" do
      {:ok, profile} = Discovery.import_url("octocat")
      {:ok, _} = Discovery.suppress(profile)

      assert {:error, :suppressed} = Discovery.import_url("octocat")
      assert Discovery.get_public_profile("octocat") == nil
    end
  end

  describe "claiming" do
    test "only an exact numeric GitHub ID claims the profile" do
      {:ok, profile} = Discovery.import_url("octocat")
      user = user_fixture()
      {:ok, attempt} = Claims.start_claim(profile, user)

      assert {:error, :mismatch} = Claims.complete_claim(attempt, user, 999_999)

      assert {:ok, claimed} = Claims.complete_claim(attempt, user, 583_231)
      assert claimed.claimed_by_user_id == user.id
      assert claimed.claimed_at != nil

      assert {:error, :already_claimed} = Claims.start_claim(claimed, user)
    end

    test "a GitHub identity linked to another Ooll account blocks the claim" do
      {:ok, profile} = Discovery.import_url("octocat")
      other = user_fixture()
      user = user_fixture()

      Repo.insert!(%Ooll.Accounts.Identity{
        user_id: other.id,
        provider: "github",
        uid: "583231",
        data: %{}
      })

      {:ok, attempt} = Claims.start_claim(profile, user)
      assert {:error, :linked_elsewhere} = Claims.complete_claim(attempt, user, 583_231)
    end

    test "claiming does not verify the GitHub account" do
      {:ok, profile} = Discovery.import_url("octocat")
      user = user_fixture()
      {:ok, attempt} = Claims.start_claim(profile, user)
      {:ok, claimed} = Claims.complete_claim(attempt, user, 583_231)

      refute claimed.claimed_by_user_id == nil
      refute user.verified
    end

    test "cleanup removes expired pending claim attempts" do
      {:ok, profile} = Discovery.import_url("octocat")
      user = user_fixture()
      {:ok, attempt} = Claims.start_claim(profile, user)

      attempt
      |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -60, :second))
      |> Repo.update!()

      Claims.cleanup_expired()
      assert Repo.get(Ooll.GitHub.ClaimAttempt, attempt.id) == nil
    end
  end

  describe "search discovery" do
    test "builds a repository search query from filters" do
      q =
        Discovery.search_query(%{
          "q" => "api",
          "language" => "Elixir",
          "topic" => "phoenix",
          "min_stars" => "50",
          "pushed_after" => "2026-01-01"
        })

      assert q =~ "language:Elixir"
      assert q =~ "topic:phoenix"
      assert q =~ "stars:>=50"
      assert q =~ "pushed:>2026-01-01"
      assert q =~ "fork:false"
      refute Discovery.search_query(%{"pushed_after" => "not-a-date"}) =~ "pushed:"
    end

    test "deduplicates owners and contributors by GitHub numeric ID" do
      assert {:ok, result} = Discovery.search_candidates(%{"language" => "Elixir"})
      ids = Enum.map(result.candidates, & &1.github_user_id)
      assert Enum.sort(ids) == [2, 583_231]
      assert result.explanation =~ "repository-derived"
      assert result.query =~ "language:Elixir"
    end

    test "bulk import queues only new candidates and records a run" do
      {:ok, _} = Discovery.import_url("octocat")
      {:ok, result} = Discovery.search_candidates(%{})

      assert {:ok, run} = Discovery.bulk_import(result.candidates, nil, limit: 10, filters: %{"q" => "api"})
      assert run.counters["queued"] == 1
      assert run.counters["skipped_duplicate"] == 1
      assert run.status == "completed"
    end

    test "bulk import respects the per-run limit" do
      {:ok, result} = Discovery.search_candidates(%{})
      assert {:ok, run} = Discovery.bulk_import(result.candidates, nil, limit: 1)
      assert run.counters["queued"] == 1
    end

    test "suppressed identities are flagged and cannot be imported" do
      {:ok, profile} = Discovery.import_url("octocat")
      {:ok, _} = Discovery.suppress(profile)

      {:ok, result} = Discovery.search_candidates(%{})
      octocat = Enum.find(result.candidates, &(&1.github_user_id == 583_231))
      assert octocat.suppressed?

      assert {:ok, run} = Discovery.bulk_import([octocat], nil, limit: 5)
      assert run.counters["queued"] == 0
    end
  end

  describe "organisation import" do
    test "organisation URLs queue their public members as unclaimed profiles" do
      org = %{
        "id" => 444,
        "login" => "acme",
        "type" => "Organization",
        "name" => "Acme",
        "avatar_url" => nil,
        "html_url" => "https://github.com/acme",
        "public_repos" => 3
      }

      Application.put_env(:ooll, :github_org_stub, org)
      Application.put_env(:ooll, :github_client, OrgStub)

      on_exit(fn -> Application.delete_env(:ooll, :github_org_stub) end)

      assert {:ok, preview} = Discovery.preview("https://github.com/acme")
      assert preview.organization?

      assert {:ok, %{organization: "acme", imported: 1}} = Discovery.import_url("acme")
      profile = Discovery.get_profile_by_github_id(583_231)
      assert profile.discovered_via == "org:acme"
    end
  end

  describe "activity and publishing" do
    test "syncs releases and aggregated commits once, ignoring old and noisy events" do
      {:ok, profile} = Discovery.import_url("octocat")

      assert {:ok, %{events: n}} = Activity.sync_profile(profile.id)
      assert n == 2

      events = Repo.all(Ooll.GitHub.Activity)
      types = events |> Enum.map(& &1.event_type) |> Enum.sort()
      assert types == ["new_repository", "pushed", "release"]

      release = Enum.find(events, &(&1.event_type == "release"))
      assert release.publish_status == "published"
      assert release.title =~ "v1.0.0"
      refute release.body =~ "<script>"

      old = Enum.find(events, &(&1.event_type == "new_repository"))
      assert old.publish_status == "ignored"
      assert old.ignored_reason == "too_old"

      pushed = Enum.find(events, &(&1.event_type == "pushed"))
      assert pushed.publish_status == "published"
      assert pushed.payload["count"] == 1
      assert pushed.payload["messages"] == ["Add feature Details"]
      assert pushed.external_event_id =~ "commits:"

      # A second sync must not create duplicates.
      assert {:ok, _} = Activity.sync_profile(profile.id)
      assert Repo.aggregate(Ooll.GitHub.Activity, :count) == 3
    end

    test "published activity appears in the feed as an automated entry" do
      {:ok, profile} = Discovery.import_url("octocat")
      {:ok, _} = Activity.sync_profile(profile.id)

      {items, _cursor} = Ooll.Feeds.page(:new)
      assert Enum.any?(items, &(&1.type == "activity"))

      hydrated = Ooll.Feeds.hydrate(Enum.filter(items, &(&1.type == "activity")))
      assert [{:activity, a}] = hydrated
      assert a.profile.login == "octocat"
      assert a.title =~ "v1.0.0"
    end

    test "the claimed owner can turn automated posts off and on" do
      {:ok, profile} = Discovery.import_url("octocat")
      {:ok, _} = Activity.sync_profile(profile.id)
      repo = Repo.get_by!(Ooll.GitHub.Repository, github_repo_id: 129_626_6)

      user = user_fixture()
      {:ok, attempt} = Claims.start_claim(profile, user)
      {:ok, profile} = Claims.complete_claim(attempt, user, 583_231)

      assert {:ok, off} = Discovery.set_automation(profile, false)
      refute off.automation_enabled

      attrs = %{
        external_event_id: "release:9999",
        event_type: "release",
        source_url: "https://github.com/octocat/hello-world/releases/tag/v2.0.0",
        source_created_at: DateTime.utc_now(:second),
        payload: %{"tag_name" => "v2.0.0", "excerpt" => "", "repo" => repo.full_name, "repo_url" => repo.html_url}
      }

      assert :ignored = Activity.record_event(profile, repo, attrs)
      event = Repo.get_by!(Ooll.GitHub.Activity, external_event_id: "release:9999")
      assert event.publish_status == "ignored"
      assert event.ignored_reason == "automation_off"

      assert {:ok, on} = Discovery.set_automation(off, true)
      assert on.automation_enabled
    end

    test "suppressing a repository blocks publishing and can be undone" do
      {:ok, profile} = Discovery.import_url("octocat")
      repo = Repo.get_by!(Ooll.GitHub.Repository, github_repo_id: 129_626_6)

      assert :ok = Discovery.suppress_repository(repo)
      assert Discovery.repository_suppressed?(repo)

      attrs = %{
        external_event_id: "release:6666",
        event_type: "release",
        source_url: "https://github.com/octocat/hello-world/releases/tag/v6.0.0",
        source_created_at: DateTime.utc_now(:second),
        payload: %{
          "tag_name" => "v6.0.0",
          "excerpt" => "",
          "repo" => repo.full_name,
          "repo_url" => repo.html_url
        }
      }

      assert :ignored = Activity.record_event(profile, repo, attrs)
      event = Repo.get_by!(Ooll.GitHub.Activity, external_event_id: "release:6666")
      assert event.ignored_reason == "repository_suppressed"

      assert :ok = Discovery.unsuppress_repository(repo)
      refute Discovery.repository_suppressed?(repo)
      assert {:ok, %{published: 1}} = Publishing.sweep()
    end

    test "daily caps turn extra events into ignored entries" do
      {:ok, _} = Settings.put("posts_per_profile_per_day", 0)
      {:ok, profile} = Discovery.import_url("octocat")
      repo = Repo.get_by!(Ooll.GitHub.Repository, github_repo_id: 129_626_6)

      attrs = %{
        external_event_id: "release:8888",
        event_type: "release",
        source_url: "https://github.com/octocat/hello-world/releases/tag/v3.0.0",
        source_created_at: DateTime.utc_now(:second),
        payload: %{"tag_name" => "v3.0.0", "excerpt" => "", "repo" => repo.full_name, "repo_url" => repo.html_url}
      }

      assert :ignored = Activity.record_event(profile, repo, attrs)
      event = Repo.get_by!(Ooll.GitHub.Activity, external_event_id: "release:8888")
      assert event.ignored_reason == "profile_daily_cap"
    end

    test "a disabled publish switch keeps events pending until it is on" do
      {:ok, _} = Settings.put("auto_publish_enabled", false)
      {:ok, profile} = Discovery.import_url("octocat")
      repo = Repo.get_by!(Ooll.GitHub.Repository, github_repo_id: 129_626_6)

      attrs = %{
        external_event_id: "release:7777",
        event_type: "release",
        source_url: "https://github.com/octocat/hello-world/releases/tag/v4.0.0",
        source_created_at: DateTime.utc_now(:second),
        payload: %{"tag_name" => "v4.0.0", "excerpt" => "", "repo" => repo.full_name, "repo_url" => repo.html_url}
      }

      assert :pending = Activity.record_event(profile, repo, attrs)
      {:ok, _} = Settings.put("auto_publish_enabled", true)
      assert {:ok, %{published: 1}} = Publishing.sweep()
    end

    test "blocked profiles hide published activity in the feed" do
      {:ok, profile} = Discovery.import_url("octocat")
      {:ok, _} = Activity.sync_profile(profile.id)
      {:ok, _} = Discovery.suppress(profile)

      {items, _} = Ooll.Feeds.page(:new)
      refute Enum.any?(items, &(&1.type == "activity"))
    end

    test "reports about GitHub-discovered profiles are accepted" do
      {:ok, profile} = Discovery.import_url("octocat")
      user = user_fixture()

      assert {:ok, report} =
               Ooll.Moderation.report(user, %{
                 "subject_type" => "github_profile",
                 "subject_id" => profile.id,
                 "reason" => "impersonation"
               })

      assert report.subject_type == "github_profile"
    end
  end
end
