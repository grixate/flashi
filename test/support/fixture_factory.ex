defmodule Flashi.TestSupport.FixtureFactory do
  @moduledoc false

  alias Flashi.Accounts
  alias Flashi.Accounts.User
  alias Flashi.Billing
  alias Flashi.Catalog.Category
  alias Flashi.Catalog.Listing
  alias Flashi.Messaging
  alias Flashi.Repo
  alias Flashi.Trust

  def user_fixture(attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      email: "user-#{unique}@example.com",
      display_name: "User #{unique}",
      city: "moscow",
      notification_preferences: Accounts.default_notification_preferences()
    }

    %User{}
    |> User.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end

  def admin_user_fixture(attrs \\ %{}) do
    user_fixture(Map.merge(%{role: :admin}, attrs))
  end

  def category_fixture(attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      name: "Category #{unique}",
      slug: "category-#{unique}",
      icon: "📦",
      sort_order: unique
    }

    %Category{}
    |> Category.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end

  def active_listing_fixture(user, attrs \\ %{}) do
    base_listing_fixture(
      user,
      Map.merge(
        %{
          status: :active,
          approved_at: DateTime.utc_now() |> DateTime.truncate(:microsecond)
        },
        attrs
      )
    )
  end

  def pending_listing_fixture(user, attrs \\ %{}) do
    base_listing_fixture(user, Map.merge(%{status: :pending_moderation}, attrs))
  end

  def flagged_listing_fixture(user, attrs \\ %{}) do
    base_listing_fixture(user, Map.merge(%{status: :flagged}, attrs))
  end

  def expired_listing_fixture(user, attrs \\ %{}) do
    approved_at = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    base_listing_fixture(
      user,
      Map.merge(
        %{
          status: :expired,
          approved_at: approved_at,
          expires_at: DateTime.add(approved_at, -3_600, :second)
        },
        attrs
      )
    )
  end

  def conversation_fixture(listing, buyer, attrs \\ %{}) do
    seller = Repo.preload(listing, :user).user

    case Messaging.flash_interest(Repo.preload(listing, :user), buyer) do
      {:ok, conversation} ->
        update_attrs =
          attrs
          |> Enum.into(%{})
          |> Map.take([
            :status,
            "status",
            :buyer_last_read_at,
            "buyer_last_read_at",
            :seller_last_read_at,
            "seller_last_read_at",
            :last_message_at,
            "last_message_at",
            :last_message_preview,
            "last_message_preview"
          ])

        if map_size(update_attrs) == 0 do
          Repo.preload(conversation, [:listing, :buyer, :seller])
        else
          conversation
          |> Ecto.Changeset.change(string_or_atom_keys(update_attrs))
          |> Repo.update!()
          |> Repo.preload([:listing, :buyer, :seller])
        end

      {:error, :own_listing} ->
        raise "conversation_fixture requires a buyer different from seller #{seller.id}"

      {:error, :listing_unavailable} ->
        raise "conversation_fixture requires an active listing"
    end
  end

  def pending_deal_fixture(listing, seller, buyer) do
    conversation = conversation_fixture(listing, buyer)
    {:ok, deal} = Trust.mark_listing_sold(conversation, seller)
    Repo.preload(deal, [:listing, :buyer, :seller, :conversation])
  end

  def confirmed_deal_fixture(listing, seller, buyer) do
    deal = pending_deal_fixture(listing, seller, buyer)
    {:ok, confirmed} = Trust.confirm_deal(deal, buyer)
    Repo.preload(confirmed, [:listing, :buyer, :seller, :conversation])
  end

  def payment_fixture(listing, seller, attrs \\ %{}) do
    tier = Map.get(attrs, :tier) || Map.get(attrs, "tier") || "boost_6h"

    {:ok, payment} = Billing.create_boost_payment(listing, seller, %{"tier" => tier})
    payment
  end

  defp base_listing_fixture(user, attrs) do
    unique = System.unique_integer([:positive])
    category = Map.get(attrs, :category) || Map.get(attrs, "category") || category_fixture()
    approved_at = Map.get(attrs, :approved_at) || Map.get(attrs, "approved_at")

    default_expiry =
      case approved_at do
        %DateTime{} = dt -> DateTime.add(dt, 86_400, :second)
        _ -> nil
      end

    base_attrs = %{
      user_id: user.id,
      category_id: category.id,
      title: "Listing #{unique}",
      description: "Описание лота #{unique}",
      price: 99_000,
      price_type: :fixed,
      condition: :like_new,
      city: "moscow",
      status: :pending_moderation,
      approved_at: approved_at,
      expires_at: Map.get(attrs, :expires_at) || Map.get(attrs, "expires_at") || default_expiry
    }

    listing_attrs =
      attrs
      |> Enum.into(%{})
      |> Map.drop([:category, "category"])
      |> string_or_atom_keys()
      |> Map.merge(base_attrs, fn _key, override, _base -> override end)

    %Listing{}
    |> Listing.changeset(listing_attrs)
    |> Repo.insert!()
    |> Repo.preload([:user, :category])
  end

  defp string_or_atom_keys(map) do
    Enum.reduce(map, %{}, fn
      {key, value}, acc when is_binary(key) ->
        Map.put(acc, String.to_existing_atom(key), value)

      {key, value}, acc ->
        Map.put(acc, key, value)
    end)
  end
end
