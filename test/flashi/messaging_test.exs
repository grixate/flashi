defmodule Flashi.MessagingTest do
  use Flashi.DataCase, async: true

  alias Flashi.Accounts.User
  alias Flashi.Catalog
  alias Flashi.Catalog.Category
  alias Flashi.Messaging
  alias Flashi.Repo

  test "flash_interest creates one conversation per buyer and persists messages" do
    seller = user_fixture(%{email: "seller-chat@example.com"})
    buyer = user_fixture(%{email: "buyer-chat@example.com"})
    category = category_fixture()
    listing = listing_fixture(seller, category)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)
    assert {:ok, same_conversation} = Messaging.flash_interest(listing, buyer)
    assert conversation.id == same_conversation.id

    assert {:ok, message} =
             Messaging.create_message(conversation, buyer, %{"body" => "Готов забрать сегодня"})

    refreshed_conversation = Messaging.get_conversation_for_user(conversation.id, buyer)

    assert message.body == "Готов забрать сегодня"
    assert refreshed_conversation.last_message_preview == "Готов забрать сегодня"
    assert length(Messaging.list_messages(refreshed_conversation)) == 1
  end

  defp user_fixture(attrs) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      email: "messaging-user-#{unique}@example.com",
      display_name: "Messaging User #{unique}",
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
      name: "Messaging Category #{unique}",
      slug: "messaging-category-#{unique}",
      icon: "💬",
      sort_order: unique
    })
    |> Repo.insert!()
  end

  defp listing_fixture(seller, category) do
    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Nintendo Switch OLED",
        "description" => "Полный комплект, без дефектов",
        "price" => "22000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow",
        "district" => "Арбат"
      })

    Catalog.get_listing!(listing.id)
  end
end
