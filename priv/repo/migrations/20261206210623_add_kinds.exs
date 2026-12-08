defmodule Ooll.Repo.Migrations.AddKinds do
  use Ecto.Migration

  def change do
    # person | org: verified org accounts get the ochre badge
    alter table(:users) do
      add :kind, :string, null: false, default: "person"
    end

    # user | org: which badge a verified project shows
    alter table(:projects) do
      add :verified_kind, :string, null: false, default: "user"
    end
  end
end
