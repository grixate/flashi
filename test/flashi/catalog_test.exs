defmodule Flashi.CatalogTest do
  use Flashi.DataCase, async: true

  alias Flashi.Accounts.User
  alias Flashi.Catalog
  alias Flashi.Catalog.Category
  alias Flashi.Catalog.ListingRevision
  alias Flashi.Repo

  test "create_listing persists a listing and moves it through basic moderation" do
    user = user_fixture()
    category = category_fixture()

    assert {:ok, listing} =
             Catalog.create_listing(user, %{
               "category_id" => category.id,
               "title" => "MacBook Air M3",
               "description" => "Почти новый ноутбук для ежедневной работы",
               "price" => "120000",
               "price_type" => "fixed",
               "condition" => "like_new",
               "city" => "moscow",
               "district" => "Тверской"
             })

    reloaded_listing = Catalog.get_listing(listing.id)

    assert reloaded_listing.title == "MacBook Air M3"
    assert reloaded_listing.price == 12_000_000
    assert reloaded_listing.status == :active
    assert reloaded_listing.approved_at
    assert reloaded_listing.expires_at
  end

  test "blocked keywords are flagged by moderation" do
    user = user_fixture(%{email: "flagged@example.com"})
    category = category_fixture(%{slug: "restricted"})

    assert {:ok, listing} =
             Catalog.create_listing(user, %{
               "category_id" => category.id,
               "title" => "Пистолет",
               "description" => "Старинный пистолет",
               "price" => "1000",
               "price_type" => "fixed",
               "condition" => "used",
               "city" => "moscow"
             })

    assert Catalog.get_listing(listing.id).status == :flagged
  end

  test "suspicious contact signals are flagged with heuristic moderation details" do
    user = user_fixture(%{email: "heuristic-flagged@example.com"})
    category = category_fixture(%{slug: "heuristic-flagged"})

    assert {:ok, listing} =
             Catalog.create_listing(user, %{
               "category_id" => category.id,
               "title" => "PS5!!! ПИШИТЕ СРОЧНО!!!",
               "description" => "Пишите в Telegram @flashdeal и смотрите https://t.me/flashdeal",
               "price" => "1000",
               "price_type" => "fixed",
               "condition" => "used",
               "city" => "moscow"
             })

    reloaded_listing = Catalog.get_listing(listing.id)

    assert reloaded_listing.status == :flagged
    assert reloaded_listing.moderation_result["risk_level"] == "high"

    assert Enum.any?(
             reloaded_listing.moderation_result["signals"],
             &(&1["code"] == "direct_contact")
           )
  end

  test "update_listing_price changes only the price for editable listings" do
    user = user_fixture(%{email: "price-update@example.com"})
    listing = active_listing_fixture(user, %{price: 11_500_00})

    assert {:ok, updated_listing} =
             Catalog.update_listing_price(listing, %{"price" => "18900"}, actor: user)

    assert updated_listing.price == 1_890_000
    assert updated_listing.title == listing.title
    assert Repo.aggregate(ListingRevision, :count, :id) == 0
  end

  test "submit_listing_revision updates active listings after moderation" do
    user = user_fixture(%{email: "revision-approve@example.com"})
    listing = active_listing_fixture(user)

    assert {:ok, revision} =
             Catalog.submit_listing_revision(
               listing,
               %{
                 "title" => "MacBook Air M3 16/512",
                 "description" => "Добавил оригинальный чехол и коробку"
               },
               actor: user
             )

    stored_listing = Catalog.get_listing(listing.id)
    stored_revision = Catalog.get_listing_revision(revision.id)

    assert stored_listing.title == "MacBook Air M3 16/512"
    assert stored_listing.description == "Добавил оригинальный чехол и коробку"
    assert stored_revision.status == :approved
  end

  test "submit_listing_revision rejects blocked content and keeps live content intact" do
    user = user_fixture(%{email: "revision-reject@example.com"})
    listing = active_listing_fixture(user)

    assert {:ok, revision} =
             Catalog.submit_listing_revision(
               listing,
               %{
                 "title" => "Пистолет",
                 "description" => "Старинный коллекционный предмет"
               },
               actor: user
             )

    stored_listing = Catalog.get_listing(listing.id)
    stored_revision = Catalog.get_listing_revision(revision.id)

    assert stored_listing.title == listing.title
    assert stored_listing.description == listing.description
    assert stored_revision.status == :rejected
  end

  test "track_listing_view increments view_count for non-owner active views" do
    seller = user_fixture(%{email: "seller-view@example.com"})
    viewer = user_fixture(%{email: "viewer@example.com"})
    listing = active_listing_fixture(seller, %{view_count: 2})

    assert {:ok, updated_listing} = Catalog.track_listing_view(listing, viewer: viewer)
    assert updated_listing.view_count == 3

    assert {:ok, unchanged_listing} = Catalog.track_listing_view(updated_listing, viewer: seller)
    assert unchanged_listing.view_count == 3
  end

  test "record_share_event writes analytics and increments share count" do
    seller = user_fixture(%{email: "seller-share@example.com"})
    sharer = user_fixture(%{email: "sharer@example.com"})
    listing = active_listing_fixture(seller)

    assert {:ok, updated_listing} =
             Catalog.record_share_event(listing, "copy_link", actor: sharer)

    assert updated_listing.share_count == 1
    assert Repo.aggregate(Flashi.Catalog.ShareEvent, :count, :id) == 1
  end

  test "repost_listing duplicates expired listing and increments repost count on the source" do
    user = user_fixture(%{email: "repost@example.com"})
    listing = expired_listing_fixture(user, %{repost_count: 1})

    assert {:ok, reposted_listing} = Catalog.repost_listing(listing, actor: user)

    source_listing = Catalog.get_listing(listing.id)

    assert reposted_listing.id != listing.id
    assert reposted_listing.original_listing_id == listing.id
    assert reposted_listing.status == :active
    assert source_listing.repost_count == 2
  end

  defp user_fixture(attrs \\ %{}) do
    base_attrs = %{
      email: "catalog-user@example.com",
      display_name: "Catalog User",
      city: "moscow",
      notification_preferences: Flashi.Accounts.default_notification_preferences()
    }

    %User{}
    |> User.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end

  defp category_fixture(attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      name: "Test Category #{unique}",
      slug: "test-category-#{unique}",
      icon: "📦",
      sort_order: unique
    }

    %Category{}
    |> Category.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end

  defp active_listing_fixture(user, attrs \\ %{}) do
    category = category_fixture()
    approved_at = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    expires_at = DateTime.add(approved_at, 86_400, :second)

    base_attrs = %{
      user_id: user.id,
      category_id: category.id,
      title: "MacBook Air M3",
      description: "Почти новый ноутбук",
      price: 9_900_00,
      price_type: :fixed,
      condition: :like_new,
      city: "moscow",
      status: :active,
      approved_at: approved_at,
      expires_at: expires_at
    }

    %Flashi.Catalog.Listing{}
    |> Flashi.Catalog.Listing.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end

  defp expired_listing_fixture(user, attrs) do
    approved_at = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    expires_at = DateTime.add(approved_at, -3_600, :second)

    active_listing_fixture(
      user,
      Map.merge(%{status: :expired, approved_at: approved_at, expires_at: expires_at}, attrs)
    )
  end
end
