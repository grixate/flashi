defmodule FlashiWeb.PageControllerTest do
  use FlashiWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Flashi MVP"
  end
end
