defmodule Flashi.TrustTest do
  use Flashi.DataCase, async: true

  alias Flashi.Accounts.User
  alias Flashi.Catalog
  alias Flashi.Catalog.Category
  alias Flashi.Messaging
  alias Flashi.Notifications
  alias Flashi.Repo
  alias Flashi.Trust

  test "seller can mark a listing sold and buyer can confirm the deal" do
    seller = user_fixture(%{email: "trust-seller@example.com", display_name: "Trust Seller"})
    buyer = user_fixture(%{email: "trust-buyer@example.com", display_name: "Trust Buyer"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Nintendo Switch OLED",
        "description" => "Полный комплект, без следов использования",
        "price" => "26000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)
    assert {:ok, deal} = Trust.mark_listing_sold(conversation, seller)

    assert deal.status == :pending_buyer_confirmation
    assert Catalog.get_listing!(listing.id).status == :sold

    assert {:ok, confirmed_deal} = Trust.confirm_deal(deal, buyer)

    assert confirmed_deal.status == :confirmed
    assert [seller_deal] = Trust.list_user_deals(seller)
    assert seller_deal.id == confirmed_deal.id

    seller_after = Repo.get!(User, seller.id)
    buyer_after = Repo.get!(User, buyer.id)

    assert seller_after.deal_count == 1
    assert seller_after.verified_deal_count == 1
    assert buyer_after.deal_count == 1
    assert buyer_after.verified_deal_count == 1
  end

  test "seller can close a pending deal without buyer confirmation" do
    seller = user_fixture(%{email: "trust-unverified-seller@example.com"})
    buyer = user_fixture(%{email: "trust-unverified-buyer@example.com"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Apple Watch Ultra 2",
        "description" => "С ремешком и зарядкой",
        "price" => "47000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)
    assert {:ok, deal} = Trust.mark_listing_sold(conversation, seller)
    assert {:ok, unverified_deal} = Trust.finalize_unverified(deal, seller)

    assert unverified_deal.status == :unverified

    seller_after = Repo.get!(User, seller.id)
    buyer_after = Repo.get!(User, buyer.id)

    assert seller_after.deal_count == 1
    assert seller_after.verified_deal_count == 0
    assert buyer_after.deal_count == 1
    assert buyer_after.verified_deal_count == 0
  end

  test "buyer can rate the seller after a closed deal" do
    seller = user_fixture(%{email: "trust-rated-seller@example.com"})
    buyer = user_fixture(%{email: "trust-rated-buyer@example.com"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "PlayStation Portal",
        "description" => "С коробкой и зарядкой",
        "price" => "18000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)
    assert {:ok, deal} = Trust.mark_listing_sold(conversation, seller)
    assert {:ok, confirmed_deal} = Trust.confirm_deal(deal, buyer)

    assert {:ok, rated_deal} =
             Trust.rate_seller(confirmed_deal, buyer, %{
               "buyer_rating" => "5",
               "buyer_review" => "Всё прошло спокойно и без сюрпризов"
             })

    assert rated_deal.buyer_rating == 5
    assert rated_deal.buyer_review == "Всё прошло спокойно и без сюрпризов"

    seller_after = Repo.get!(User, seller.id)
    assert Decimal.compare(seller_after.average_rating, Decimal.new("5")) == :eq
  end

  test "low ratings require a buyer comment" do
    seller = user_fixture(%{email: "trust-low-rating-seller@example.com"})
    buyer = user_fixture(%{email: "trust-low-rating-buyer@example.com"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "GoPro Hero 12",
        "description" => "Камера в отличном состоянии",
        "price" => "29000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)
    assert {:ok, deal} = Trust.mark_listing_sold(conversation, seller)
    assert {:ok, unverified_deal} = Trust.finalize_unverified(deal, seller)

    assert {:error, changeset} =
             Trust.rate_seller(unverified_deal, buyer, %{
               "buyer_rating" => "2",
               "buyer_review" => ""
             })

    assert changeset.errors[:buyer_review]
  end

  test "seller review history returns rated deals with buyer and listing" do
    seller = user_fixture(%{email: "trust-review-history-seller@example.com"})
    buyer = user_fixture(%{email: "trust-review-history-buyer@example.com"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "MacBook Air M3",
        "description" => "Без царапин и с зарядкой",
        "price" => "97000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)
    assert {:ok, deal} = Trust.mark_listing_sold(conversation, seller)
    assert {:ok, confirmed_deal} = Trust.confirm_deal(deal, buyer)

    assert {:ok, rated_deal} =
             Trust.rate_seller(confirmed_deal, buyer, %{
               "buyer_rating" => "4",
               "buyer_review" => "Быстро договорились"
             })

    assert [review] = Trust.list_received_reviews(seller)
    assert review.id == rated_deal.id
    assert review.buyer.id == buyer.id
    assert review.listing.id == listing.id
  end

  test "seller can remind a buyer once while a deal is pending" do
    seller = user_fixture(%{email: "trust-reminder-seller@example.com"})
    buyer = user_fixture(%{email: "trust-reminder-buyer@example.com"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Meta Quest 3",
        "description" => "Шлем с ремнём и зарядкой",
        "price" => "38000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)
    assert {:ok, deal} = Trust.mark_listing_sold(conversation, seller)
    assert {:ok, reminded_deal} = Trust.send_buyer_reminder(deal, seller)
    assert %DateTime{} = reminded_deal.buyer_reminded_at

    assert {:error, :cooldown} = Trust.send_buyer_reminder(reminded_deal, seller)
  end

  test "scheduled reminder worker sends the first pending reminder" do
    seller = user_fixture(%{email: "trust-auto-reminder-seller@example.com"})
    buyer = user_fixture(%{email: "trust-auto-reminder-buyer@example.com"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Sony A7C II",
        "description" => "Тушка и две батареи",
        "price" => "142000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)
    Notifications.mark_all_read(buyer)
    assert {:ok, deal} = Trust.mark_listing_sold(conversation, seller)
    Notifications.mark_all_read(buyer)

    assert :ok =
             Flashi.Workers.RemindPendingDeal.perform(%Oban.Job{
               args: %{"deal_id" => deal.id}
             })

    refreshed_deal = Trust.get_deal(deal.id)

    assert %DateTime{} = refreshed_deal.buyer_reminded_at
    assert hd(Notifications.list_notifications(buyer)).type == :deal_reminder
  end

  test "scheduled rating prompt worker nudges the buyer after deal close" do
    seller = user_fixture(%{email: "trust-rating-prompt-seller@example.com"})
    buyer = user_fixture(%{email: "trust-rating-prompt-buyer@example.com"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "DJI Mic 2",
        "description" => "Два передатчика и кейс",
        "price" => "24000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)
    assert {:ok, deal} = Trust.mark_listing_sold(conversation, seller)
    Notifications.mark_all_read(buyer)
    assert {:ok, confirmed_deal} = Trust.confirm_deal(deal, buyer)
    Notifications.mark_all_read(buyer)

    assert :ok =
             Flashi.Workers.PromptDealRating.perform(%Oban.Job{
               args: %{"deal_id" => confirmed_deal.id}
             })

    assert hd(Notifications.list_notifications(buyer)).type == :deal_rating_requested
  end

  test "stale pending deal worker auto-closes an unconfirmed deal" do
    seller = user_fixture(%{email: "trust-auto-close-seller@example.com"})
    buyer = user_fixture(%{email: "trust-auto-close-buyer@example.com"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Insta360 X4",
        "description" => "Экшн-камера с двумя батареями",
        "price" => "41000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, conversation} = Messaging.flash_interest(listing, buyer)
    Notifications.mark_all_read(buyer)
    assert {:ok, deal} = Trust.mark_listing_sold(conversation, seller)
    Notifications.mark_all_read(buyer)

    assert :ok =
             Flashi.Workers.CloseStalePendingDeal.perform(%Oban.Job{
               args: %{"deal_id" => deal.id}
             })

    refreshed_deal = Trust.get_deal(deal.id)
    seller_after = Repo.get!(User, seller.id)
    buyer_after = Repo.get!(User, buyer.id)

    assert refreshed_deal.status == :unverified
    assert seller_after.deal_count == 1
    assert buyer_after.deal_count == 1
    assert hd(Notifications.list_notifications(seller)).type == :deal_auto_closed
    assert hd(Notifications.list_notifications(buyer)).type == :deal_unverified
  end

  defp user_fixture(attrs) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      email: "trust-user-#{unique}@example.com",
      display_name: "Trust User #{unique}",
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
      name: "Trust Category #{unique}",
      slug: "trust-category-#{unique}",
      icon: "🤝",
      sort_order: unique
    })
    |> Repo.insert!()
  end
end
