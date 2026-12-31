defmodule Ooll.Repo.Migrations.AddCompareShareToken do
  use Ecto.Migration

  def change do
    alter table(:valuation_comparisons) do
      add :share_token, :string
    end

    # Old saved comparisons get a token so their snapshot link works too.
    execute(
      "UPDATE valuation_comparisons SET share_token = md5(random()::text || clock_timestamp()::text || id::text) WHERE share_token IS NULL",
      ""
    )

    create unique_index(:valuation_comparisons, [:share_token])
  end
end
