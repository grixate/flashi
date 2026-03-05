defmodule Flashi.Messaging do
  @moduledoc """
  Conversation, messaging, and lightweight real-time thread updates.
  """

  import Ecto.Changeset, only: [change: 2]
  import Ecto.Query, warn: false

  alias Flashi.Catalog.Listing
  alias Flashi.Messaging.{Conversation, Message}
  alias Flashi.Notifications
  alias Flashi.Repo

  @spec list_conversations(Flashi.Accounts.User.t()) :: [Conversation.t()]
  def list_conversations(user) do
    Conversation
    |> where(
      [conversation],
      conversation.buyer_id == ^user.id or conversation.seller_id == ^user.id
    )
    |> order_by([conversation],
      desc: conversation.last_message_at,
      desc: conversation.inserted_at
    )
    |> preload([listing: :category, buyer: [], seller: []])
    |> Repo.all()
  end

  @spec get_conversation_for_user(Ecto.UUID.t() | nil, Flashi.Accounts.User.t()) ::
          Conversation.t() | nil
  def get_conversation_for_user(nil, _user), do: nil

  def get_conversation_for_user(id, user) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} ->
        Conversation
        |> where(
          [conversation],
          conversation.id == ^uuid and
            (conversation.buyer_id == ^user.id or conversation.seller_id == ^user.id)
        )
        |> preload([listing: :category, buyer: [], seller: []])
        |> Repo.one()

      :error ->
        nil
    end
  end

  @spec get_message(Ecto.UUID.t() | nil) :: Message.t() | nil
  def get_message(nil), do: nil

  def get_message(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> Repo.get(Message, uuid)
      :error -> nil
    end
  end

  @spec list_messages(Conversation.t()) :: [Message.t()]
  def list_messages(%Conversation{id: conversation_id}) do
    Message
    |> where([message], message.conversation_id == ^conversation_id)
    |> order_by([message], asc: message.inserted_at)
    |> preload([:sender])
    |> Repo.all()
  end

  @spec change_message(Message.t(), map()) :: Ecto.Changeset.t()
  def change_message(%Message{} = message, attrs \\ %{}) do
    Message.changeset(message, attrs)
  end

  @spec flash_interest(Listing.t(), Flashi.Accounts.User.t()) ::
          {:ok, Conversation.t()} | {:error, :listing_unavailable | :own_listing}
  def flash_interest(%Listing{} = listing, buyer) do
    cond do
      listing.user_id == buyer.id ->
        {:error, :own_listing}

      listing.status != :active ->
        {:error, :listing_unavailable}

      true ->
        case get_conversation_by_listing_and_buyer(listing.id, buyer.id) do
          nil ->
            now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

            %Conversation{}
            |> Conversation.changeset(%{
              listing_id: listing.id,
              buyer_id: buyer.id,
              seller_id: listing.user_id,
              buyer_last_read_at: now
            })
            |> Repo.insert()
            |> case do
              {:ok, conversation} ->
                conversation = get_conversation_for_user(conversation.id, buyer)
                broadcast_conversation_update(conversation)
                _ = Notifications.notify_new_interest(conversation)
                {:ok, conversation}

              {:error, changeset} ->
                {:error, changeset}
            end

          conversation ->
            {:ok, conversation}
        end
    end
  end

  @spec create_message(Conversation.t(), Flashi.Accounts.User.t(), map()) ::
          {:ok, Message.t()}
          | {:error, Ecto.Changeset.t()}
          | {:error, :forbidden | :conversation_closed}
  def create_message(%Conversation{} = conversation, sender, attrs) do
    cond do
      not participant?(conversation, sender) ->
        {:error, :forbidden}

      conversation.status == :closed ->
        {:error, :conversation_closed}

      true ->
        now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

        changeset =
          %Message{}
          |> Message.changeset(%{
            conversation_id: conversation.id,
            sender_id: sender.id,
            body: Map.get(attrs, "body") || Map.get(attrs, :body)
          })

        case Repo.transaction(fn ->
               case Repo.insert(changeset) do
                 {:ok, message} ->
                   update_attrs = %{
                     last_message_preview: preview(message.body),
                     last_message_at: now
                   }

                   update_attrs =
                     if sender.id == conversation.buyer_id do
                       Map.put(update_attrs, :buyer_last_read_at, now)
                     else
                       Map.put(update_attrs, :seller_last_read_at, now)
                     end

                   case conversation |> change(update_attrs) |> Repo.update() do
                     {:ok, updated_conversation} ->
                       mark_incoming_messages_read(updated_conversation, sender)
                       message = Repo.preload(message, [:sender])

                       updated_conversation =
                         get_conversation_for_user(updated_conversation.id, sender)

                       {message, updated_conversation}

                     {:error, conversation_changeset} ->
                       Repo.rollback(conversation_changeset)
                   end

                 {:error, message_changeset} ->
                   Repo.rollback(message_changeset)
               end
             end) do
          {:ok, {message, updated_conversation}} ->
            broadcast_message(message)
            broadcast_conversation_update(updated_conversation)
            _ = Notifications.notify_new_message(updated_conversation, message)
            {:ok, message}

          {:error, %Ecto.Changeset{} = changeset} ->
            {:error, changeset}
        end
    end
  end

  @spec mark_conversation_read(Conversation.t(), Flashi.Accounts.User.t()) ::
          {:ok, Conversation.t()}
  def mark_conversation_read(%Conversation{} = conversation, user) do
    if participant?(conversation, user) do
      now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

      Message
      |> where(
        [message],
        message.conversation_id == ^conversation.id and message.sender_id != ^user.id and
          is_nil(message.read_at)
      )
      |> Repo.update_all(set: [read_at: now])

      update_attrs =
        if user.id == conversation.buyer_id do
          %{buyer_last_read_at: now}
        else
          %{seller_last_read_at: now}
        end

      {:ok, _} = conversation |> change(update_attrs) |> Repo.update()
      refreshed = get_conversation_for_user(conversation.id, user)
      broadcast_conversation_update(refreshed)
      {:ok, refreshed}
    else
      {:ok, conversation}
    end
  end

  @spec unread_count(Conversation.t(), Flashi.Accounts.User.t()) :: non_neg_integer()
  def unread_count(%Conversation{} = conversation, user) do
    Message
    |> where(
      [message],
      message.conversation_id == ^conversation.id and message.sender_id != ^user.id and
        is_nil(message.read_at)
    )
    |> Repo.aggregate(:count, :id)
  end

  @spec counterpart(Conversation.t(), Flashi.Accounts.User.t()) :: Flashi.Accounts.User.t()
  def counterpart(%Conversation{} = conversation, user) do
    if conversation.buyer_id == user.id, do: conversation.seller, else: conversation.buyer
  end

  @spec subscribe_user(Flashi.Accounts.User.t() | nil) :: :ok
  def subscribe_user(nil), do: :ok

  def subscribe_user(user) do
    Phoenix.PubSub.subscribe(Flashi.PubSub, user_topic(user.id))
  end

  @spec subscribe_conversation(Conversation.t() | nil) :: :ok
  def subscribe_conversation(nil), do: :ok

  def subscribe_conversation(%Conversation{id: conversation_id}) do
    Phoenix.PubSub.subscribe(Flashi.PubSub, conversation_topic(conversation_id))
  end

  def conversation_topic(conversation_id), do: "conversation:#{conversation_id}"
  def user_topic(user_id), do: "user:#{user_id}:conversations"

  defp get_conversation_by_listing_and_buyer(listing_id, buyer_id) do
    Conversation
    |> where(
      [conversation],
      conversation.listing_id == ^listing_id and conversation.buyer_id == ^buyer_id
    )
    |> preload([listing: :category, buyer: [], seller: []])
    |> Repo.one()
  end

  defp participant?(conversation, user) do
    user.id in [conversation.buyer_id, conversation.seller_id]
  end

  defp preview(body) do
    body
    |> String.trim()
    |> String.slice(0, 280)
  end

  defp mark_incoming_messages_read(conversation, sender) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    Message
    |> where(
      [message],
      message.conversation_id == ^conversation.id and message.sender_id != ^sender.id and
        is_nil(message.read_at)
    )
    |> Repo.update_all(set: [read_at: now])
  end

  defp broadcast_message(%Message{} = message) do
    Phoenix.PubSub.broadcast(
      Flashi.PubSub,
      conversation_topic(message.conversation_id),
      {:message_created, message.id}
    )
  end

  defp broadcast_conversation_update(%Conversation{} = conversation) do
    for user_id <- [conversation.buyer_id, conversation.seller_id] do
      Phoenix.PubSub.broadcast(
        Flashi.PubSub,
        user_topic(user_id),
        {:conversation_updated, conversation.id}
      )
    end

    :ok
  end
end
