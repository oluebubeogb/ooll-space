defmodule Ooll.GitHubDiscoveryTest do
  use Ooll.DataCase, async: false

  import Ooll.AccountsFixtures

  alias Ooll.GitHub.{Claims, Discovery, URL}

  defmodule StubClient do
    def get_user("octocat"), do: {:ok, user()}
    def get_user(_), do: {:error, :not_found}

    def get_repo("octocat", "hello-world"), do: {:ok, %{"id" => 10}}
    def get_repo(_, _), do: {:error, :not_found}

    def list_user_repos("octocat"), do: {:ok, [repo()]}
    def list_user_repos(_), do: {:ok, []}

    def search_repos(_, _opts \\ []), do: {:ok, %{"items" => []}}

    def get_authenticated_user(_token), do: {:error, :no_token}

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
        "owner" => %{"id" => 583_231}
      }
    end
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
  end
end
