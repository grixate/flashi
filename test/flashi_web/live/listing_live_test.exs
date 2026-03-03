defmodule FlashiWeb.ListingLiveTest do
  use FlashiWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Flashi.TestSupport.FixtureFactory

  alias FlashiWeb.UserAuth

  @tag :edge
  test "invalid listing ids render a safe not found state", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/listings/not-a-uuid")

    assert html =~ "Объявление не найдено."
  end

  @tag :edge
  test "non-owners do not see boost payment management on listing pages", %{conn: conn} do
    seller = user_fixture()
    buyer = user_fixture(%{email: "listing-buyer@example.com"})
    listing = active_listing_fixture(seller)
    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, _view, html} = live(conn, ~p"/listings/#{listing.id}")

    refute html =~ "Поднять карточку в ленте"
    refute html =~ "Последние платежи"
  end
end
