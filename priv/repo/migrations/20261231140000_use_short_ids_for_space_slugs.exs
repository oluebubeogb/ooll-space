defmodule Ooll.Repo.Migrations.UseShortIdsForSpaceSlugs do
  use Ecto.Migration

  # New Spaces get a random 8-character id as their slug (like /s/7ey637ui).
  # This converts existing name-based slugs so every Space link has that form.
  def change do
    execute(
      "CREATE TEMP TABLE space_slug_map AS SELECT id, slug AS old_slug FROM spaces WHERE slug !~ '^[a-z0-9]{8}$'",
      ""
    )

    execute(
      "UPDATE spaces s SET slug = lower(substr(md5(random()::text || clock_timestamp()::text || s.id::text), 1, 8)) FROM space_slug_map m WHERE s.id = m.id",
      ""
    )

    execute(
      "UPDATE notifications n SET data = jsonb_set(n.data, '{space_slug}', to_jsonb(s.slug)), url = '/s/' || s.slug FROM space_slug_map m JOIN spaces s ON s.id = m.id WHERE n.data->>'space_slug' = m.old_slug",
      ""
    )

    execute("DROP TABLE space_slug_map", "")
  end
end
