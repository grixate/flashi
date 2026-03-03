FROM hexpm/elixir:1.19.5-erlang-28.0-debian-bookworm-20250224

RUN apt-get update && \
    apt-get install -y --no-install-recommends build-essential git curl postgresql-client && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app

RUN mix local.hex --force && mix local.rebar --force

COPY mix.exs mix.lock* ./
COPY config ./config

RUN mix deps.get

COPY . .

CMD ["mix", "phx.server"]
