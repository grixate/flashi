defmodule FlashiWeb.PageControllerTest do
  use FlashiWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")

    html = html_response(conn, 200)

    assert html =~ "Категории"
    assert html =~ "Здесь пока пусто"
  end
end
