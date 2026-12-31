defmodule Ooll.DeveloperValuationTest do
  use Ooll.DataCase, async: false

  import Ooll.AccountsFixtures

  alias Ooll.DeveloperValuation
  alias Ooll.DeveloperValuation.{Benchmarks, Compare, Entitlements, Feedback, Report, Valuation}
  alias Ooll.GitHub.{Activity, Claims, Discovery}

  defmodule StubClient do
    def get_user("octocat"), do: {:ok, user()}
    def get_user("empty"), do: {:ok, empty_user()}
    def get_user(_), do: {:error, :not_found}

    def get_repo(_, _), do: {:error, :not_found}

    def list_user_repos("octocat"), do: {:ok, repos()}
    def list_user_repos("empty"), do: {:ok, []}
    def list_user_repos(_), do: {:ok, []}

    def list_org_members(_login, _opts \\ []), do: {:ok, []}

    def user do
      %{
        "id" => 583_231,
        "login" => "octocat",
        "name" => "The Octocat",
        "bio" => "GitHub mascot",
        "avatar_url" => "https://avatars.githubusercontent.com/u/583231",
        "html_url" => "https://github.com/octocat",
        "location" => "Lagos",
        "public_repos" => 4
      }
    end

    def empty_user do
      %{
        "id" => 999_001,
        "login" => "empty",
        "name" => "Empty Account",
        "avatar_url" => nil,
        "html_url" => "https://github.com/empty",
        "public_repos" => 0
      }
    end

    def repos do
      [
        repo(101, "hello-world", "octocat/hello-world", "My first repository", "Elixir", [
          "elixir",
          "phoenix",
          "testing"
        ], 4, 1, false, false, 10),
        repo(102, "api-service", "octocat/api-service", "API service", "Elixir", ["ci", "docker"],
          0, 0, false, false, 20),
        repo(103, "forked-lib", "octocat/forked-lib", "Fork", "Go", [], 0, 0, true, false, 5),
        repo(104, "old-project", "octocat/old-project", "", "Ruby", [], 0, 0, false, true, 400)
      ]
    end

    defp repo(id, name, full_name, desc, lang, topics, stars, forks, fork?, archived?, days_ago) do
      %{
        "id" => id,
        "name" => name,
        "full_name" => full_name,
        "description" => desc,
        "html_url" => "https://github.com/#{full_name}",
        "language" => lang,
        "topics" => topics,
        "stargazers_count" => stars,
        "forks_count" => forks,
        "fork" => fork?,
        "archived" => archived?,
        "pushed_at" => iso(days_ago),
        "default_branch" => "main",
        "created_at" => "2020-01-01T00:00:00Z",
        "owner" => %{"id" => 583_231}
      }
    end

    defp iso(days_ago) do
      DateTime.utc_now(:second)
      |> DateTime.add(-days_ago * 86_400, :second)
      |> DateTime.to_iso8601()
    end
  end

  setup do
    previous = Application.get_env(:ooll, :github_client)
    Application.put_env(:ooll, :github_client, StubClient)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:ooll, :github_client, previous),
        else: Application.delete_env(:ooll, :github_client)
    end)

    :ok
  end

  # ---------------------------------------------------------------- helpers

  defp params(extra \\ %{}) do
    Map.merge(
      %{
        "role" => "software_engineer",
        "seniority" => "mid",
        "region" => "nigeria",
        "currency" => "NGN",
        "engagement_type" => "employee",
        "basis" => "gross"
      },
      extra
    )
  end

  defp claim!(user, login \\ "octocat", github_id \\ 583_231) do
    {:ok, profile} = Discovery.import_url(login)
    {:ok, attempt} = Claims.start_claim(profile, user)
    {:ok, claimed} = Claims.complete_claim(attempt, user, github_id)
    claimed
  end

  defp add_release!(profile, event_id \\ "release:1", days_ago \\ 5) do
    repo = Repo.get_by!(Ooll.GitHub.Repository, full_name: "octocat/hello-world")

    Repo.insert!(%Activity{
      github_profile_id: profile.id,
      github_repository_id: repo.id,
      external_event_id: event_id,
      event_type: "release",
      source_url: "https://github.com/octocat/hello-world/releases/tag/v1.0.0",
      source_created_at: DateTime.add(DateTime.utc_now(:second), -days_ago * 86_400, :second),
      publish_status: "ignored",
      ignored_reason: "published_test_fixture"
    })
  end

  defp benchmark!(attrs \\ %{}) do
    defaults = %{
      "role_family" => "software_engineer",
      "seniority" => "mid",
      "geography" => "nigeria",
      "currency" => "NGN",
      "engagement_type" => "employee",
      "basis" => "gross",
      "min_amount" => 700_000,
      "max_amount" => 1_500_000,
      "median_amount" => 1_000_000,
      "source_name" => "Test salary survey",
      "source_url" => "https://example.com/survey",
      "sample_size" => 120,
      "collected_at" => DateTime.add(DateTime.utc_now(:second), -60 * 86_400, :second),
      "methodology" => "Sample survey of monthly gross pay.",
      "quality_status" => "approved"
    }

    {:ok, benchmark} = Benchmarks.create(Map.merge(defaults, attrs))
    benchmark
  end

  defp set_premium!(user, until) do
    {:ok, updated} = Ooll.Accounts.admin_update(user, %{premium_until: until})
    updated
  end

  defp premium_user!(user \\ nil) do
    user = user || user_fixture()
    set_premium!(user, DateTime.add(DateTime.utc_now(:second), 30 * 86_400, :second))
  end

  # ---------------------------------------------------------------- generation

  describe "generation" do
    test "a claimed developer can request a valuation and select the scenario" do
      user = user_fixture()
      profile = claim!(user)
      add_release!(profile)
      benchmark!()

      assert {:ok, %Valuation{} = v} = DeveloperValuation.generate(user, params())

      assert v.selected_role == "software_engineer"
      assert v.seniority == "mid"
      assert v.region == "nigeria"
      assert v.currency == "NGN"
      assert v.engagement_type == "employee"
      assert v.basis == "gross"
      assert v.evidence_index != nil
      assert v.confidence in ~w(low medium high)
      assert v.methodology_version == DeveloperValuation.methodology_version()
      assert v.compensation_min == 700_000
      assert v.compensation_max == 1_500_000
      assert v.compensation_median == 1_000_000
      assert v.benchmark_as_of != nil

      evidence = Repo.preload(v, :evidence).evidence
      assert Enum.any?(evidence, &(&1.category == "project_depth"))
      assert Enum.any?(evidence, &(&1.signal_key == "release_contributions"))
      assert Enum.all?(evidence, &(&1.source_type in ~w(github user market)))
      assert Enum.all?(evidence, &(&1.source_url != nil or &1.source_type == "user"))
    end

    test "reuses the latest snapshot when inputs, benchmark and method are unchanged" do
      user = user_fixture()
      claim!(user)
      benchmark!()

      assert {:ok, first} = DeveloperValuation.generate(user, params())
      assert {:ok, second} = DeveloperValuation.generate(user, params())
      assert second.id == first.id
      assert Repo.aggregate(Valuation, :count) == 1
    end

    test "unclaimed profiles do not get a valuation" do
      user = user_fixture()
      assert {:error, :no_claimed_profile} = DeveloperValuation.generate(user, params())
    end

    test "invalid scenario values are rejected" do
      user = user_fixture()
      claim!(user)

      assert {:error, :invalid_scenario} =
               DeveloperValuation.generate(user, params(%{"region" => "atlantis"}))
    end

    test "falls back to stored metadata when live GitHub fetch fails" do
      user = user_fixture()
      claim!(user)
      Application.put_env(:ooll, :github_client, __MODULE__.RaisingClient)

      assert {:ok, %Valuation{evidence_index: index} = v} =
               DeveloperValuation.generate(user, params())

      assert is_integer(index)
      assert v.summary["live"]["live"] == false
    end
  end

  # ---------------------------------------------------------------- benchmarks and safeguards

  describe "compensation data" do
    test "uses the dated real-world reference table when no database benchmark exists" do
      user = user_fixture()
      claim!(user)

      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert is_integer(v.compensation_min) and v.compensation_min > 0
      assert is_integer(v.compensation_max) and v.compensation_max > v.compensation_min
      assert v.benchmark_id == nil
      assert v.benchmark_as_of != nil

      assert {:ok, report} = DeveloperValuation.report_for(user, v)
      comp = report.structured_report["compensation"]
      assert comp["available"] == true
      assert comp["source_name"] =~ "reference"
      assert comp["currency"] == "NGN"
    end

    test "every region and currency resolves real-world reference data" do
      for {_rl, region} <- DeveloperValuation.regions(),
          {_cl, currency} <- DeveloperValuation.currencies() do
        assert %Ooll.DeveloperValuation.Benchmark{} = b =
                 Ooll.DeveloperValuation.MarketData.resolve(%{
                   role: "software_engineer",
                   seniority: "mid",
                   region: region,
                   currency: currency,
                   engagement: "employee",
                   basis: "gross"
                 })

        assert b.min_amount > 0 and b.max_amount >= b.min_amount
        assert b.median_amount >= b.min_amount and b.median_amount <= b.max_amount
      end
    end

    test "a database benchmark for another currency or region is not reused" do
      user = user_fixture()
      claim!(user)
      benchmark!(%{"currency" => "USD", "geography" => "united_states"})

      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert v.benchmark_id == nil
      assert {:ok, report} = DeveloperValuation.report_for(user, v)
      assert report.structured_report["compensation"]["source_name"] != "Test salary survey"
    end

    test "a stale database benchmark is not used and the reference table is used instead" do
      user = user_fixture()
      claim!(user)

      benchmark!(%{
        "collected_at" => DateTime.add(DateTime.utc_now(:second), -600 * 86_400, :second)
      })

      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert v.compensation_min != nil
      assert v.benchmark_id == nil
      assert {:ok, report} = DeveloperValuation.report_for(user, v)
      assert report.structured_report["compensation"]["available"] == true
      assert report.structured_report["compensation"]["source_name"] != "Test salary survey"
    end

    test "a pending or rejected database benchmark is never used" do
      user = user_fixture()
      claim!(user)
      benchmark!(%{"quality_status" => "pending"})

      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert v.benchmark_id == nil
      assert v.compensation_min != nil

      benchmark!(%{"quality_status" => "rejected"})
      assert {:ok, v2} = DeveloperValuation.generate(user, params(%{"seniority" => "senior"}))
      assert v2.benchmark_id == nil
      assert v2.compensation_min != nil
    end

    test "a small cohort sample shows the range but does not claim a precise position" do
      user = premium_user!()
      claim!(user)
      benchmark!(%{"sample_size" => 8})

      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert {:ok, report} = DeveloperValuation.report_for(user, v)

      assert report.structured_report["market_comparison"]["positioning"] =~ "does not claim a precise market position"
      assert report.structured_report["compensation"]["benchmark_as_of"] != nil
      assert report.structured_report["compensation"]["source_name"] == "Test salary survey"
    end
  end

  # ---------------------------------------------------------------- evidence quality

  describe "evidence" do
    test "insufficient evidence gives a clear not_enough_data state" do
      user = user_fixture()
      claim!(user, "empty", 999_001)
      benchmark!()

      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert v.status == "not_enough_data"
      assert v.evidence_index == nil
      assert v.confidence == "low"

      assert {:ok, report} = DeveloperValuation.report_for(user, v)
      assert report.structured_report["status"] == "not_enough_data"
    end

    test "missing GitHub activity is reported and lowers confidence" do
      user = user_fixture()
      claim!(user)

      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert v.confidence in ~w(low medium)
      assert Enum.any?(v.summary["missing"], &(&1 =~ "activity"))
      assert v.confidence_reason =~ "Missing"
    end

    test "a quiet or new account is not penalised for low public activity" do
      user = user_fixture()
      claim!(user, "empty", 999_001)

      assert {:ok, v} =
               DeveloperValuation.generate(
                 user,
                 params(%{"years_experience" => "5", "role_history" => "Backend engineer"})
               )

      assert v.status == "ready"
      assert v.confidence == "low"
      assert Enum.any?(v.summary["limitations"], &(&1 =~ "private work"))
      assert Enum.any?(v.summary["missing"], &(&1 =~ "not penalised"))
    end

    test "user-supplied professional evidence is clearly marked user-supplied" do
      user = user_fixture()
      claim!(user)

      assert {:ok, v} =
               DeveloperValuation.generate(
                 user,
                 params(%{
                   "years_experience" => "5",
                   "role_history" => "Backend engineer at Acme",
                   "preferred_work_type" => "Remote contract"
                 })
               )

      assert v.summary["user_supplied"]["years_experience"] == 5
      assert v.summary["user_supplied"]["role_history"] =~ "Backend engineer"
      evidence = Repo.preload(v, :evidence).evidence
      user_rows = Enum.filter(evidence, &(&1.source_type == "user"))
      assert Enum.any?(user_rows, &(&1.signal_key == "years_experience"))
      assert Enum.all?(user_rows, &(&1.evidence_payload["user_supplied"] == true))
    end

    test "auto-detects likely roles and seniority from repository metadata" do
      user = user_fixture()
      claim!(user)

      assert {:ok, v} =
               DeveloperValuation.generate(user, %{"region" => "nigeria", "currency" => "NGN"})

      assert v.selected_role == "backend_engineer"
      assert v.seniority in ~w(junior mid strong_mid senior staff lead)
      suggested = v.summary["suggested_roles"]
      assert Enum.any?(suggested, &(&1["role"] == "backend_engineer"))
      assert v.summary["suggested_seniority"] == v.seniority
    end

    test "the profile README repository is never used as evidence or for role detection" do
      user = user_fixture()
      profile = claim!(user)
      now = DateTime.utc_now(:second)

      readme = %Ooll.GitHub.Repository{
        github_repo_id: 999_101,
        owner_github_user_id: 583_231,
        name: "octocat",
        full_name: "octocat/octocat",
        description: "Machine learning engineer, deep learning expert, pytorch llm",
        html_url: "https://github.com/octocat/octocat",
        language: "Python",
        topics: ["machine-learning", "pytorch", "deep-learning"],
        stars_count: 500,
        forks_count: 50,
        fork: false,
        archived: false,
        pushed_at: now,
        last_synced_at: now
      }

      readme = Repo.insert!(readme)

      Repo.insert!(%Ooll.GitHub.ProfileRepository{
        github_profile_id: profile.id,
        github_repository_id: readme.id,
        relationship: "owner"
      })

      assert {:ok, v} =
               DeveloperValuation.generate(user, %{"region" => "nigeria", "currency" => "NGN"})

      assert v.summary["repository_count"] == 3
      refute Enum.any?(v.summary["repositories"], &(&1["full_name"] == "octocat/octocat"))
      assert v.selected_role != "ml_engineer"
    end

    test "forks, excluded repositories and excluded evidence do not count" do
      user = user_fixture()
      profile = claim!(user)
      assert {:ok, v1} = DeveloperValuation.generate(user, params())

      # 4 imported repos: 1 fork is ignored, so 3 eligible remain.
      assert v1.summary["repository_count"] == 3

      repo = Repo.get_by!(Ooll.GitHub.Repository, full_name: "octocat/hello-world")
      assert {:ok, v2} = DeveloperValuation.exclude_repository(user, repo.id, true)

      assert v2.id != v1.id
      assert v2.excluded_repository_ids == [repo.id]
      assert v2.summary["repository_count"] == 2
      assert v2.inputs_hash != v1.inputs_hash
    end

    test "a methodology change creates a new snapshot and does not rewrite old reports" do
      user = user_fixture()
      claim!(user)
      benchmark!()

      assert {:ok, v1} = DeveloperValuation.generate(user, params())
      old_report = Repo.get_by!(Report, valuation_id: v1.id)

      # Simulate a report produced by an older methodology version.
      old_report
      |> Ecto.Changeset.change(
        structured_report:
          Map.put(old_report.structured_report, "methodology_version", "0.9")
      )
      |> Repo.update!()

      Repo.update_all(from(v in Valuation, where: v.id == ^v1.id),
        set: [methodology_version: "0.9"]
      )

      assert {:ok, v2} = DeveloperValuation.generate(user, params())
      assert v2.id != v1.id
      assert v2.methodology_version == DeveloperValuation.methodology_version()

      kept = Repo.get!(Report, old_report.id)
      assert kept.structured_report["methodology_version"] == "0.9"
    end
  end

  # ---------------------------------------------------------------- entitlements

  describe "entitlements" do
    test "all users get the full report while the admin split is off" do
      user = user_fixture()
      claim!(user)
      benchmark!()
      refute Entitlements.paywall_enabled?()
      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert Entitlements.plan(user) == :premium

      assert {:ok, report} = DeveloperValuation.report_for(user, v)
      assert report.report_kind == "premium"
      assert report.structured_report["tier"] == "premium"

      assert {:ok, _} = Entitlements.set_paywall(true)
      assert Entitlements.plan(user) == :free
      assert {:ok, summary} = DeveloperValuation.report_for(user, v)
      assert summary.report_kind == "summary"
      assert summary.structured_report["tier"] == "free"

      assert {:ok, _} = Entitlements.set_paywall(false)
      assert Entitlements.plan(user) == :premium
    end

    test "free users get only the summary report and premium features are refused on the server" do
      Entitlements.set_paywall(true)
      user = user_fixture()
      claim!(user)
      benchmark!()
      assert {:ok, v} = DeveloperValuation.generate(user, params())

      assert Entitlements.plan(user) == :free
      assert {:ok, report} = DeveloperValuation.report_for(user, v)
      assert report.report_kind == "summary"
      assert report.structured_report["tier"] == "free"
      assert report.structured_report["technical_evidence_map"] == nil
      assert length(report.structured_report["sections"]) > 0

      assert {:error, :premium_required} = DeveloperValuation.scenarios(user, v)
      assert {:error, :premium_required} = DeveloperValuation.history(user, v)
      assert {:error, :premium_required} = DeveloperValuation.create_share(user, v)
    end

    test "premium users get the full report after the server check" do
      user = user_fixture()
      claim!(user)
      benchmark!()
      assert {:ok, v} = DeveloperValuation.generate(user, params())

      user = set_premium!(user, DateTime.add(DateTime.utc_now(:second), 30 * 86_400, :second))
      assert Entitlements.plan(user) == :premium

      assert {:ok, report} = DeveloperValuation.report_for(user, v)
      assert report.report_kind == "premium"
      assert report.structured_report["tier"] == "premium"
      assert report.structured_report["technical_evidence_map"] != nil
      assert report.structured_report["improvement_plan"] != nil
      assert report.structured_report["valuation_history"] != nil

      assert {:ok, _rows} = DeveloperValuation.scenarios(user, v)
      assert {:ok, _history} = DeveloperValuation.history(user, v)
    end

    test "premium expiry removes the detailed report and stops share links" do
      Entitlements.set_paywall(true)
      user = premium_user!()
      claim!(user)
      benchmark!()
      assert {:ok, v} = DeveloperValuation.generate(user, params())

      assert {:ok, token, _report} = DeveloperValuation.create_share(user, v)
      assert {:ok, _shared} = DeveloperValuation.shared_report(token)

      expired = set_premium!(user, DateTime.add(DateTime.utc_now(:second), -60, :second))
      assert Entitlements.plan(expired) == :free

      assert {:ok, report} = DeveloperValuation.report_for(expired, v)
      assert report.report_kind == "summary"
      assert report.structured_report["tier"] == "free"
      assert report.structured_report["technical_evidence_map"] == nil

      assert {:error, :not_found} = DeveloperValuation.shared_report(token)
    end

    test "unauthorized report access is denied" do
      owner = user_fixture()
      claim!(owner)
      benchmark!()
      assert {:ok, v} = DeveloperValuation.generate(owner, params())

      other = premium_user!()

      assert {:error, :forbidden} = DeveloperValuation.report_for(other, v)
      assert {:error, :forbidden} = DeveloperValuation.history(other, v)
      assert {:error, :forbidden} = DeveloperValuation.create_share(other, v)
      assert {:error, :forbidden} = DeveloperValuation.scenarios(other, v)

      assert {:error, :forbidden} =
               DeveloperValuation.submit_feedback(other, v, %{"message" => "hello"})

      assert {:error, :no_valuation} =
               DeveloperValuation.update_controls(other, %{"visibility" => "public_summary"})

      assert {:error, :not_found} = DeveloperValuation.shared_report("not-a-real-token")
      assert {:error, :not_found} = DeveloperValuation.shared_report("")
    end
  end

  # ---------------------------------------------------------------- refresh, controls, sharing

  describe "refresh and owner controls" do
    test "free refresh is limited to once a day on the server" do
      Entitlements.set_paywall(true)
      user = user_fixture()
      claim!(user)
      assert {:ok, v} = DeveloperValuation.generate(user, params())

      assert {:error, {:rate_limited, _retry_at}} = DeveloperValuation.refresh(user)

      Repo.update_all(from(x in Valuation, where: x.id == ^v.id),
        set: [generated_at: DateTime.add(DateTime.utc_now(:second), -25 * 3600, :second)]
      )

      assert {:ok, v2} = DeveloperValuation.refresh(user)
      assert v2.id != v.id
    end

    test "a disabled refresh switch stops the worker's refresh" do
      user = user_fixture()
      claim!(user)
      assert {:ok, v} = DeveloperValuation.generate(user, params())

      assert {:ok, hidden} = DeveloperValuation.update_controls(user, %{"refresh_enabled" => false})
      refute hidden.refresh_enabled

      Repo.update_all(from(x in Valuation, where: x.id == ^v.id),
        set: [generated_at: DateTime.add(DateTime.utc_now(:second), -40 * 86_400, :second)]
      )

      assert :ok = Ooll.Workers.ValuationRefresh.perform(%Oban.Job{})
      assert Repo.aggregate(Valuation, :count) == 1
    end

    test "owner can hide, publish a public-safe summary and delete history" do
      user = user_fixture()
      claim!(user)
      benchmark!()
      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert DeveloperValuation.public_summary(user.id) == nil

      assert {:ok, public_v} =
               DeveloperValuation.update_controls(user, %{"visibility" => "public_summary"})

      assert public_v.visibility == "public_summary"
      summary = DeveloperValuation.public_summary(user.id)
      assert summary["evidence_index"] == v.evidence_index
      assert summary["compensation"]["available"] == true
      assert summary["compensation"]["benchmark_as_of"] != nil

      assert {:ok, _hidden} = DeveloperValuation.update_controls(user, %{"hidden" => true})
      assert DeveloperValuation.public_summary(user.id) == nil

      assert {:ok, _shown} = DeveloperValuation.update_controls(user, %{"hidden" => false})
      assert DeveloperValuation.public_summary(user.id) != nil

      assert {:ok, _private} =
               DeveloperValuation.update_controls(user, %{"visibility" => "private"})

      assert DeveloperValuation.public_summary(user.id) == nil

      assert :ok = DeveloperValuation.delete_history(user)
      assert Repo.aggregate(Valuation, :count) == 0
      assert Repo.aggregate(Report, :count) == 0
    end

    test "owner can send a correction or appeal with the methodology version" do
      user = user_fixture()
      claim!(user)
      assert {:ok, v} = DeveloperValuation.generate(user, params())

      assert {:error, :empty} =
               DeveloperValuation.submit_feedback(user, v, %{"message" => "  "})

      assert {:ok, feedback} =
               DeveloperValuation.submit_feedback(user, v, %{
                 "feedback_type" => "appeal",
                 "message" => "My private work is missing."
               })

      stored = Repo.get!(Feedback, feedback.id)
      assert stored.feedback_type == "appeal"
      assert stored.correction_payload["message"] =~ "private work"
      assert stored.audit["methodology_version"] == v.methodology_version
      assert stored.status == "open"
    end

    test "premium share link works, can be revoked and never shares for free" do
      user = premium_user!()
      claim!(user)
      benchmark!()
      assert {:ok, v} = DeveloperValuation.generate(user, params())

      assert {:ok, token, _report} = DeveloperValuation.create_share(user, v)
      assert byte_size(token) > 20

      assert {:ok, %{report: shared_report, owner: owner}} =
               DeveloperValuation.shared_report(token)

      assert shared_report.report_kind == "premium"
      assert shared_report.structured_report["tier"] == "premium"
      assert owner.id == user.id

      assert {:ok, _revoked} = DeveloperValuation.revoke_share(user, v)
      assert {:error, :not_found} = DeveloperValuation.shared_report(token)
    end
  end

  describe "live intelligence, comparison and export" do
    test "live GitHub data builds the 8 competency scores and 9 report sections" do
      Entitlements.set_paywall(false)
      user = user_fixture()
      claim!(user)

      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert v.summary["live"]["live"] == true
      comps = v.summary["competencies"]
      assert length(comps) == 8
      assert Enum.map(comps, & &1["weight"]) == [0.25, 0.15, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1]
      assert Enum.all?(comps, &(&1["confidence"] in ~w(high medium low)))
      assert is_integer(v.summary["technical_score"]) or v.summary["technical_score"] == nil

      assert {:ok, report} = DeveloperValuation.report_for(user, v)
      r = report.structured_report
      assert length(r["section_order"]) == 9
      assert r["developer_overview"]["login"] == "octocat"
      assert is_list(r["hiring_recommendation"]["interview_questions"])
      assert r["hiring_recommendation"]["interview_questions"] != []
      assert r["estimated_salary"]["available"] == true
      assert r["estimated_salary"]["range_text"] =~ "NGN"
    end

    test "evaluate_username works for any public GitHub login without saving" do
      assert {:ok, %{report: report, valuation: valuation}} =
               DeveloperValuation.evaluate_username("octocat", params())

      assert report.report_kind == "premium"
      assert report.structured_report["developer_overview"]["login"] == "octocat"
      assert valuation.id == nil
      assert Repo.aggregate(Valuation, :count) == 0

      assert {:error, :invalid_username} =
               DeveloperValuation.evaluate_username("bad login!", params())
    end

    test "salary expectation shifts the range by at most 10% and never replaces the benchmark" do
      Entitlements.set_paywall(false)
      user = user_fixture()
      claim!(user)
      benchmark!()
      assert {:ok, v1} = DeveloperValuation.generate(user, params())
      assert v1.compensation_min == 700_000

      assert {:ok, _exp} =
               DeveloperValuation.save_salary_expectation(user, %{
                 "amount" => "2500000",
                 "currency" => "NGN",
                 "period" => "monthly",
                 "employment_type" => "employee",
                 "work_arrangement" => "remote"
               })

      assert {:ok, v2} = DeveloperValuation.generate(user, params())
      assert v2.id != v1.id
      assert v2.compensation_min > 700_000
      assert v2.compensation_min <= 700_000 + 80_000
      assert v2.compensation_max <= 1_500_000 + 80_000
      assert {:ok, report} = DeveloperValuation.report_for(user, v2)
      assert report.structured_report["salary_expectation"]["amount"] == 2_500_000

      assert get_in(report.structured_report, ["estimated_salary", "expectation_impact", "applied"]) ==
               true
    end

    test "comparison validates 2 to 5 usernames, builds side-by-side rows and saves private notes" do
      user = premium_user!()
      assert {:error, :need_two} = Compare.parse_usernames("octocat")
      assert {:error, :too_many} = Compare.parse_usernames("a, b, c, d, e, f")
      assert {:error, :invalid_username} = Compare.parse_usernames("octocat, bad login!")

      assert {:ok, comparison} = Compare.build(user, "octocat, empty", params())
      assert length(comparison["developers"]) == 2
      [row | _] = comparison["developers"]
      assert row["username"] in ["octocat", "empty"]
      assert is_list(row["competencies"])
      assert comparison["summary"] =~ "highest overall technical score"
      assert is_binary(comparison["role_fit"])

      assert {:ok, saved} = Compare.save(user, ["octocat", "empty"], params(), comparison)
      assert is_binary(saved.share_token) and byte_size(saved.share_token) > 10
      assert {:ok, loaded} = Compare.get_comparison(user, saved.id)
      assert loaded.owner_user_id == user.id

      # The shared link returns the same frozen snapshot, with its date.
      assert {:ok, shared} = Compare.get_shared(saved.share_token)
      assert shared.id == saved.id
      assert shared.comparison_json["generated_at"] == comparison["generated_at"]
      assert {:error, :not_found} = Compare.get_shared("not-a-real-token")

      other = premium_user!()
      assert {:error, :not_found} = Compare.get_comparison(other, saved.id)

      assert {:ok, _note} = Compare.save_note(user, "octocat", "Strong backend signals.")
      assert Compare.notes_for(user, ["octocat"])["octocat"] =~ "Strong backend"
      assert Compare.notes_for(other, ["octocat"]) == %{}
    end

    test "PDF export produces a valid PDF binary for the report" do
      Entitlements.set_paywall(false)
      user = user_fixture()
      claim!(user)
      assert {:ok, v} = DeveloperValuation.generate(user, params())
      assert {:ok, report} = DeveloperValuation.report_for(user, v)

      pdf =
        Ooll.DeveloperValuation.Pdf.from_report(report.structured_report, %{
          "username" => "octocat"
        })

      assert String.starts_with?(pdf, "%PDF-1.4")
      assert String.ends_with?(pdf, "%%EOF\n")
      assert pdf =~ "/Type /Page"
      assert pdf =~ "Technical competency scores"
      assert pdf =~ "Estimated monthly salary"
    end

    test "the valuation worker runs the pipeline in the background" do
      user = user_fixture()
      claim!(user)

      assert :ok =
               Ooll.Workers.ValuationEvaluate.perform(%Oban.Job{
                 args: %{"user_id" => user.id, "params" => params()}
               })

      assert Repo.aggregate(Valuation, :count) == 1
    end
  end

  # A client that fails the test if the engine calls GitHub during generation.
  defmodule RaisingClient do
    def get_user(_), do: raise("GitHub must not be called during valuation generation")
    def get_repo(_, _), do: raise("GitHub must not be called during valuation generation")
    def list_user_repos(_), do: raise("GitHub must not be called during valuation generation")
    def list_org_members(_, _ \\ []), do: raise("GitHub must not be called during valuation")
  end
end
