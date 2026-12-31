# Deploying ooll.space (VPS + Coolify)

The repo ships a multi-stage `Dockerfile` (non-root release image, ~170 MB), a
`docker-compose.yml` (app + Postgres 17, named volumes, healthchecks) and `.env.example`.
On start the container runs migrations automatically (`bin/server` → `Ooll.Release.migrate/0`),
then serves on port **4000**. `GET /health` returns `{"status":"ok","db":"ok"}` (503 if the DB is down).

## Option A: Coolify, Docker Compose (app + bundled Postgres) — recommended

1. Push this folder to a Git repo (GitHub/GitLab/Gitea) that Coolify can reach.
2. In Coolify: **Projects → + New → Resource → Public/Private repository**, pick the repo and
   choose the **Docker Compose** build pack. Compose file: `/docker-compose.yml`.
3. **Environment variables** (Coolify reads them from the compose file; fill these in):
   - `SECRET_KEY_BASE` — `openssl rand -base64 48`
   - `POSTGRES_PASSWORD` — any long random string
   - `PHX_HOST=ooll.space`
   - `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`
   - `SUPER_ADMIN_EMAIL` — your email; it becomes admin when you register
4. **Domains:** on the `app` service set the domain to `https://ooll.space:4000`
   (the `:4000` tells Coolify's Traefik which container port to route to; the public URL stays `https://ooll.space`).
   Add `https://www.ooll.space:4000` too if you want www.
5. DNS: an `A` record for `ooll.space` (and `www`) pointing at the VPS IP. Coolify issues Let's Encrypt certificates.
6. **Deploy.** Watch the logs for `Migrations already up` / `Running OollWeb.Endpoint`. The healthcheck turns green in ~30 s.
7. Register with your `SUPER_ADMIN_EMAIL`, confirm via the email, log in → `/admin` is available.

Persistent data lives in two named volumes: `db` (Postgres) and `uploads` (images). Back them up
(Coolify → the resource → **Backups** for the database; snapshot the `uploads` volume or switch to S3).

## Option B: Coolify Dockerfile build pack + Coolify-managed Postgres

1. Coolify → **+ New → Database → PostgreSQL 17**. Copy its *internal* connection URL.
2. **+ New → Resource → repository**, build pack **Dockerfile**, port **4000**, domain `https://ooll.space`.
3. Env: `DATABASE_URL=postgres://…` (the internal URL; `postgres://` and `ecto://` both work),
   `SECRET_KEY_BASE`, `PHX_HOST`, SMTP vars, `SUPER_ADMIN_EMAIL`.
4. Add a **persistent storage** mount: destination `/data/uploads`.
5. Health check path: `/health`, port 4000. Deploy.

## Plain Docker Compose (no Coolify)

```sh
cp .env.example .env     # fill SECRET_KEY_BASE, POSTGRES_PASSWORD, SMTP_*
docker compose up -d --build
# put Caddy/Traefik/nginx in front for TLS, proxying to the app container's port 4000
```

Try it on your laptop without TLS:

```sh
SECRET_KEY_BASE=$(openssl rand -base64 48) POSTGRES_PASSWORD=dev \
  docker compose -f docker-compose.yml -f docker-compose.local.yml up -d --build
open http://localhost:4000
```

## Space meetings, LiveKit and TURN (ooll-coturn)

Meetings use a LiveKit server for audio, screen share and optional camera. The app signs room tokens
itself and never proxies media. Set `LIVEKIT_URL` (for example `wss://livekit.ooll.space`),
`LIVEKIT_API_KEY` and `LIVEKIT_API_SECRET` to match the LiveKit server config.

Platform admin controls live at **Admin → Meetings**: turn video (camera) on or off for every Space,
and run the LiveKit health check. Space admins do not see a video switch. Keep `MEETINGS_ENABLED=false`
to hide meeting buttons everywhere.

For strict networks, run coturn as `ooll-coturn` and expose the TURN port:

```yaml
  ooll-coturn:
    image: coturn/coturn:latest
    restart: unless-stopped
    command: >
      -n --realm=ooll.space --fingerprint --lt-cred-mev --no-cli
      --listening-port=3478 --min-port=49160 --max-port=49200
      --user=ooll:CHANGE_ME --external-ip=YOUR_VPS_IP
    ports:
      - "3478:3478/udp"
      - "3478:3478/tcp"
      - "49160-49200:49160-49200/udp"
```

Then set `TURN_URL=turn:turn.ooll.space:3478`, `TURN_USERNAME` and `TURN_CREDENTIAL` on the app.
Open the TURN and relay ports in the VPS firewall. Admin → Meetings shows whether TURN is set.
Reminders email members 15 minutes before a scheduled meeting.

## Behind Traefik (what's already handled)

- `force_ssl` with `rewrite_on: [:x_forwarded_proto]` → HTTPS redirects/HSTS work behind the proxy;
  `localhost` is excluded so container healthchecks still pass.
- `OollWeb.Plugs.ProxyHeaders` takes the client IP from `X-Real-Ip`/`X-Forwarded-For` (for rate limits)
  when `TRUST_PROXY=true` (default). Set it to `false` if the app is ever exposed directly.
- LiveView websockets: `check_origin` allows `//PHX_HOST` and `//www.PHX_HOST`; add more with
  `CHECK_ORIGIN_EXTRA=//other.example.com`.

## Day-2 operations (Coolify → the app container → Terminal, or `docker compose exec app …`)

```sh
bin/migrate                          # run migrations by hand (they also run on every start)
bin/make_admin you@example.com       # promote an existing account
bin/seed_demo                        # OPTIONAL demo content — only on an empty, non-production DB
bin/ooll remote                      # IEx shell into the running node
```

Set `RUN_MIGRATIONS=false` to skip the automatic migration on start (e.g. when running several replicas).

## Environment variables

| Variable | Required | Default | Notes |
|---|---|---|---|
| `SECRET_KEY_BASE` | yes | — | 64+ chars, `openssl rand -base64 48` |
| `DATABASE_URL` | yes* | bundled `db` | *compose builds it from `POSTGRES_PASSWORD` |
| `POSTGRES_PASSWORD` | compose | — | password for the bundled Postgres |
| `PHX_HOST` | yes | `ooll.space` | public host for URLs, OG tags, origin checks |
| `PHX_SCHEME` / `PHX_URL_PORT` | no | `https` / `443` | |
| `PORT` | no | `4000` | container port |
| `POOL_SIZE` | no | `10` | DB connections |
| `DATABASE_SSL` | no | `false` | `true` for managed DBs that require TLS |
| `SMTP_HOST` … `SMTP_FROM_NAME` | for email | — | without `SMTP_HOST` emails are logged, not sent |
| `SMTP_SSL` / `SMTP_TLS` / `SMTP_TLS_VERIFY` | no | auto | port 465 → implicit SSL; 587 → STARTTLS |
| `SUPER_ADMIN_EMAIL` | no | — | becomes admin on registration |
| `PUBLIC_SIGNUP` | no | `true` | `false` hides registration |
| `TRUST_PROXY` | no | `true` | trust X-Forwarded-* from Traefik |
| `CHECK_ORIGIN_EXTRA` | no | — | comma-separated extra origins |
| `UPLOADS_DIR` | no | `/data/uploads` | mount a volume here |
| `MAX_UPLOAD_MB` | no | `8` | per image |
| `S3_*` | no | — | S3/R2/MinIO instead of the local volume |
| `GOOGLE_CLIENT_ID/SECRET`, `GITHUB_CLIENT_ID/SECRET` | no | — | OAuth buttons appear when set. Callback: `https://ooll.space/auth/<google|github>/callback` |
| `GITHUB_TOKEN` | no | — | higher GitHub API limits for repo stats and developer discovery |
| `GITHUB_DISCOVERY_ENABLED` | no | `true` | set `false` to turn off GitHub developer discovery and claiming |
| `GITHUB_DISCOVERY_BATCH_LIMIT` | no | `25` | maximum candidates per discovery run |
| `LLM_API_KEY`, `LLM_BASE_URL`, `LLM_MODEL` | no | — | optional LLM genre classifier |
| `TERMII_ENABLED`, `TERMII_API_KEY` | no | `false` | phone OTP seam (not wired into sign-up yet) |
| `MEETINGS_ENABLED` | no | `true` | set `false` to hide Space meeting buttons |
| `LIVEKIT_URL`, `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET` | for meetings | — | LiveKit media server; without these the meeting page shows a setup notice |
| `LIVEKIT_ROOM_PREFIX` | no | `ooll` | prefix for server-generated room names |
| `TURN_URL`, `TURN_USERNAME`, `TURN_CREDENTIAL` | no | — | optional TURN relay (e.g. coturn) for strict networks; set `TURN_URL=turn:turn.ooll.space:3478` |
| `RUN_MIGRATIONS` | no | `true` | migrate on start |
