defmodule Ooll.Moderation do
  @moduledoc "Reports and the admin actions that resolve them."
  import Ecto.Query
  alias Ooll.Repo
  alias Ooll.Moderation.Report

  def report(user, attrs) do
    %Report{reporter_id: user && user.id} |> Report.changeset(attrs) |> Repo.insert()
  end

  def list_open(limit \\ 100) do
    Repo.all(
      from r in Report,
        where: r.status == "open",
        order_by: [desc: r.inserted_at],
        limit: ^limit,
        preload: [:reporter]
    )
  end

  def resolve(%Report{} = r, admin, status) when status in ~w(resolved dismissed) do
    r
    |> Ecto.Changeset.change(
      status: status,
      resolved_by_id: admin.id,
      resolved_at: DateTime.utc_now(:second)
    )
    |> Repo.update()
  end

  def get_report!(id), do: Repo.get!(Report, id)

  @doc "Hide (or unhide) the reported subject."
  def hide_subject(type, id, hidden? \\ true)

  def hide_subject("github_profile", id, hidden?) do
    case Repo.get(Ooll.GitHub.Profile, id) do
      nil -> {:error, :not_found}
      profile -> if hidden?, do: Ooll.GitHub.Discovery.suppress(profile), else: Ooll.GitHub.Discovery.unsuppress(profile)
    end
  end

  def hide_subject(type, id, hidden?) do
    schema =
      %{
        "project" => Ooll.Projects.Project,
        "input" => Ooll.Inputs.Input,
        "comment" => Ooll.Threads.Comment,
        "space" => Ooll.Spaces.Space,
        "message" => Ooll.Spaces.Message
      }[type]

    if schema do
      Repo.update_all(from(s in schema, where: s.id == ^id),
        set: [hidden_at: if(hidden?, do: DateTime.utc_now(:second))]
      )

      :ok
    else
      {:error, :unknown_type}
    end
  end

  def stats do
    %{
      users: Repo.aggregate(Ooll.Accounts.User, :count),
      projects: Repo.aggregate(Ooll.Projects.Project, :count),
      inputs: Repo.aggregate(Ooll.Inputs.Input, :count),
      comments: Repo.aggregate(Ooll.Threads.Comment, :count),
      open_reports: Repo.aggregate(from(r in Report, where: r.status == "open"), :count)
    }
  end
end
