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
| Space meetings: audio, screen share, scheduling, Input sharing | `lib/ooll/meetings.ex`, `lib/ooll/live_kit.ex`, `lib/ooll_web/live/meeting_live.ex`, `/m/:code` |
| Notifications + rate-limited emails | `lib/ooll/notifications.ex`, `lib/ooll/emails.ex` |
| Moderation, verification, admin | `lib/ooll/moderation.ex`, `lib/ooll_web/live/admin_live.ex` |
| GitHub developer discovery, import, claiming | `lib/ooll/github/`, `lib/ooll_web/live/profile_live.ex`, `/admin/developer-discovery` |
| Design system | `assets/css/ooll.css`, `assets/css/app.css`, `lib/ooll_web/components/` |

## Space meetings

Members can start instant audio meetings and schedule meetings inside a Space. Meetings run on a
LiveKit server (`LIVEKIT_URL`, `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET`). Each meeting has a short
URL code, for example `/m/7yt68nn13`. The platform admin turns video on or off at **Admin → Meetings**.
Space admins set starter roles, start mode, screen share and the participant cap, but do not see a
video checkbox. Members can raise a hand, hosts can lock the room, mute everyone and end the call.
Scheduled meetings send a reminder 15 minutes before they start. Inputs can be pinned from the
meeting room, from Space chat, or from an Input page, then focused for everyone.

## Deploy

See [DEPLOY.md](DEPLOY.md) (Coolify on a VPS, or plain Docker Compose).
