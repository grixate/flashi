defmodule Flashi.NotificationsTest do
  use Flashi.DataCase, async: true

  alias Flashi.Accounts
  alias Flashi.Accounts.User
  alias Flashi.Catalog
  alias Flashi.Catalog.Category
  alias Flashi.Messaging
  alias Flashi.Notifications
  alias Flashi.Repo

  test "flash interest and new messages create notifications for the opposite party" do
    seller = user_fixture(%{email: "seller-notify@example.com", display_name: "Seller Notify"})
    buyer = user_fixture(%{email: "buyer-notify@example.com", display_name: "Buyer Notify"})
    category = category_fixture()
    listing = listing_fixture(seller, category)
    Notifications.mark_all_read(seller)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)

    seller_notifications = Notifications.list_notifications(seller)

    assert Notifications.unread_count(seller) == 1
    assert hd(seller_notifications).title == "Новый интерес"

    Notifications.mark_all_read(seller)
    assert Notifications.unread_count(seller) == 0

    assert {:ok, _message} =
             Messaging.create_message(conversation, seller, %{
               "body" => "Могу встретиться вечером"
             })

    buyer_notifications = Notifications.list_notifications(buyer)

    assert Notifications.unread_count(buyer) == 1
    assert hd(buyer_notifications).title == "Новое сообщение"
  end

  test "listing moderation and expiration create seller lifecycle notifications" do
    seller =
      user_fixture(%{email: "seller-lifecycle@example.com", display_name: "Lifecycle Seller"})

    category = category_fixture()

    approved_listing = listing_fixture(seller, category)

    assert Enum.any?(Notifications.list_notifications(seller), &(&1.type == :listing_approved))

    Notifications.mark_all_read(seller)

    assert {:ok, _expired_listing} = Catalog.expire_listing(approved_listing)

    notifications_after_expiry = Notifications.list_notifications(seller)
    assert hd(notifications_after_expiry).type == :listing_expired
    assert Notifications.unread_count(seller) == 1

    Notifications.mark_all_read(seller)

    {:ok, flagged_listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Пистолет",
        "description" => "Коллекционный пистолет",
        "price" => "5000",
        "price_type" => "fixed",
        "condition" => "used",
        "city" => "moscow"
      })

    assert Catalog.get_listing!(flagged_listing.id).status == :flagged
    assert hd(Notifications.list_notifications(seller)).type == :listing_flagged
  end

  test "listing revision outcomes create seller notifications" do
    seller =
      user_fixture(%{
        email: "seller-revision-notify@example.com",
        display_name: "Revision Seller"
      })

    category = category_fixture()
    listing = listing_fixture(seller, category)

    Notifications.mark_all_read(seller)

    assert {:ok, approved_revision} =
             Catalog.submit_listing_revision(
               listing,
               %{
                 "title" => "Fujifilm X100V Black Edition",
                 "description" => "Добавил запасной аккумулятор и защитный фильтр"
               },
               actor: seller
             )

    assert Catalog.get_listing_revision(approved_revision.id).status == :approved
    assert hd(Notifications.list_notifications(seller)).type == :listing_revision_approved

    Notifications.mark_all_read(seller)

    refreshed_listing = Catalog.get_listing!(listing.id)

    assert {:ok, rejected_revision} =
             Catalog.submit_listing_revision(
               refreshed_listing,
               %{
                 "title" => "Пистолет",
                 "description" => "Коллекционный предмет"
               },
               actor: seller
             )

    assert Catalog.get_listing_revision(rejected_revision.id).status == :rejected
    assert hd(Notifications.list_notifications(seller)).type == :listing_revision_rejected
  end

  test "followers receive a notification when a seller posts a new approved listing" do
    seller =
      user_fixture(%{email: "seller-followed@example.com", display_name: "Followed Seller"})

    follower = user_fixture(%{email: "follower@example.com", display_name: "Follower User"})
    category = category_fixture()

    assert {:ok, _follow} = Notifications.follow_seller(follower, seller)
    assert Notifications.following?(follower, seller)
    assert Notifications.follower_count(seller) == 1
    assert [follow] = Notifications.list_followed_sellers(follower)
    assert follow.seller_id == seller.id
    assert follow.seller.display_name == seller.display_name

    _listing = listing_fixture(seller, category)

    follower_notifications = Notifications.list_notifications(follower)

    assert Enum.any?(follower_notifications, &(&1.type == :followed_seller_posted))

    assert :ok = Notifications.unfollow_seller(follower, seller)
    refute Notifications.following?(follower, seller)
    assert Notifications.follower_count(seller) == 0
  end

  test "saved search users receive a notification when a matching listing is approved" do
    seller =
      user_fixture(%{email: "seller-saved-search@example.com", display_name: "Search Seller"})

    seeker = user_fixture(%{email: "seeker@example.com", display_name: "Search Seeker"})
    category = category_fixture()

    assert {:ok, _saved_search} =
             Notifications.save_search(seeker, %{query: "iphone", city: "moscow"})

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "iPhone 15 Pro 256GB",
        "description" => "Почти новый, без царапин",
        "price" => "89000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert Catalog.get_listing!(listing.id).status == :active

    seeker_notifications = Notifications.list_notifications(seeker)
    assert Enum.any?(seeker_notifications, &(&1.type == :saved_search_match))
  end

  test "saved searches can be deleted only by their owner" do
    owner = user_fixture(%{email: "saved-search-owner@example.com", display_name: "Search Owner"})
    stranger = user_fixture(%{email: "saved-search-stranger@example.com"})

    assert {:ok, saved_search} =
             Notifications.save_search(owner, %{query: "steam deck", city: "moscow"})

    assert Enum.any?(Notifications.list_saved_searches(owner), &(&1.id == saved_search.id))

    assert {:error, :not_found} = Notifications.delete_saved_search(stranger, saved_search.id)
    assert Enum.any?(Notifications.list_saved_searches(owner), &(&1.id == saved_search.id))

    assert :ok = Notifications.delete_saved_search(owner, saved_search.id)
    assert Notifications.list_saved_searches(owner) == []
  end

  test "disabled notification preferences suppress matching deliveries" do
    muted_seller =
      user_fixture(%{
        email: "muted-seller@example.com",
        display_name: "Muted Seller",
        notification_preferences: notification_preferences_override("messages", false)
      })

    buyer = user_fixture(%{email: "muted-buyer@example.com", display_name: "Muted Buyer"})
    category = category_fixture()
    listing = listing_fixture(muted_seller, category)

    Notifications.mark_all_read(muted_seller)

    assert {:ok, _conversation} = Messaging.flash_interest(listing, buyer)

    refute Enum.any?(Notifications.list_notifications(muted_seller), &(&1.type == :new_interest))

    seller =
      user_fixture(%{email: "follow-poster@example.com", display_name: "Follow Poster"})

    muted_follower =
      user_fixture(%{
        email: "muted-follower@example.com",
        display_name: "Muted Follower",
        notification_preferences: notification_preferences_override("seller_follows", false)
      })

    assert {:ok, _follow} = Notifications.follow_seller(muted_follower, seller)

    _listing = listing_fixture(seller, category)

    refute Enum.any?(
             Notifications.list_notifications(muted_follower),
             &(&1.type == :followed_seller_posted)
           )
  end

  defp user_fixture(attrs) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      email: "notifications-user-#{unique}@example.com",
      display_name: "Notifications User #{unique}",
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
      name: "Notifications Category #{unique}",
      slug: "notifications-category-#{unique}",
      icon: "🔔",
      sort_order: unique
    })
    |> Repo.insert!()
  end

  defp listing_fixture(seller, category) do
    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Fujifilm X100V",
        "description" => "Аккуратная камера, готова к тесту",
        "price" => "98000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    Catalog.get_listing!(listing.id)
  end

  defp notification_preferences_override(key, enabled) do
    Accounts.default_notification_preferences()
    |> Map.update!(key, &Map.put(&1, "enabled", enabled))
  end
end
