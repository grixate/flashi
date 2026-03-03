defmodule FlashiWeb.WebhookControllerTest do
  use FlashiWeb.ConnCase, async: false

  alias Flashi.Accounts.User
  alias Flashi.Billing
  alias Flashi.Catalog
  alias Flashi.Catalog.Category
  alias Flashi.Catalog.Listing
  alias Flashi.Repo

  test "POST /webhooks/yookassa confirms the payment and boosts the listing", %{conn: conn} do
    seller = user_fixture(%{email: "webhook-seller@example.com"})
    listing = active_listing_fixture(seller)

    assert {:ok, payment} =
             Billing.create_boost_payment(listing, seller, %{"tier" => "boost_6h"})

    conn =
      post(conn, ~p"/webhooks/yookassa", %{
        "object" => %{
          "id" => payment.provider_payment_id,
          "status" => "succeeded"
        }
      })

    body = json_response(conn, 200)

    assert body["status"] == "processed"
    assert body["payment_id"] == payment.id
    assert body["payment_status"] == "succeeded"
    assert Billing.get_payment!(payment.id).status == :succeeded
    assert Catalog.get_listing!(listing.id).boosted
  end

  @tag :edge
  test "POST /webhooks/yookassa rejects missing fields and invalid secret", %{conn: conn} do
    previous_secret = System.get_env("YOOKASSA_WEBHOOK_SECRET")
    System.put_env("YOOKASSA_WEBHOOK_SECRET", "secret-token")

    on_exit(fn ->
      if previous_secret do
        System.put_env("YOOKASSA_WEBHOOK_SECRET", previous_secret)
      else
        System.delete_env("YOOKASSA_WEBHOOK_SECRET")
      end
    end)

    unauthorized_conn = put_req_header(conn, "x-yookassa-secret", "wrong")
    unauthorized_conn = post(unauthorized_conn, ~p"/webhooks/yookassa", %{})

    assert json_response(unauthorized_conn, 401)["message"] == "Invalid webhook secret"

    missing_field_conn = put_req_header(build_conn(), "x-yookassa-secret", "secret-token")

    missing_field_conn =
      post(missing_field_conn, ~p"/webhooks/yookassa", %{"status" => "pending"})

    assert json_response(missing_field_conn, 422)["message"] == "Missing provider payment id"
  end

  @tag :edge
  test "late failed webhook does not downgrade a succeeded payment", %{conn: conn} do
    seller = user_fixture(%{email: "webhook-late-failure@example.com"})
    listing = active_listing_fixture(seller)

    assert {:ok, payment} =
             Billing.create_boost_payment(listing, seller, %{"tier" => "boost_6h"})

    success_conn =
      post(conn, ~p"/webhooks/yookassa", %{
        "provider_payment_id" => payment.provider_payment_id,
        "status" => "succeeded"
      })

    assert json_response(success_conn, 200)["payment_status"] == "succeeded"

    late_failure_conn =
      post(build_conn(), ~p"/webhooks/yookassa", %{
        "provider_payment_id" => payment.provider_payment_id,
        "status" => "failed"
      })

    assert json_response(late_failure_conn, 200)["payment_status"] == "succeeded"
    assert Billing.get_payment!(payment.id).status == :succeeded
  end

  defp user_fixture(attrs) do
    base_attrs = %{
      email: "webhook-user@example.com",
      display_name: "Webhook User",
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
      name: "Webhook Category #{unique}",
      slug: "webhook-category-#{unique}",
      icon: "🔔",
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
      title: "YooKassa Listing",
      description: "Тестовый лот для webhook",
      price: 19_900_00,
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
