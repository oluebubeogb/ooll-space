# ooll.space

Where African builders show what they're building, one **input** at a time.
Projects and ideas (tech or not), daily inputs with photos and `+`/`-` change lines,
endless threads, genres inferred from the pitch and the discussion, Spaces and DMs,
a talent view for investors, and a "what my team shipped" view for leads.

**Stack:** Elixir 1.18 / OTP 27, Phoenix 1.8 LiveView, Ecto + PostgreSQL (17),
Oban (jobs on Postgres, no Redis), Phoenix PubSub + Presence, Tailwind v4 + hand-written
design system, Swoosh SMTP, `image`/libvips for uploads, MDEx + HtmlSanitizeEx for markdown,
Hammer rate limits, Assent OAuth (optional).

## Run locally

Requirements: Elixir 1.18+, Erlang/OTP 27, PostgreSQL 15+ (user `postgres`/`postgres` on localhost by default).

```sh
mix setup            # deps, DB, migrations, assets
mix ooll.demo        # optional: demo people, projects, inputs, threads, Spaces, DMs
mix phx.server       # http://localhost:4000
```

Demo logins: `kemi@demo.ooll.space` / `demo-password-2026` (any demo user works, e.g. `tunde@…`).
Sent emails show up at <http://localhost:4000/dev/mailbox>.

## Quality checks

```sh
mix test                          # 136 tests
mix format --check-formatted
mix compile --warnings-as-errors
mix credo
```

## Where things live

| Area | Code |
|---|---|
| Projects, roles, join requests, discover | `lib/ooll/projects.ex` |
| Inputs (short ids, images, changes, heatmap) | `lib/ooll/inputs.ex`, `lib/ooll/short_id.ex`, `lib/ooll/media.ex` |
| Threads (endless nesting) | `lib/ooll/threads.ex`, `lib/ooll_web/live/comment_tree.ex` |
| +/- reactions (one per account, live counts) | `lib/ooll/reactions.ex` |
| Feeds: For you / Trending / New, affinity | `lib/ooll/feeds.ex`, `lib/ooll/ranking.ex` |
| Genre inference (keyword baseline, optional LLM) | `lib/ooll/genres*`, `lib/ooll/genres/classifier.ex` |
| GitHub stats + link previews | `lib/ooll/link_meta.ex`, `lib/ooll/workers/workers.ex` |
| Spaces, channels, Presence; DMs | `lib/ooll/spaces.ex`, `lib/ooll/messages.ex` |
| Teams ("what my team shipped") | `lib/ooll/orgs.ex` |
| Notifications + rate-limited emails | `lib/ooll/notifications.ex`, `lib/ooll/emails.ex` |
| Moderation, verification, admin | `lib/ooll/moderation.ex`, `lib/ooll_web/live/admin_live.ex` |
| GitHub developer discovery, import, claiming | `lib/ooll/github/`, `lib/ooll_web/live/profile_live.ex`, `/admin/developer-discovery` |
| Design system | `assets/css/ooll.css`, `assets/css/app.css`, `lib/ooll_web/components/` |

## Deploy

See [DEPLOY.md](DEPLOY.md) (Coolify on a VPS, or plain Docker Compose).
