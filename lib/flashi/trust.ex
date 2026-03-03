defmodule Flashi.Trust do
  @moduledoc """
  Minimal deals and confirmation flow for listing handoff.
  """

  import Ecto.Changeset,
    only: [add_error: 3, change: 2, get_field: 2, validate_length: 3, validate_number: 3]

  import Ecto.Query, warn: false

  alias Flashi.Accounts.User
  alias Flashi.Messaging.Conversation
  alias Flashi.Notifications
  alias Flashi.Repo
  alias Flashi.Trust.Deal

  @deal_reminder_cooldown_seconds 30 * 60

  @spec list_user_deals(User.t() | nil) :: [Deal.t()]
  def list_user_deals(nil), do: []

  def list_user_deals(user) do
    Deal
    |> where([deal], deal.seller_id == ^user.id or deal.buyer_id == ^user.id)
    |> order_by([deal], desc: deal.updated_at, desc: deal.inserted_at)
    |> preload([:listing, :seller, :buyer])
    |> Repo.all()
  end

  @spec list_received_reviews(User.t() | nil) :: [Deal.t()]
  def list_received_reviews(nil), do: []

  def list_received_reviews(user) do
    Deal
    |> where([deal], deal.seller_id == ^user.id and not is_nil(deal.buyer_rating))
    |> order_by([deal], desc: deal.buyer_rated_at, desc: deal.updated_at, desc: deal.inserted_at)
    |> preload([:listing, :buyer])
    |> Repo.all()
  end

  @spec get_deal(Ecto.UUID.t() | nil) :: Deal.t() | nil
  def get_deal(nil), do: nil

  def get_deal(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} ->
        Deal
        |> preload([:listing, :seller, :buyer])
        |> Repo.get(uuid)

      :error ->
        nil
    end
  end

  @spec get_deal_by_conversation(Conversation.t() | nil) :: Deal.t() | nil
  def get_deal_by_conversation(nil), do: nil

  def get_deal_by_conversation(%Conversation{id: conversation_id}) do
    Deal
    |> where([deal], deal.conversation_id == ^conversation_id)
    |> preload([:listing, :seller, :buyer])
    |> Repo.one()
  end

  @spec deals_by_conversation_ids([Ecto.UUID.t()]) :: %{optional(Ecto.UUID.t()) => Deal.t()}
  def deals_by_conversation_ids(conversation_ids) when is_list(conversation_ids) do
    conversation_ids
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> case do
      [] ->
        %{}

      ids ->
        Deal
        |> where([deal], deal.conversation_id in ^ids)
        |> Repo.all()
        |> Map.new(&{&1.conversation_id, &1})
    end
  end

  @spec mark_listing_sold(Conversation.t(), User.t()) ::
          {:ok, Deal.t()}
          | {:error, Ecto.Changeset.t()}
          | {:error, :forbidden | :listing_not_active}
  def mark_listing_sold(%Conversation{} = conversation, %User{} = seller) do
    cond do
      conversation.seller_id != seller.id ->
        {:error, :forbidden}

      not is_nil(get_deal_by_conversation(conversation)) ->
        {:ok, get_deal_by_conversation(conversation)}

      conversation.listing.status != :active ->
        {:error, :listing_not_active}

      true ->
        now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

        Repo.transaction(fn ->
          attrs = %{
            listing_id: conversation.listing_id,
            conversation_id: conversation.id,
            seller_id: conversation.seller_id,
            buyer_id: conversation.buyer_id,
            status: :pending_buyer_confirmation,
            seller_marked_sold_at: now
          }

          with {:ok, deal} <- %Deal{} |> Deal.changeset(attrs) |> Repo.insert(),
               {:ok, _listing} <-
                 conversation.listing |> change(%{status: :sold}) |> Repo.update() do
            get_deal!(deal.id)
          else
            {:error, %Ecto.Changeset{} = changeset} -> Repo.rollback(changeset)
          end
        end)
        |> case do
          {:ok, deal} ->
            _ = Notifications.notify_deal_pending_confirmation(deal)
            enqueue_pending_deal_reminder(deal)
            enqueue_pending_deal_auto_close(deal)
            {:ok, deal}

          {:error, %Ecto.Changeset{} = changeset} ->
            {:error, changeset}
        end
    end
  end

  @spec confirm_deal(Deal.t(), User.t()) ::
          {:ok, Deal.t()} | {:error, :forbidden | :invalid_state}
  def confirm_deal(%Deal{} = deal, %User{} = buyer) do
    cond do
      deal.buyer_id != buyer.id ->
        {:error, :forbidden}

      deal.status == :confirmed ->
        {:ok, get_deal!(deal.id)}

      deal.status != :pending_buyer_confirmation ->
        {:error, :invalid_state}

      true ->
        now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

        Repo.transaction(fn ->
          with {:ok, updated_deal} <-
                 deal
                 |> change(%{
                   status: :confirmed,
                   buyer_confirmed_at: now,
                   confirmed_at: now
                 })
                 |> Repo.update() do
            increment_verified_deal_counts(updated_deal.seller_id)
            increment_verified_deal_counts(updated_deal.buyer_id)

            get_deal!(updated_deal.id)
          else
            {:error, %Ecto.Changeset{} = changeset} -> Repo.rollback(changeset)
          end
        end)
        |> case do
          {:ok, updated_deal} ->
            _ = Notifications.notify_deal_confirmed(updated_deal)
            enqueue_deal_rating_prompt(updated_deal)
            {:ok, updated_deal}

          {:error, %Ecto.Changeset{}} ->
            {:error, :invalid_state}
        end
    end
  end

  @spec finalize_unverified(Deal.t(), User.t()) ::
          {:ok, Deal.t()} | {:error, :forbidden | :invalid_state}
  @spec finalize_unverified(Deal.t(), User.t(), keyword()) ::
          {:ok, Deal.t()} | {:error, :forbidden | :invalid_state}
  def finalize_unverified(%Deal{} = deal, %User{} = seller, opts \\ []) do
    auto_closed? = Keyword.get(opts, :source) == :system_timeout

    do_finalize_unverified(deal, seller, auto_closed?)
  end

  defp do_finalize_unverified(%Deal{} = deal, %User{} = seller, auto_closed?) do
    cond do
      deal.seller_id != seller.id ->
        {:error, :forbidden}

      deal.status == :unverified ->
        {:ok, get_deal!(deal.id)}

      deal.status != :pending_buyer_confirmation ->
        {:error, :invalid_state}

      true ->
        Repo.transaction(fn ->
          with {:ok, updated_deal} <-
                 deal
                 |> change(%{status: :unverified})
                 |> Repo.update() do
            increment_deal_counts(updated_deal.seller_id)
            increment_deal_counts(updated_deal.buyer_id)

            get_deal!(updated_deal.id)
          else
            {:error, %Ecto.Changeset{} = changeset} -> Repo.rollback(changeset)
          end
        end)
        |> case do
          {:ok, updated_deal} ->
            _ = Notifications.notify_deal_unverified(updated_deal)
            maybe_notify_deal_auto_closed(updated_deal, auto_closed?)
            enqueue_deal_rating_prompt(updated_deal)
            {:ok, updated_deal}

          {:error, %Ecto.Changeset{}} ->
            {:error, :invalid_state}
        end
    end
  end

  @spec send_buyer_reminder(Deal.t(), User.t()) ::
          {:ok, Deal.t()} | {:error, :forbidden | :invalid_state | :cooldown}
  def send_buyer_reminder(%Deal{} = deal, %User{} = seller) do
    cond do
      deal.seller_id != seller.id ->
        {:error, :forbidden}

      deal.status != :pending_buyer_confirmation ->
        {:error, :invalid_state}

      reminder_on_cooldown?(deal) ->
        {:error, :cooldown}

      true ->
        now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

        case deal |> change(%{buyer_reminded_at: now}) |> Repo.update() do
          {:ok, updated_deal} ->
            refreshed_deal = get_deal!(updated_deal.id)
            _ = Notifications.notify_deal_reminder(refreshed_deal)
            {:ok, refreshed_deal}

          {:error, %Ecto.Changeset{}} ->
            {:error, :invalid_state}
        end
    end
  end

  @spec rate_seller(Deal.t(), User.t(), map()) ::
          {:ok, Deal.t()} | {:error, Ecto.Changeset.t() | :forbidden | :invalid_state}
  def rate_seller(%Deal{} = deal, %User{} = buyer, attrs) do
    cond do
      deal.buyer_id != buyer.id ->
        {:error, :forbidden}

      deal.status not in [:confirmed, :unverified] ->
        {:error, :invalid_state}

      not is_nil(deal.buyer_rating) ->
        {:error, :invalid_state}

      true ->
        now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

        changeset =
          deal
          |> change(%{
            buyer_rating:
              normalize_rating(Map.get(attrs, "buyer_rating") || Map.get(attrs, :buyer_rating)),
            buyer_review:
              normalize_review(Map.get(attrs, "buyer_review") || Map.get(attrs, :buyer_review)),
            buyer_rated_at: now
          })
          |> validate_number(:buyer_rating, greater_than_or_equal_to: 1, less_than_or_equal_to: 5)
          |> validate_length(:buyer_review, max: 500)
          |> require_low_rating_reason()

        if changeset.valid? do
          Repo.transaction(fn ->
            with {:ok, updated_deal} <- Repo.update(changeset) do
              refresh_seller_average_rating(updated_deal.seller_id)
              get_deal!(updated_deal.id)
            else
              {:error, %Ecto.Changeset{} = failed_changeset} -> Repo.rollback(failed_changeset)
            end
          end)
          |> case do
            {:ok, updated_deal} -> {:ok, updated_deal}
            {:error, %Ecto.Changeset{} = failed_changeset} -> {:error, failed_changeset}
          end
        else
          {:error, %{changeset | action: :validate}}
        end
    end
  end

  defp increment_verified_deal_counts(user_id) do
    User
    |> where([user], user.id == ^user_id)
    |> Repo.update_all(inc: [deal_count: 1, verified_deal_count: 1])
  end

  defp increment_deal_counts(user_id) do
    User
    |> where([user], user.id == ^user_id)
    |> Repo.update_all(inc: [deal_count: 1])
  end

  defp enqueue_pending_deal_reminder(%Deal{} = deal) do
    scheduled_at =
      deal.seller_marked_sold_at
      |> Kernel.||(DateTime.utc_now())
      |> DateTime.add(60 * 60, :second)

    if inline_oban_testing?() and DateTime.compare(scheduled_at, DateTime.utc_now()) == :gt do
      :ok
    else
      %{deal_id: deal.id}
      |> Flashi.Workers.RemindPendingDeal.new(scheduled_at: scheduled_at)
      |> Oban.insert()
    end

    :ok
  end

  defp enqueue_pending_deal_auto_close(%Deal{} = deal) do
    scheduled_at =
      deal.seller_marked_sold_at
      |> Kernel.||(DateTime.utc_now())
      |> DateTime.add(24 * 60 * 60, :second)

    if inline_oban_testing?() and DateTime.compare(scheduled_at, DateTime.utc_now()) == :gt do
      :ok
    else
      %{deal_id: deal.id}
      |> Flashi.Workers.CloseStalePendingDeal.new(scheduled_at: scheduled_at)
      |> Oban.insert()
    end

    :ok
  end

  defp enqueue_deal_rating_prompt(%Deal{} = deal) do
    scheduled_at =
      deal.confirmed_at
      |> Kernel.||(deal.updated_at)
      |> Kernel.||(DateTime.utc_now())
      |> DateTime.add(30 * 60, :second)

    if inline_oban_testing?() and DateTime.compare(scheduled_at, DateTime.utc_now()) == :gt do
      :ok
    else
      %{deal_id: deal.id}
      |> Flashi.Workers.PromptDealRating.new(scheduled_at: scheduled_at)
      |> Oban.insert()
    end

    :ok
  end

  defp maybe_notify_deal_auto_closed(%Deal{} = deal, true) do
    _ = Notifications.notify_deal_auto_closed(deal)
    :ok
  end

  defp maybe_notify_deal_auto_closed(_deal, false), do: :ok

  defp reminder_on_cooldown?(%Deal{buyer_reminded_at: nil}), do: false

  defp reminder_on_cooldown?(%Deal{buyer_reminded_at: %DateTime{} = reminded_at}) do
    DateTime.diff(DateTime.utc_now(), reminded_at, :second) < @deal_reminder_cooldown_seconds
  end

  defp inline_oban_testing? do
    Application.get_env(:flashi, Oban, [])[:testing] == :inline
  end

  defp refresh_seller_average_rating(seller_id) do
    average_rating =
      Deal
      |> where([deal], deal.seller_id == ^seller_id and not is_nil(deal.buyer_rating))
      |> select([deal], avg(deal.buyer_rating))
      |> Repo.one()

    User
    |> where([user], user.id == ^seller_id)
    |> Repo.update_all(set: [average_rating: average_rating])
  end

  defp require_low_rating_reason(changeset) do
    rating = get_field(changeset, :buyer_rating)
    review = get_field(changeset, :buyer_review)

    if is_integer(rating) and rating < 3 and is_nil(review) do
      add_error(changeset, :buyer_review, "добавьте комментарий для низкой оценки")
    else
      changeset
    end
  end

  defp normalize_rating(value) when is_integer(value), do: value

  defp normalize_rating(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {rating, ""} -> rating
      _ -> nil
    end
  end

  defp normalize_rating(_value), do: nil

  defp normalize_review(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp normalize_review(_value), do: nil

  defp get_deal!(id) do
    Deal
    |> preload([:listing, :seller, :buyer])
    |> Repo.get!(id)
  end
end
