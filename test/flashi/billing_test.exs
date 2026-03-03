defmodule Flashi.BillingTest do
  use Flashi.DataCase, async: true

  alias Flashi.Accounts.User
  alias Flashi.Billing
  alias Flashi.Billing.Payment
  alias Flashi.Catalog
  alias Flashi.Catalog.Category
  alias Flashi.Catalog.Listing
  alias Flashi.Repo

  test "seller can create a pending boost payment for an eligible listing" do
    seller = user_fixture(%{email: "billing-seller@example.com"})
    listing = active_listing_fixture(seller)

    assert {:ok, payment} = Billing.create_boost_payment(listing, seller, %{"tier" => "boost_6h"})

    assert payment.status == :pending
    assert payment.kind == :boost_6h
    assert payment.amount == 9_900
    assert payment.listing_id == listing.id
    assert payment.provider == "yookassa"
  end

  test "successful webhook confirms payment and boosts the listing" do
    seller = user_fixture(%{email: "billing-webhook-seller@example.com"})
    listing = active_listing_fixture(seller)

    assert {:ok, payment} =
             Billing.create_boost_payment(listing, seller, %{"tier" => "boost_lifetime"})

    assert {:ok, processed_payment} =
             Billing.process_yookassa_webhook(
               payment.provider_payment_id,
               "succeeded",
               %{"status" => "succeeded"}
             )

    assert processed_payment.status == :succeeded
    assert %DateTime{} = processed_payment.confirmed_at

    boosted_listing = Catalog.get_listing!(listing.id)

    assert boosted_listing.boosted
    assert boosted_listing.boosted_until == boosted_listing.expires_at
  end

  test "repeated success webhooks are idempotent" do
    seller = user_fixture(%{email: "billing-idempotent-seller@example.com"})
    listing = active_listing_fixture(seller)

    assert {:ok, payment} =
             Billing.create_boost_payment(listing, seller, %{"tier" => "boost_6h"})

    assert {:ok, first_processed} =
             Billing.process_yookassa_webhook(
               payment.provider_payment_id,
               "succeeded",
               %{"status" => "succeeded"}
             )

    assert {:ok, second_processed} =
             Billing.process_yookassa_webhook(
               payment.provider_payment_id,
               "succeeded",
               %{"status" => "succeeded"}
             )

    assert second_processed.id == first_processed.id
    assert second_processed.confirmed_at == first_processed.confirmed_at
    assert Repo.aggregate(Payment, :count, :id) == 1
    assert Catalog.get_listing!(listing.id).boosted
  end

  test "boost dashboard summarizes active boosts and spend for the seller" do
    seller = user_fixture(%{email: "billing-dashboard-seller@example.com"})
    listing = active_listing_fixture(seller)

    assert {:ok, payment} =
             Billing.create_boost_payment(listing, seller, %{"tier" => "boost_lifetime"})

    assert {:ok, _processed_payment} =
             Billing.process_yookassa_webhook(
               payment.provider_payment_id,
               "succeeded",
               %{"status" => "succeeded"}
             )

    summary = Billing.boost_dashboard(seller)
    payment_id = payment.id

    assert summary.active_boosts == 1
    assert summary.successful_payments == 1
    assert summary.total_spend == 14_900
    assert [%Payment{id: ^payment_id}] = summary.recent_payments
  end

  @tag :edge
  test "successful payments are terminal and ignore later failed updates" do
    seller = user_fixture(%{email: "billing-terminal-seller@example.com"})
    listing = active_listing_fixture(seller)

    assert {:ok, payment} =
             Billing.create_boost_payment(listing, seller, %{"tier" => "boost_6h"})

    assert {:ok, successful_payment} =
             Billing.process_yookassa_webhook(
               payment.provider_payment_id,
               "succeeded",
               %{"status" => "succeeded"}
             )

    assert {:ok, unchanged_payment} =
             Billing.process_yookassa_webhook(
               payment.provider_payment_id,
               "failed",
               %{"status" => "failed"}
             )

    assert unchanged_payment.status == :succeeded
    assert unchanged_payment.confirmed_at == successful_payment.confirmed_at
  end

  defp user_fixture(attrs) do
    base_attrs = %{
      email: "billing-user@example.com",
      display_name: "Billing User",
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
      name: "Billing Category #{unique}",
      slug: "billing-category-#{unique}",
      icon: "💳",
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
      title: "Sony A7 IV",
      description: "Камера в отличном состоянии",
      price: 125_000_00,
      price_type: :fixed,
      condition: :like_new,
      city: "moscow",
      status: :active,
      approved_at: approved_at,
      expires_at: expires_at
    }

    %Listing{}
    |> Listing.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end
end
