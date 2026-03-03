defmodule Flashi.Trust do
  @moduledoc """
  Minimal deals and confirmation flow for listing handoff.
  """

  import Ecto.Changeset, only: [change: 2]
  import Ecto.Query, warn: false

  alias Flashi.Accounts.User
  alias Flashi.Messaging.Conversation
  alias Flashi.Repo
  alias Flashi.Trust.Deal

  @spec list_user_deals(User.t() | nil) :: [Deal.t()]
  def list_user_deals(nil), do: []

  def list_user_deals(user) do
    Deal
    |> where([deal], deal.seller_id == ^user.id or deal.buyer_id == ^user.id)
    |> order_by([deal], desc: deal.updated_at, desc: deal.inserted_at)
    |> preload([:listing, :seller, :buyer])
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
          {:ok, deal} -> {:ok, deal}
          {:error, %Ecto.Changeset{} = changeset} -> {:error, changeset}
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
          {:ok, updated_deal} -> {:ok, updated_deal}
          {:error, %Ecto.Changeset{}} -> {:error, :invalid_state}
        end
    end
  end

  @spec finalize_unverified(Deal.t(), User.t()) ::
          {:ok, Deal.t()} | {:error, :forbidden | :invalid_state}
  def finalize_unverified(%Deal{} = deal, %User{} = seller) do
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
          {:ok, updated_deal} -> {:ok, updated_deal}
          {:error, %Ecto.Changeset{}} -> {:error, :invalid_state}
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

  defp get_deal!(id) do
    Deal
    |> preload([:listing, :seller, :buyer])
    |> Repo.get!(id)
  end
end
