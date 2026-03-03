defmodule Flashi.NotificationsTest do
  use Flashi.DataCase, async: true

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
end
