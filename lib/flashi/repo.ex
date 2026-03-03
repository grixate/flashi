defmodule Flashi.Repo do
  use Ecto.Repo,
    otp_app: :flashi,
    adapter: Ecto.Adapters.Postgres
end
