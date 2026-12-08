defmodule Ooll.DomainFixtures do
  @moduledoc "Projects, inputs and comments for tests."
  alias Ooll.{Inputs, Projects, Threads}

  def project_fixture(owner, attrs \\ %{}) do
    n = System.unique_integer([:positive])

    {:ok, project} =
      Projects.create_project(
        owner,
        Enum.into(attrs, %{
          title: "Project #{n}",
          pitch: "A pocket POS for informal traders in Lagos markets",
          stage: "prototype"
        })
      )

    project
  end

  def input_fixture(author, project, attrs \\ %{}) do
    {:ok, input} =
      Inputs.create_input(
        author,
        project,
        Enum.into(attrs, %{
          "title" => "Shipped offline receipts",
          "body" => "Receipts print without network.",
          "kind" => "update",
          "project_id" => project.id
        })
      )

    input
  end

  def comment_fixture(author, input, parent_id \\ nil, body \\ "Nice work") do
    {:ok, c} = Threads.create_comment(author, input, parent_id, %{"body" => body})
    c
  end
end
