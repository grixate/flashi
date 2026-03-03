defmodule FlashiWeb.FeedLiveTest do
  use FlashiWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  @tag :edge
  test "feed renders the empty state and offline banner for guests", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/")

    assert html =~ "Категории"
    assert html =~ "Здесь пока пусто"
    assert html =~ "network-status-banner"
  end
end
