# Flashi

Stage 0 foundation for the Flashi MVP is now bootstrapped as a Phoenix LiveView app with:

- Phoenix LiveView + Tailwind/esbuild asset pipeline
- PostgreSQL + Ecto
- Oban job processing
- Meilisearch, MinIO, and Caddy local containers via Docker Compose
- Foundational schemas for users, auth tokens, categories, listings, and analytics events
- Placeholder route surface for the planned MVP pages and integrations

## Local development

1. Run `mix setup` to fetch dependencies, create the database, migrate, and seed.
2. Start Phoenix with `mix phx.server` or `iex -S mix phx.server`.
3. Visit [`http://localhost:4000`](http://localhost:4000).

## Docker stack

1. Copy `.env.example` to `.env` if you want to customize credentials.
2. Run `docker compose up --build`.
3. Phoenix will be available on port `4000`, Meilisearch on `7700`, MinIO on `9000`, and the MinIO console on `9001`.

## Current implementation scope

- The route and channel skeletons are in place for the planned MVP surface area.
- Authentication providers, listing workflows, chat persistence, payments, and moderation are scaffolded but not fully implemented yet.
- `/up` returns a JSON health response for local checks and container orchestration.

Ready to run in production? Please [check our deployment guides](https://hexdocs.pm/phoenix/deployment.html).
