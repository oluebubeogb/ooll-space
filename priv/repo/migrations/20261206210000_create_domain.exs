defmodule Ooll.Repo.Migrations.CreateDomain do
  use Ecto.Migration

  def change do
    execute "CREATE EXTENSION IF NOT EXISTS pg_trgm", ""
    execute "CREATE EXTENSION IF NOT EXISTS unaccent", ""

    alter table(:users) do
      add :username, :citext
      add :name, :string
      add :headline, :string
      add :bio, :text
      add :location, :string
      add :country, :string, size: 2
      add :skills, {:array, :string}, default: [], null: false
      add :roles, {:array, :string}, default: [], null: false
      add :links, {:array, :map}, default: [], null: false
      add :avatar_key, :string
      add :avatar_color, :string
      add :verified, :boolean, default: false, null: false
      add :is_admin, :boolean, default: false, null: false
      add :is_investor, :boolean, default: false, null: false
      add :phone, :string
      add :phone_confirmed_at, :utc_datetime
      add :banned_at, :utc_datetime
      add :inputs_count, :integer, default: 0, null: false
      add :threads_count, :integer, default: 0, null: false
      add :email_notifications, :boolean, default: true, null: false
    end

    create unique_index(:users, [:username])

    create table(:user_identities) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :provider, :string, null: false
      add :uid, :string, null: false
      add :data, :map, default: %{}
      timestamps(type: :utc_datetime)
    end

    create unique_index(:user_identities, [:provider, :uid])
    create index(:user_identities, [:user_id])

    create table(:organisations) do
      add :name, :string, null: false
      add :slug, :citext, null: false
      add :kind, :string, null: false, default: "org"
      add :description, :text
      add :avatar_color, :string
      add :verified, :boolean, default: false, null: false
      add :created_by_id, references(:users, on_delete: :nilify_all)
      timestamps(type: :utc_datetime)
    end

    create unique_index(:organisations, [:slug])

    create table(:org_members) do
      add :organisation_id, references(:organisations, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :role, :string, null: false, default: "member"
      add :title, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:org_members, [:organisation_id, :user_id])
    create index(:org_members, [:user_id])

    create table(:genres) do
      add :slug, :string, null: false
      add :name, :string, null: false
      add :color, :string, null: false, default: "green"
      add :icon, :string
      add :description, :string
      add :keywords, {:array, :string}, default: [], null: false
      add :position, :integer, default: 0, null: false
      add :projects_count, :integer, default: 0, null: false
    end

    create unique_index(:genres, [:slug])

    create table(:projects) do
      add :owner_id, references(:users, on_delete: :delete_all), null: false
      add :organisation_id, references(:organisations, on_delete: :nilify_all)
      add :slug, :citext, null: false
      add :title, :string, null: false
      add :pitch, :string, null: false
      add :description, :text
      add :stage, :string, null: false, default: "idea"
      add :version_tag, :string
      add :location, :string
      add :country, :string, size: 2
      add :cover_key, :string
      add :gallery, {:array, :map}, default: [], null: false
      add :avatar_color, :string
      add :verified, :boolean, default: false, null: false
      add :hidden_at, :utc_datetime
      add :likes_count, :integer, default: 0, null: false
      add :dislikes_count, :integer, default: 0, null: false
      add :inputs_count, :integer, default: 0, null: false
      add :threads_count, :integer, default: 0, null: false
      add :contributors_count, :integer, default: 1, null: false
      add :hot, :float, default: 0.0, null: false
      add :last_input_at, :utc_datetime
      add :genres_computed_at, :utc_datetime
      add :search, :tsvector
      timestamps(type: :utc_datetime)
    end

    create unique_index(:projects, [:slug])
    create index(:projects, [:owner_id])
    create index(:projects, [:hot])
    create index(:projects, [:inserted_at])
    create index(:projects, [:search], using: :gin)

    create table(:project_genres, primary_key: false) do
      add :project_id, references(:projects, on_delete: :delete_all),
        null: false,
        primary_key: true

      add :genre_id, references(:genres, on_delete: :delete_all), null: false, primary_key: true
      add :score, :float, null: false, default: 0.0
      add :rank, :integer, null: false, default: 0
    end

    create index(:project_genres, [:genre_id, :score])

    create table(:project_links) do
      add :project_id, references(:projects, on_delete: :delete_all), null: false
      add :kind, :string, null: false, default: "site"
      add :url, :string, size: 2048, null: false
      add :label, :string
      add :meta, :map, default: %{}, null: false
      add :fetched_at, :utc_datetime
      add :position, :integer, default: 0, null: false
      timestamps(type: :utc_datetime)
    end

    create index(:project_links, [:project_id])

    create table(:project_members) do
      add :project_id, references(:projects, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :role, :string, null: false, default: "contributor"
      add :title, :string
      add :inputs_count, :integer, default: 0, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:project_members, [:project_id, :user_id])
    create index(:project_members, [:user_id])

    create table(:project_roles) do
      add :project_id, references(:projects, on_delete: :delete_all), null: false
      add :title, :string, null: false
      add :detail, :string
      add :open, :boolean, default: true, null: false
      add :position, :integer, default: 0, null: false
      timestamps(type: :utc_datetime)
    end

    create index(:project_roles, [:project_id])

    create table(:join_requests) do
      add :project_id, references(:projects, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :project_role_id, references(:project_roles, on_delete: :nilify_all)
      add :message, :text
      add :status, :string, null: false, default: "pending"
      add :decided_by_id, references(:users, on_delete: :nilify_all)
      add :decided_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:join_requests, [:project_id, :status])

    create unique_index(:join_requests, [:project_id, :user_id],
             where: "status = 'pending'",
             name: :join_requests_one_pending
           )

    create table(:inputs) do
      add :short_id, :string, size: 8, null: false
      add :project_id, references(:projects, on_delete: :delete_all), null: false
      add :author_id, references(:users, on_delete: :delete_all), null: false
      add :author_role, :string, null: false, default: "community"
      add :title, :string, null: false
      add :body, :text, null: false, default: ""
      add :kind, :string, null: false, default: "update"
      add :version_tag, :string
      add :changes, {:array, :map}, default: [], null: false
      add :likes_count, :integer, default: 0, null: false
      add :dislikes_count, :integer, default: 0, null: false
      add :comments_count, :integer, default: 0, null: false
      add :hot, :float, default: 0.0, null: false
      add :hidden_at, :utc_datetime
      add :search, :tsvector
      timestamps(type: :utc_datetime)
    end

    create unique_index(:inputs, [:short_id])
    create index(:inputs, [:project_id, :inserted_at])
    create index(:inputs, [:author_id, :inserted_at])
    create index(:inputs, [:inserted_at])
    create index(:inputs, [:hot])
    create index(:inputs, [:search], using: :gin)

    create constraint(:inputs, :short_id_format, check: "short_id ~ '^[a-z0-9]{8}$'")

    create table(:input_images) do
      add :input_id, references(:inputs, on_delete: :delete_all), null: false
      add :key, :string, null: false
      add :width, :integer
      add :height, :integer
      add :alt, :string
      add :position, :integer, default: 0, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:input_images, [:input_id, :position])

    create table(:comments) do
      add :input_id, references(:inputs, on_delete: :delete_all), null: false
      add :author_id, references(:users, on_delete: :delete_all), null: false
      add :parent_id, references(:comments, on_delete: :delete_all)
      add :root_id, references(:comments, on_delete: :delete_all)
      add :depth, :integer, null: false, default: 0
      add :body, :text, null: false
      add :likes_count, :integer, default: 0, null: false
      add :dislikes_count, :integer, default: 0, null: false
      add :replies_count, :integer, default: 0, null: false
      add :hidden_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:comments, [:input_id, :parent_id, :inserted_at])
    create index(:comments, [:parent_id, :inserted_at])
    create index(:comments, [:author_id])
    create index(:comments, [:root_id])

    create table(:reactions) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :subject_type, :string, null: false
      add :subject_id, :bigint, null: false
      add :value, :smallint, null: false
      timestamps(type: :utc_datetime)
    end

    # One reaction per account per item: like XOR dislike.
    create unique_index(:reactions, [:user_id, :subject_type, :subject_id])
    create index(:reactions, [:subject_type, :subject_id])
    create constraint(:reactions, :value_is_like_or_dislike, check: "value IN (-1, 1)")

    create constraint(:reactions, :subject_type_known,
             check: "subject_type IN ('project', 'input', 'comment')"
           )

    create table(:affinities, primary_key: false) do
      add :user_id, references(:users, on_delete: :delete_all), null: false, primary_key: true
      add :subject_type, :string, null: false, primary_key: true
      add :subject_id, :bigint, null: false, primary_key: true
      add :score, :float, null: false, default: 0.0
      add :updated_at, :utc_datetime, null: false
    end

    create index(:affinities, [:user_id, :subject_type, :score])

    create table(:bookmarks) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :input_id, references(:inputs, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:bookmarks, [:user_id, :input_id])

    create table(:watchlist_items) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :project_id, references(:projects, on_delete: :delete_all), null: false
      add :note, :text
      timestamps(type: :utc_datetime)
    end

    create unique_index(:watchlist_items, [:user_id, :project_id])

    create table(:spaces) do
      add :slug, :citext, null: false
      add :name, :string, null: false
      add :description, :text
      add :visibility, :string, null: false, default: "public"
      add :kind, :string, null: false, default: "community"
      add :avatar_color, :string
      add :verified, :boolean, default: false, null: false
      add :owner_id, references(:users, on_delete: :nilify_all)
      add :members_count, :integer, default: 0, null: false
      add :inputs_shared_count, :integer, default: 0, null: false
      add :topics, {:array, :string}, default: [], null: false
      add :hidden_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:spaces, [:slug])

    create table(:space_members) do
      add :space_id, references(:spaces, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :role, :string, null: false, default: "member"
      add :status, :string, null: false, default: "active"
      add :last_read_at, :map, default: %{}, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:space_members, [:space_id, :user_id])
    create index(:space_members, [:user_id])

    create table(:channels) do
      add :space_id, references(:spaces, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :topic, :string
      add :pinned, :text
      add :position, :integer, default: 0, null: false
      add :last_message_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:channels, [:space_id, :name])

    create table(:space_messages) do
      add :channel_id, references(:channels, on_delete: :delete_all), null: false
      add :author_id, references(:users, on_delete: :delete_all), null: false
      add :body, :text, null: false, default: ""
      add :shared_input_id, references(:inputs, on_delete: :nilify_all)
      add :hidden_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:space_messages, [:channel_id, :inserted_at])

    create table(:conversations) do
      add :user_a_id, references(:users, on_delete: :delete_all), null: false
      add :user_b_id, references(:users, on_delete: :delete_all), null: false
      add :last_message_at, :utc_datetime
      add :last_message_preview, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:conversations, [:user_a_id, :user_b_id])
    create index(:conversations, [:user_b_id])
    create constraint(:conversations, :ordered_pair, check: "user_a_id < user_b_id")

    create table(:direct_messages) do
      add :conversation_id, references(:conversations, on_delete: :delete_all), null: false
      add :sender_id, references(:users, on_delete: :delete_all), null: false
      add :body, :text, null: false, default: ""
      add :shared_input_id, references(:inputs, on_delete: :nilify_all)
      add :read_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:direct_messages, [:conversation_id, :inserted_at])

    create table(:notifications) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :actor_id, references(:users, on_delete: :delete_all)
      add :kind, :string, null: false
      add :data, :map, default: %{}, null: false
      add :url, :string
      add :read_at, :utc_datetime
      add :emailed_at, :utc_datetime
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:notifications, [:user_id, :inserted_at])

    create table(:reports) do
      add :reporter_id, references(:users, on_delete: :nilify_all)
      add :subject_type, :string, null: false
      add :subject_id, :bigint, null: false
      add :reason, :string, null: false
      add :details, :text
      add :status, :string, null: false, default: "open"
      add :resolved_by_id, references(:users, on_delete: :nilify_all)
      add :resolved_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:reports, [:status, :inserted_at])

    # Full-text search vectors maintained by triggers (no extra search service).
    execute(
      """
      CREATE FUNCTION projects_search_trigger() RETURNS trigger AS $$
      BEGIN
        NEW.search :=
          setweight(to_tsvector('simple', unaccent(coalesce(NEW.title, ''))), 'A') ||
          setweight(to_tsvector('english', unaccent(coalesce(NEW.pitch, ''))), 'B') ||
          setweight(to_tsvector('english', unaccent(coalesce(NEW.description, ''))), 'C');
        RETURN NEW;
      END $$ LANGUAGE plpgsql;
      """,
      "DROP FUNCTION IF EXISTS projects_search_trigger()"
    )

    execute(
      "CREATE TRIGGER projects_search_update BEFORE INSERT OR UPDATE OF title, pitch, description ON projects FOR EACH ROW EXECUTE FUNCTION projects_search_trigger()",
      "DROP TRIGGER IF EXISTS projects_search_update ON projects"
    )

    execute(
      """
      CREATE FUNCTION inputs_search_trigger() RETURNS trigger AS $$
      BEGIN
        NEW.search :=
          setweight(to_tsvector('english', unaccent(coalesce(NEW.title, ''))), 'A') ||
          setweight(to_tsvector('english', unaccent(coalesce(NEW.body, ''))), 'B') ||
          setweight(to_tsvector('simple', coalesce(NEW.short_id, '')), 'A');
        RETURN NEW;
      END $$ LANGUAGE plpgsql;
      """,
      "DROP FUNCTION IF EXISTS inputs_search_trigger()"
    )

    execute(
      "CREATE TRIGGER inputs_search_update BEFORE INSERT OR UPDATE OF title, body ON inputs FOR EACH ROW EXECUTE FUNCTION inputs_search_trigger()",
      "DROP TRIGGER IF EXISTS inputs_search_update ON inputs"
    )

    create index(:users, ["name gin_trgm_ops"], using: :gin, name: :users_name_trgm)
    create index(:users, ["username gin_trgm_ops"], using: :gin, name: :users_username_trgm)
    create index(:spaces, ["name gin_trgm_ops"], using: :gin, name: :spaces_name_trgm)
  end
end
