# Flashi

Flashi is now a staged Phoenix LiveView MVP with:

- Phoenix LiveView + Tailwind/esbuild asset pipeline
- PostgreSQL + Ecto
- Oban job processing
- Meilisearch, MinIO, and Caddy local containers via Docker Compose
- Auth flows for email magic links and dev admin access
- Listing lifecycle, revisions, sharing, and boost payments
- Real-time chats, notifications, follows, saved searches, and trust flows
- Admin moderation, reports, appeals, and audit tooling

## Local development

1. Run `mix setup` to fetch dependencies, create the database, migrate, and seed.
2. Start Phoenix with `mix phx.server` or `iex -S mix phx.server`.
3. Visit [`http://localhost:4000`](http://localhost:4000).

## Docker stack

1. Copy `.env.example` to `.env` if you want to customize credentials.
2. Run `docker compose up --build`.
3. Phoenix will be available on port `4000`, Meilisearch on `7700`, MinIO on `9000`, and the MinIO console on `9001`.

## Current implementation scope

- The main MVP web surface is implemented in LiveView and currently covers feed, search, listings, chats, profiles, settings, notifications, trust flows, admin moderation, and boost payments.
- Moderation is heuristic-driven today. The Bumblebee/Ortex ML layer from the longer roadmap is not implemented yet.
- Search infrastructure containers are present, but the production search adapter layer is still intentionally thin and the app remains usable without a separate search service.
- `/up` returns a JSON health response for local checks and container orchestration.
- The first operational runbook is in [docs/production_runbook.md](./docs/production_runbook.md).

Ready to run in production? Please [check our deployment guides](https://hexdocs.pm/phoenix/deployment.html).
