# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :ooll, :scopes,
  user: [
    default: true,
    module: Ooll.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:user, :id],
    schema_key: :user_id,
    schema_type: :id,
    schema_table: :users,
    test_data_fixture: Ooll.AccountsFixtures,
    test_setup_helper: :register_and_log_in_user
  ]

config :ooll,
  ecto_repos: [Ooll.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
config :ooll, OollWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: OollWeb.ErrorHTML, json: OollWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Ooll.PubSub,
  live_view: [signing_salt: "/V6t9CWY"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :ooll, Ooll.Mailer, adapter: Swoosh.Adapters.Local

config :ooll, Oban,
  engine: Oban.Engines.Basic,
  repo: Ooll.Repo,
  queues: [default: 10, media: 4, genres: 2, fetch: 4, mailers: 5, github: 2],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7},
    {Oban.Plugins.Lifeline, rescue_after: :timer.minutes(30)},
    {Oban.Plugins.Cron,
     crontab: [
       {"*/30 * * * *", Ooll.Workers.RefreshLinks},
       {"17 * * * *", Ooll.Workers.ReclassifyStale},
       {"0 4 * * *", Ooll.Workers.PruneAffinities},
       {"15 5 * * *", Ooll.Workers.GitHubDiscoveryCron},
       {"0 3 * * *", Ooll.Workers.GitHubProfileRefresh},
       {"0 */12 * * *", Ooll.Workers.GitHubActivityRefresh},
       {"40 4 * * *", Ooll.Workers.GitHubClaimCleanup},
       {"30 3 * * *", Ooll.Workers.ValuationRefresh}
     ]}
  ]

# Product settings (overridable at runtime, see config/runtime.exs)
config :ooll, :app,
  name: "ooll.space",
  from_email: {"ooll.space", "hello@ooll.space"},
  uploads_dir: Path.expand("../priv/uploads", __DIR__),
  storage: :local,
  max_upload_mb: 8,
  max_images_per_input: 10,
  public_signup: true

config :ooll, :oauth, google: nil, github: nil
config :ooll, :termii, enabled: false
config :ooll, :llm, enabled: false
config :ooll, :github_token, nil

# GitHub developer discovery (manual admin import, unclaimed profiles, claiming)
config :ooll, :github_discovery_enabled, true
config :ooll, :github_activity_sync_enabled, true
config :ooll, :github_auto_publish_enabled, true
config :ooll, :github_discovery_batch_limit, 25

# Developer valuation (Profile -> Developer Valuation). Premium reads users.premium_until.
config :ooll, :developer_valuation_enabled, true

# Space meetings (audio + screen share through LiveKit). LIVEKIT_* comes from runtime.exs.
config :ooll, :meetings_enabled, true
config :ooll, :livekit,
  url: nil,
  api_key: nil,
  api_secret: nil,
  room_prefix: "ooll",
  turn_url: nil,
  turn_username: nil,
  turn_credential: nil

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  ooll: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  ooll: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
