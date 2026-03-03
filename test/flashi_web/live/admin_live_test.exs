defmodule FlashiWeb.AdminLiveTest do
  use FlashiWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Flashi.TestSupport.FixtureFactory

  alias FlashiWeb.UserAuth

  @tag :edge
  test "non-admins cannot access the admin page", %{conn: conn} do
    user = user_fixture()
    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin")
  end

  @tag :edge
  test "invalid admin query params normalize safely", %{conn: conn} do
    admin = admin_user_fixture()
    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(admin)

    {:ok, _view, html} = live(conn, ~p"/admin?panel=unknown&queue=weird&signal=nope")

    assert html =~ "Панели админки"
    assert html =~ "Ручная модерация"
  end
end
