defmodule FlashiWeb.ShellLiveTest do
  use FlashiWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Flashi.Accounts.User
  alias Flashi.Catalog.Category
  alias Flashi.Repo
  alias FlashiWeb.UserAuth

  test "authenticated user can submit the listing form", %{conn: conn} do
    user = user_fixture()
    category = category_fixture()
    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

    {:ok, view, _html} = live(conn, ~p"/listings/new")

    form_data = %{
      "category_id" => category.id,
      "title" => "Sony WH-1000XM5",
      "description" => "Полный комплект и отличное состояние",
      "price" => "24900",
      "price_type" => "fixed",
      "condition" => "like_new",
      "city" => "moscow",
      "district" => "Хамовники"
    }

    render_submit(view, "save_listing", %{"listing" => form_data})
    {redirected_path, flash} = assert_redirect(view)
    assert redirected_path =~ ~r|^/listings/.+/pending$|
    assert flash["info"] == "Объявление отправлено на модерацию."
  end

  test "feed page renders persisted active listings", %{conn: conn} do
    user = user_fixture(%{email: "feed@example.com"})
    category = category_fixture()

    {:ok, _listing} =
      Flashi.Catalog.create_listing(user, %{
        "category_id" => category.id,
        "title" => "DJI Osmo Pocket 3",
        "description" => "Камера для контента и поездок",
        "price" => "47500",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    conn = get(conn, ~p"/")

    assert html_response(conn, 200) =~ "DJI Osmo Pocket 3"
  end

  defp user_fixture(attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      email: "live-user-#{unique}@example.com",
      display_name: "Live User #{unique}",
      city: "moscow",
      notification_preferences: Flashi.Accounts.default_notification_preferences()
    }

    %User{}
    |> User.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end

  defp category_fixture do
    unique = System.unique_integer([:positive])

    %Category{}
    |> Category.changeset(%{
      name: "Live Category #{unique}",
      slug: "live-category-#{unique}",
      icon: "📦",
      sort_order: unique
    })
    |> Repo.insert!()
  end
end
