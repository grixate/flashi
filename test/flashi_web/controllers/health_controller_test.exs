defmodule FlashiWeb.HealthControllerTest do
  use FlashiWeb.ConnCase

  test "GET /up", %{conn: conn} do
    conn = get(conn, ~p"/up")

    assert %{"app" => "flashi", "status" => "ok"} = json_response(conn, 200)
  end
end
