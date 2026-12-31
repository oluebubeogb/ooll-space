import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/ooll start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :ooll, OollWeb.Endpoint, server: true
end

config :ooll, OollWeb.Endpoint, http: [port: String.to_integer(System.get_env("PORT", "4000"))]

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :ooll, OollWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$",
        # Gettext translations
        ~r"priv/gettext/.*\.po$",
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/ooll_web/router\.ex$",
        ~r"lib/ooll_web/(controllers|live|components)/.*\.(ex|heex)$"
      ]
    ]
end

# ---------------------------------------------------------------------------
# Settings shared by every environment that may come from env vars.
# ---------------------------------------------------------------------------
env = fn key, default ->
  System.get_env(key) |> then(&if(&1 in [nil, ""], do: default, else: &1))
end

bool = fn key, default -> env.(key, to_string(default)) in ~w(true 1 yes on) end

if uploads_dir = env.("UPLOADS_DIR", nil) do
  config :ooll, :app, uploads_dir: uploads_dir
end

config :ooll, :app,
  max_upload_mb: String.to_integer(env.("MAX_UPLOAD_MB", "8")),
  public_signup: bool.("PUBLIC_SIGNUP", true),
  super_admin_email: env.("SUPER_ADMIN_EMAIL", nil)

# Optional S3-compatible storage (Cloudflare R2, MinIO, AWS S3...)
if bucket = env.("S3_BUCKET", nil) do
  config :ooll, :app,
    storage: :s3,
    s3: [
      bucket: bucket,
      endpoint: env.("S3_ENDPOINT", "https://s3.amazonaws.com"),
      region: env.("S3_REGION", "auto"),
      access_key_id: env.("S3_ACCESS_KEY_ID", nil),
      secret_access_key: env.("S3_SECRET_ACCESS_KEY", nil),
      public_url: env.("S3_PUBLIC_URL", nil)
    ]
end

# Optional OAuth sign-in (enabled only when both id + secret are set)
config :ooll, :oauth,
  google:
    if(env.("GOOGLE_CLIENT_ID", nil) && env.("GOOGLE_CLIENT_SECRET", nil),
      do: [
        client_id: env.("GOOGLE_CLIENT_ID", nil),
        client_secret: env.("GOOGLE_CLIENT_SECRET", nil)
      ]
    ),
  github:
    if(env.("GITHUB_CLIENT_ID", nil) && env.("GITHUB_CLIENT_SECRET", nil),
      do: [
        client_id: env.("GITHUB_CLIENT_ID", nil),
        client_secret: env.("GITHUB_CLIENT_SECRET", nil)
      ]
    )

config :ooll, :github_token, env.("GITHUB_TOKEN", nil)
config :ooll, :github_discovery_enabled, bool.("GITHUB_DISCOVERY_ENABLED", true)
config :ooll, :github_activity_sync_enabled, bool.("GITHUB_ACTIVITY_SYNC_ENABLED", true)
config :ooll, :github_auto_publish_enabled, bool.("GITHUB_AUTO_PUBLISH_ENABLED", true)
config :ooll, :github_discovery_batch_limit, String.to_integer(env.("GITHUB_DISCOVERY_BATCH_LIMIT", "25"))
config :ooll, :developer_valuation_enabled, bool.("DEVELOPER_VALUATION_ENABLED", true)

# Space meetings: LiveKit media server (tokens are signed by this app).
config :ooll, :meetings_enabled, bool.("MEETINGS_ENABLED", true)

config :ooll, :livekit,
  url: env.("LIVEKIT_URL", nil),
  api_key: env.("LIVEKIT_API_KEY", nil),
  api_secret: env.("LIVEKIT_API_SECRET", nil),
  room_prefix: env.("LIVEKIT_ROOM_PREFIX", "ooll"),
  turn_url: env.("TURN_URL", nil),
  turn_username: env.("TURN_USERNAME", nil),
  turn_credential: env.("TURN_CREDENTIAL", nil)

# Phone OTP through Termii (disabled by default; seam only)
config :ooll, :termii,
  enabled: bool.("TERMII_ENABLED", false),
  api_key: env.("TERMII_API_KEY", nil),
  sender_id: env.("TERMII_SENDER_ID", "ooll"),
  base_url: env.("TERMII_BASE_URL", "https://api.ng.termii.com")

# Optional LLM genre classifier (any OpenAI-compatible chat completions API)
config :ooll, :llm,
  enabled: System.get_env("LLM_API_KEY") not in [nil, ""],
  base_url: env.("LLM_BASE_URL", "https://api.openai.com/v1"),
  api_key: env.("LLM_API_KEY", nil),
  model: env.("LLM_MODEL", "gpt-4o-mini")

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :ooll, Ooll.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    ssl: bool.("DATABASE_SSL", false),
    socket_options: maybe_ipv6

  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret (or `openssl rand -base64 48`)
      """

  host = env.("PHX_HOST", "ooll.space")
  scheme = env.("PHX_SCHEME", "https")
  url_port = String.to_integer(env.("PHX_URL_PORT", if(scheme == "https", do: "443", else: "80")))

  extra_origins =
    env.("CHECK_ORIGIN_EXTRA", "")
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)

  config :ooll, :dns_cluster_query, env.("DNS_CLUSTER_QUERY", nil)

  config :ooll, OollWeb.Endpoint,
    url: [host: host, port: url_port, scheme: scheme],
    http: [ip: {0, 0, 0, 0, 0, 0, 0, 0}],
    check_origin: ["//#{host}", "//www.#{host}" | extra_origins],
    secret_key_base: secret_key_base

  config :ooll, :trust_proxy, bool.("TRUST_PROXY", true)

  # ---------------- Email over SMTP ----------------
  if smtp_host = env.("SMTP_HOST", nil) do
    port = String.to_integer(env.("SMTP_PORT", "587"))
    ssl? = bool.("SMTP_SSL", port == 465)
    tls = env.("SMTP_TLS", if(ssl?, do: "never", else: "if_available")) |> String.to_atom()
    auth = env.("SMTP_AUTH", "if_available") |> String.to_atom()

    tls_options = [
      verify: if(bool.("SMTP_TLS_VERIFY", true), do: :verify_peer, else: :verify_none),
      cacerts: :public_key.cacerts_get(),
      server_name_indication: String.to_charlist(smtp_host),
      depth: 99,
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    config :ooll, Ooll.Mailer,
      adapter: Swoosh.Adapters.SMTP,
      relay: smtp_host,
      port: port,
      username: env.("SMTP_USERNAME", nil),
      password: env.("SMTP_PASSWORD", nil),
      ssl: ssl?,
      sockopts: if(ssl?, do: tls_options, else: []),
      tls: tls,
      tls_options: tls_options,
      auth: auth,
      retries: 2,
      no_mx_lookups: true
  else
    # No SMTP configured: log emails instead of crashing (see DEPLOY.md)
    config :ooll, Ooll.Mailer, adapter: Swoosh.Adapters.Logger, level: :info
  end

  config :ooll, :app,
    from_email: {env.("SMTP_FROM_NAME", "ooll.space"), env.("SMTP_FROM", "hello@#{host}")}
end
