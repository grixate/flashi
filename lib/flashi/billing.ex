defmodule Flashi.Billing do
  @moduledoc """
  Payments, boosts, and monetization helpers for the MVP boost flow.
  """

  import Ecto.Changeset, only: [change: 2]
  import Ecto.Query, warn: false

  alias Flashi.Accounts.User
  alias Flashi.Analytics
  alias Flashi.Billing.Payment
  alias Flashi.Catalog.Listing
  alias Flashi.Notifications
  alias Flashi.Repo

  @boost_tiers %{
    "boost_6h" => %{
      kind: :boost_6h,
      label: "Буст на 6 часов",
      amount: 9_900,
      subtitle: "Поднять карточку на 6 часов"
    },
    "boost_lifetime" => %{
      kind: :boost_lifetime,
      label: "Буст до конца лота",
      amount: 14_900,
      subtitle: "Держать карточку выше до истечения"
    }
  }

  @boostable_statuses [:pending_moderation, :active]

  @spec schema_modules() :: keyword(module())
  def schema_modules do
    [payment: Payment]
  end

  @spec boost_options() :: [map()]
  def boost_options do
    @boost_tiers
    |> Enum.map(fn {code, tier} ->
      %{
        code: code,
        kind: tier.kind,
        label: tier.label,
        amount: tier.amount,
        subtitle: tier.subtitle
      }
    end)
    |> Enum.sort_by(& &1.amount)
  end

  @spec get_payment!(Ecto.UUID.t()) :: Payment.t()
  def get_payment!(id), do: Repo.get!(Payment, id)

  @spec boost_dashboard(User.t() | nil) :: %{
          active_boosts: non_neg_integer(),
          successful_payments: non_neg_integer(),
          total_spend: non_neg_integer(),
          recent_payments: [Payment.t()]
        }
  def boost_dashboard(nil) do
    %{active_boosts: 0, successful_payments: 0, total_spend: 0, recent_payments: []}
  end

  def boost_dashboard(%User{} = user) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    successful_payments_query =
      Payment
      |> where([payment], payment.user_id == ^user.id and payment.status == :succeeded)

    active_boosts_query =
      Listing
      |> where([listing], listing.user_id == ^user.id and listing.boosted == true)
      |> where([listing], is_nil(listing.boosted_until) or listing.boosted_until > ^now)

    recent_payments =
      Payment
      |> where([payment], payment.user_id == ^user.id)
      |> order_by([payment], desc: payment.inserted_at)
      |> limit(3)
      |> Repo.all()

    %{
      active_boosts: Repo.aggregate(active_boosts_query, :count, :id),
      successful_payments: Repo.aggregate(successful_payments_query, :count, :id),
      total_spend: Repo.aggregate(successful_payments_query, :sum, :amount) || 0,
      recent_payments: recent_payments
    }
  end

  def list_listing_payments(listing, opts \\ [])

  @spec list_listing_payments(Listing.t() | nil, keyword()) :: [Payment.t()]
  def list_listing_payments(nil, _opts), do: []

  def list_listing_payments(%Listing{} = listing, opts) do
    limit = Keyword.get(opts, :limit, 6)

    Payment
    |> where([payment], payment.listing_id == ^listing.id)
    |> order_by([payment], desc: payment.inserted_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @spec create_boost_payment(Listing.t(), User.t(), map()) ::
          {:ok, Payment.t()}
          | {:error, :forbidden | :invalid_tier | :listing_not_boostable | Ecto.Changeset.t()}
  def create_boost_payment(%Listing{} = listing, %User{} = user, _attrs)
      when user.id != listing.user_id,
      do: {:error, :forbidden}

  def create_boost_payment(%Listing{} = listing, %User{} = user, attrs) do
    if listing.status in @boostable_statuses do
      case Map.get(attrs, "tier") || Map.get(attrs, :tier) do
        tier_code when is_binary(tier_code) ->
          case Map.get(@boost_tiers, tier_code) do
            nil ->
              {:error, :invalid_tier}

            tier ->
              provider_payment_id = "yookassa_mock_" <> Ecto.UUID.generate()

              %Payment{}
              |> Payment.changeset(%{
                user_id: user.id,
                listing_id: listing.id,
                kind: tier.kind,
                status: :pending,
                provider: "yookassa",
                provider_payment_id: provider_payment_id,
                amount: tier.amount,
                checkout_url: "https://yookassa.ru/payments/#{provider_payment_id}"
              })
              |> Repo.insert()
          end

        _ ->
          {:error, :invalid_tier}
      end
    else
      {:error, :listing_not_boostable}
    end
  end

  @spec process_yookassa_webhook(String.t() | nil, String.t() | nil, map()) ::
          {:ok, Payment.t()} | {:error, :missing_payment_id | :missing_status | :not_found}
  def process_yookassa_webhook(nil, _provider_status, _payload), do: {:error, :missing_payment_id}
  def process_yookassa_webhook(_provider_payment_id, nil, _payload), do: {:error, :missing_status}

  def process_yookassa_webhook(provider_payment_id, provider_status, payload) do
    case Repo.get_by(Payment, provider_payment_id: provider_payment_id) do
      nil ->
        {:error, :not_found}

      payment ->
        normalized_status = normalize_provider_status(provider_status)

        case normalize_existing_terminal_state(payment, normalized_status) do
          {:terminal, immutable_payment} ->
            {:ok, immutable_payment}

          :pending ->
            persist_status(payment, :pending, payload)

          :succeeded ->
            finalize_success(payment, payload)

          :failed ->
            persist_status(payment, :failed, payload)

          :canceled ->
            persist_status(payment, :canceled, payload)
        end
    end
  end

  @spec payment_status_copy(Payment.t()) :: String.t()
  def payment_status_copy(%Payment{status: :pending}), do: "Ожидаем подтверждение YooKassa"
  def payment_status_copy(%Payment{status: :succeeded}), do: "Оплата подтверждена"
  def payment_status_copy(%Payment{status: :failed}), do: "Оплата не прошла"
  def payment_status_copy(%Payment{status: :canceled}), do: "Оплата отменена"
  def payment_status_copy(_payment), do: "Статус платежа обновляется"

  @spec boost_status_copy(Listing.t()) :: String.t()
  def boost_status_copy(%Listing{boosted: true, boosted_until: nil}), do: "Буст активен"

  def boost_status_copy(%Listing{boosted: true, boosted_until: boosted_until}) do
    "Буст активен до #{Calendar.strftime(boosted_until, "%d.%m %H:%M")}"
  end

  def boost_status_copy(_listing), do: "Буст не активирован"

  defp normalize_provider_status(status) when status in ["pending", "waiting_for_capture"],
    do: :pending

  defp normalize_provider_status("succeeded"), do: :succeeded
  defp normalize_provider_status("canceled"), do: :canceled
  defp normalize_provider_status("failed"), do: :failed
  defp normalize_provider_status(_status), do: :pending

  defp normalize_existing_terminal_state(%Payment{status: :succeeded} = payment, _next_status),
    do: {:terminal, payment}

  defp normalize_existing_terminal_state(%Payment{status: status} = payment, :succeeded)
       when status in [:failed, :canceled],
       do: {:terminal, payment}

  defp normalize_existing_terminal_state(%Payment{status: status} = payment, _next_status)
       when status in [:failed, :canceled],
       do: {:terminal, payment}

  defp normalize_existing_terminal_state(_payment, next_status), do: next_status

  defp persist_status(%Payment{status: status} = payment, status, payload) do
    payment
    |> change(%{raw_payload: payload})
    |> Repo.update()
  end

  defp persist_status(%Payment{} = payment, status, payload) do
    Repo.transaction(fn ->
      updated_payment =
        payment
        |> change(%{status: status, raw_payload: payload})
        |> Repo.update!()

      if status in [:failed, :canceled] do
        listing = Repo.get!(Listing, updated_payment.listing_id)
        _ = Notifications.notify_boost_payment_failed(listing, updated_payment)
      end

      updated_payment
    end)
  end

  defp finalize_success(%Payment{status: :succeeded} = payment, _payload), do: {:ok, payment}

  defp finalize_success(%Payment{} = payment, payload) do
    Repo.transaction(fn ->
      payment =
        payment
        |> change(%{
          status: :succeeded,
          confirmed_at: DateTime.utc_now() |> DateTime.truncate(:microsecond),
          raw_payload: payload
        })
        |> Repo.update!()

      listing = Repo.get!(Listing, payment.listing_id)

      if listing.status in @boostable_statuses do
        boosted_until = compute_boost_until(payment.kind, listing.expires_at)

        boosted_listing =
          listing
          |> change(%{boosted: true, boosted_until: boosted_until})
          |> Repo.update!()

        _ = Notifications.notify_boost_activated(boosted_listing, payment)
      end

      _ =
        Analytics.track_event(nil, "boost_purchased", %{
          "listing_id" => payment.listing_id,
          "payment_id" => payment.id,
          "tier" => Atom.to_string(payment.kind),
          "amount" => payment.amount
        })

      payment
    end)
  end

  defp compute_boost_until(:boost_6h, expires_at) do
    six_hours_from_now =
      DateTime.add(DateTime.utc_now() |> DateTime.truncate(:microsecond), 21_600, :second)

    case expires_at do
      %DateTime{} = listing_expiry ->
        min_datetime(six_hours_from_now, listing_expiry)

      _ ->
        six_hours_from_now
    end
  end

  defp compute_boost_until(:boost_lifetime, %DateTime{} = expires_at), do: expires_at
  defp compute_boost_until(:boost_lifetime, _expires_at), do: nil

  defp min_datetime(left, right) do
    case DateTime.compare(left, right) do
      :gt -> right
      _ -> left
    end
  end
end
