defmodule FlashiWeb.HealthController do
  use FlashiWeb, :controller

  def show(conn, _params) do
    json(conn, Flashi.health_payload())
  end
end
