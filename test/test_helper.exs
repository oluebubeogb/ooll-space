# The genre taxonomy is reference data: load it once, outside the sandbox.
Ooll.Genres.Taxonomy.upsert_all()

ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(Ooll.Repo, :manual)
