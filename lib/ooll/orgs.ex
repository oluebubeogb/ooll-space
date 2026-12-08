defmodule Ooll.Orgs do
  @moduledoc "Organisations and teams; a lead sees what their team shipped."
  import Ecto.Query
  alias Ooll.Repo
  alias Ooll.Accounts.User
  alias Ooll.Orgs.{Organisation, OrgMember}

  def change_org(org \\ %Organisation{}, attrs \\ %{}), do: Organisation.changeset(org, attrs)

  def create_org(%User{} = creator, attrs) do
    Repo.transaction(fn ->
      with {:ok, org} <-
             %Organisation{created_by_id: creator.id, avatar_color: User.random_avatar_color()}
             |> Organisation.changeset(attrs)
             |> Repo.insert() do
        Repo.insert!(%OrgMember{organisation_id: org.id, user_id: creator.id, role: "lead"})
        org
      else
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
  end

  def get_by_slug(slug), do: Repo.get_by(Organisation, slug: slug)

  def list_for_user(%User{id: uid}) do
    Repo.all(
      from o in Organisation,
        join: m in OrgMember,
        on: m.organisation_id == o.id and m.user_id == ^uid,
        order_by: o.name
    )
  end

  def list_for_user(_), do: []

  def members(%Organisation{id: oid}) do
    Repo.all(
      from m in OrgMember,
        where: m.organisation_id == ^oid,
        join: u in assoc(m, :user),
        order_by: [desc: m.role == "lead", asc: u.name],
        preload: [user: u]
    )
  end

  def member_ids(%Organisation{id: oid}) do
    Repo.all(from m in OrgMember, where: m.organisation_id == ^oid, select: m.user_id)
  end

  def role(%Organisation{id: oid}, %User{id: uid}) do
    Repo.one(
      from m in OrgMember, where: m.organisation_id == ^oid and m.user_id == ^uid, select: m.role
    )
  end

  def role(_, _), do: nil

  def lead?(org, user), do: role(org, user) == "lead" or match?(%User{is_admin: true}, user)

  def add_member(%Organisation{} = org, %User{} = user, role \\ "member", title \\ nil) do
    Repo.insert(%OrgMember{organisation_id: org.id, user_id: user.id, role: role, title: title},
      on_conflict: :nothing
    )
  end

  def remove_member(%Organisation{id: oid}, user_id) do
    Repo.delete_all(
      from m in OrgMember,
        where: m.organisation_id == ^oid and m.user_id == ^user_id and m.role != "lead"
    )
  end

  @doc "Shipping summary per member for the last `days` days."
  def shipped_summary(%Organisation{} = org, days \\ 7) do
    ids = member_ids(org)
    since = DateTime.add(DateTime.utc_now(), -days, :day)

    Repo.all(
      from i in Ooll.Inputs.Input,
        where: i.author_id in ^ids and i.inserted_at > ^since and is_nil(i.hidden_at),
        group_by: i.author_id,
        select: {i.author_id, count(i.id)}
    )
    |> Map.new()
  end

  def set_verified(%Organisation{} = o, v),
    do: o |> Ecto.Changeset.change(verified: v) |> Repo.update()

  @doc "Ids of inputs by the team in the last `days` days (optionally one member), newest first."
  def team_input_ids(%Organisation{} = org, author_id, days, offset, limit) do
    ids = if author_id, do: [author_id], else: member_ids(org)
    since = DateTime.add(DateTime.utc_now(), -days, :day)

    Repo.all(
      from i in Ooll.Inputs.Input,
        where: i.author_id in ^ids and i.inserted_at > ^since and is_nil(i.hidden_at),
        order_by: [desc: i.inserted_at, desc: i.id],
        offset: ^offset,
        limit: ^limit,
        select: i.id
    )
  end

  @doc "Team inputs this period with the most discussion (\"needs a look\")."
  def needs_a_look(%Organisation{} = org, days \\ 7, limit \\ 3) do
    ids = member_ids(org)
    since = DateTime.add(DateTime.utc_now(), -days, :day)

    Repo.all(
      from i in Ooll.Inputs.Input,
        where: i.author_id in ^ids and i.inserted_at > ^since and is_nil(i.hidden_at),
        order_by: [desc: i.comments_count, desc: i.likes_count],
        limit: ^limit,
        preload: [:author, :project]
    )
  end

  def active_projects(%Organisation{} = org, days \\ 7) do
    ids = member_ids(org)
    since = DateTime.add(DateTime.utc_now(), -days, :day)

    Repo.aggregate(
      from(i in Ooll.Inputs.Input,
        where: i.author_id in ^ids and i.inserted_at > ^since,
        distinct: true,
        select: i.project_id
      ),
      :count
    )
  end
end
