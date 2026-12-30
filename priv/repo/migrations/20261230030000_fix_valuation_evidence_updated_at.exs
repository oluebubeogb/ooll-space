defmodule Ooll.Repo.Migrations.FixValuationEvidenceUpdatedAt do
  use Ecto.Migration

  def up do
    # The valuation_evidence table has a NOT NULL updated_at column without a
    # default. The schema omits updated_at, so inserts must get the database
    # default instead of failing the NOT NULL check.
    execute("ALTER TABLE valuation_evidence ALTER COLUMN updated_at SET DEFAULT now()")
  end

  def down do
    execute("ALTER TABLE valuation_evidence ALTER COLUMN updated_at DROP DEFAULT")
  end
end
