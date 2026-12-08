defmodule Ooll.ClassifierTest do
  use Ooll.DataCase, async: true

  import Ooll.AccountsFixtures
  import Ooll.DomainFixtures
  alias Ooll.Genres
  alias Ooll.Genres.Classifier.Keyword

  defp slugs(text) do
    {:ok, res} = Keyword.classify(%{sources: [{text, 3}]}, Genres.taxonomy())
    Enum.map(res, &elem(&1, 0))
  end

  test "scores are 0..1, ranked, at most three" do
    {:ok, res} =
      Keyword.classify(
        %{
          sources: [{"Farmers sell cassava and maize to buyers through a mobile marketplace", 3}]
        },
        Genres.taxonomy()
      )

    assert length(res) in 1..3
    assert Enum.all?(res, fn {_, s} -> s >= 0 and s <= 1 end)
    assert Enum.map(res, &elem(&1, 1)) == Enum.sort(Enum.map(res, &elem(&1, 1)), :desc)
  end

  test "infers genres from plain descriptions, beyond tech" do
    assert "agritech" in slugs("Cooperative of cassava farmers sharing harvest and crop prices")
    assert "healthtech" in slugs("Patients book clinic queues and pharmacies confirm drugs")
    assert "fashion" in slugs("Ankara clothing label selling to boutiques")
    assert "fintech" in slugs("Ajo savings wallet with Paystack payments and loans")
  end

  test "text with no signal falls back to Other" do
    assert slugs("") == ["other"]
  end

  test "discussion shifts a project's genres", %{} do
    owner = user_fixture()
    p = project_fixture(owner, %{title: "Kettle", pitch: "Something new we are making"})

    i =
      input_fixture(owner, p, %{
        "title" => "Riders",
        "body" => "Dispatch riders deliver parcels on new routes"
      })

    comment_fixture(owner, i, nil, "Truck freight and last-mile delivery for the fleet")
    {:ok, res} = Genres.classify_project(p.id)
    assert "logistics" in Enum.map(res, &elem(&1, 0))

    p = Ooll.Repo.preload(Ooll.Projects.get_project!(p.id), :genres)
    assert Enum.any?(p.genres, &(&1.slug == "logistics"))
  end
end
