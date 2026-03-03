defmodule Flashi.Notifications do
  @moduledoc """
  Notification delivery, persistence, and notification center helpers.
  """

  import Ecto.Query, warn: false

  alias Flashi.Catalog.{Listing, ListingRevision}
  alias Flashi.Messaging.{Conversation, Message}
  alias Flashi.Notifications.{Follow, Notification}
  alias Flashi.Repo

  @spec list_notifications(Flashi.Accounts.User.t() | nil) :: [Notification.t()]
  def list_notifications(nil), do: []

  def list_notifications(user) do
    Notification
    |> where([notification], notification.user_id == ^user.id)
    |> order_by([notification],
      desc: is_nil(notification.read_at),
      desc: notification.inserted_at
    )
    |> preload([:actor_user])
    |> Repo.all()
  end

  @spec unread_count(Flashi.Accounts.User.t() | nil) :: non_neg_integer()
  def unread_count(nil), do: 0

  def unread_count(user) do
    Notification
    |> where([notification], notification.user_id == ^user.id and is_nil(notification.read_at))
    |> Repo.aggregate(:count, :id)
  end

  @spec mark_all_read(Flashi.Accounts.User.t() | nil) :: :ok
  def mark_all_read(nil), do: :ok

  def mark_all_read(user) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    Notification
    |> where([notification], notification.user_id == ^user.id and is_nil(notification.read_at))
    |> Repo.update_all(set: [read_at: now])

    :ok
  end

  @spec follow_seller(Flashi.Accounts.User.t(), Flashi.Accounts.User.t()) ::
          {:ok, Follow.t()} | {:error, :cannot_follow_self | Ecto.Changeset.t()}
  def follow_seller(follower, seller) do
    cond do
      follower.id == seller.id ->
        {:error, :cannot_follow_self}

      true ->
        case get_follow(follower.id, seller.id) do
          %Follow{} = follow ->
            {:ok, follow}

          nil ->
            %Follow{}
            |> Follow.changeset(%{follower_id: follower.id, seller_id: seller.id})
            |> Repo.insert()
        end
    end
  end

  @spec unfollow_seller(Flashi.Accounts.User.t(), Flashi.Accounts.User.t()) ::
          :ok | {:error, :cannot_follow_self}
  def unfollow_seller(follower, seller) do
    if follower.id == seller.id do
      {:error, :cannot_follow_self}
    else
      Follow
      |> where([follow], follow.follower_id == ^follower.id and follow.seller_id == ^seller.id)
      |> Repo.delete_all()

      :ok
    end
  end

  @spec following?(Flashi.Accounts.User.t() | nil, Flashi.Accounts.User.t() | nil) :: boolean()
  def following?(nil, _seller), do: false
  def following?(_follower, nil), do: false

  def following?(follower, seller) do
    not is_nil(get_follow(follower.id, seller.id))
  end

  @spec follower_count(Flashi.Accounts.User.t() | nil) :: non_neg_integer()
  def follower_count(nil), do: 0

  def follower_count(seller) do
    Follow
    |> where([follow], follow.seller_id == ^seller.id)
    |> Repo.aggregate(:count, :id)
  end

  @spec notify_new_interest(Conversation.t()) ::
          {:ok, Notification.t()} | {:error, Ecto.Changeset.t()}
  def notify_new_interest(%Conversation{} = conversation) do
    buyer_name = notification_actor_name(conversation.buyer)

    create_notification(%{
      user_id: conversation.seller_id,
      actor_user_id: conversation.buyer_id,
      type: :new_interest,
      title: "Новый интерес",
      body: "#{buyer_name} открыл диалог по объявлению «#{conversation.listing.title}».",
      data: %{
        "conversation_id" => conversation.id,
        "listing_id" => conversation.listing_id,
        "path" => "/chats/#{conversation.id}"
      }
    })
  end

  @spec notify_new_message(Conversation.t(), Message.t()) ::
          {:ok, Notification.t()} | {:error, Ecto.Changeset.t()}
  def notify_new_message(%Conversation{} = conversation, %Message{} = message) do
    recipient_id =
      if message.sender_id == conversation.buyer_id,
        do: conversation.seller_id,
        else: conversation.buyer_id

    actor_id = message.sender_id
    actor_name = notification_actor_name(message.sender)

    create_notification(%{
      user_id: recipient_id,
      actor_user_id: actor_id,
      type: :new_message,
      title: "Новое сообщение",
      body: "#{actor_name}: #{message.body}",
      data: %{
        "conversation_id" => conversation.id,
        "listing_id" => conversation.listing_id,
        "path" => "/chats/#{conversation.id}"
      }
    })
  end

  @spec notify_listing_approved(Listing.t()) ::
          {:ok, Notification.t()} | {:error, Ecto.Changeset.t()}
  def notify_listing_approved(%Listing{} = listing) do
    create_notification(%{
      user_id: listing.user_id,
      type: :listing_approved,
      title: "Объявление одобрено",
      body: "Объявление «#{listing.title}» прошло модерацию и попало в ленту.",
      data: %{
        "listing_id" => listing.id,
        "path" => "/listings/#{listing.id}/pending"
      }
    })
  end

  @spec notify_listing_flagged(Listing.t()) ::
          {:ok, Notification.t()} | {:error, Ecto.Changeset.t()}
  def notify_listing_flagged(%Listing{} = listing) do
    create_notification(%{
      user_id: listing.user_id,
      type: :listing_flagged,
      title: "Объявление на проверке",
      body: "Объявление «#{listing.title}» было отмечено и скрыто до ручной проверки.",
      data: %{
        "listing_id" => listing.id,
        "path" => "/listings/#{listing.id}/pending"
      }
    })
  end

  @spec notify_listing_expired(Listing.t()) ::
          {:ok, Notification.t()} | {:error, Ecto.Changeset.t()}
  def notify_listing_expired(%Listing{} = listing) do
    create_notification(%{
      user_id: listing.user_id,
      type: :listing_expired,
      title: "Срок объявления истёк",
      body: "Объявление «#{listing.title}» снято с ленты. Его можно переопубликовать.",
      data: %{
        "listing_id" => listing.id,
        "path" => "/listings/#{listing.id}/pending"
      }
    })
  end

  @spec notify_listing_revision_approved(Listing.t(), ListingRevision.t()) ::
          {:ok, Notification.t()} | {:error, Ecto.Changeset.t()}
  def notify_listing_revision_approved(%Listing{} = listing, %ListingRevision{} = revision) do
    create_notification(%{
      user_id: listing.user_id,
      type: :listing_revision_approved,
      title: "Изменения применены",
      body: "Обновление для объявления «#{revision.title}» прошло модерацию и уже опубликовано.",
      data: %{
        "listing_id" => listing.id,
        "listing_revision_id" => revision.id,
        "path" => "/listings/#{listing.id}/pending"
      }
    })
  end

  @spec notify_listing_revision_rejected(Listing.t(), ListingRevision.t()) ::
          {:ok, Notification.t()} | {:error, Ecto.Changeset.t()}
  def notify_listing_revision_rejected(%Listing{} = listing, %ListingRevision{} = revision) do
    create_notification(%{
      user_id: listing.user_id,
      type: :listing_revision_rejected,
      title: "Изменения отклонены",
      body:
        "Обновление для объявления «#{revision.title}» отклонено модерацией. Исходная карточка остаётся активной.",
      data: %{
        "listing_id" => listing.id,
        "listing_revision_id" => revision.id,
        "path" => "/listings/#{listing.id}/pending"
      }
    })
  end

  @spec notify_followers_about_listing(Listing.t()) :: :ok
  def notify_followers_about_listing(%Listing{} = listing) do
    seller_name = notification_actor_name(listing.user)

    Follow
    |> where([follow], follow.seller_id == ^listing.user_id)
    |> select([follow], follow.follower_id)
    |> Repo.all()
    |> Enum.each(fn follower_id ->
      _ =
        create_notification(%{
          user_id: follower_id,
          actor_user_id: listing.user_id,
          type: :followed_seller_posted,
          title: "Новый лот у продавца",
          body: "#{seller_name} опубликовал(а) новое объявление «#{listing.title}».",
          data: %{
            "listing_id" => listing.id,
            "path" => "/listings/#{listing.id}"
          }
        })
    end)

    :ok
  end

  @spec subscribe_user(Flashi.Accounts.User.t() | nil) :: :ok
  def subscribe_user(nil), do: :ok

  def subscribe_user(user) do
    Phoenix.PubSub.subscribe(Flashi.PubSub, user_topic(user.id))
  end

  def user_topic(user_id), do: "user:#{user_id}:notifications"

  defp get_follow(follower_id, seller_id) do
    Follow
    |> where([follow], follow.follower_id == ^follower_id and follow.seller_id == ^seller_id)
    |> Repo.one()
  end

  defp create_notification(attrs) do
    %Notification{}
    |> Notification.changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, notification} ->
        broadcast_notification(notification)
        {:ok, Repo.preload(notification, [:actor_user])}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  defp broadcast_notification(notification) do
    Phoenix.PubSub.broadcast(
      Flashi.PubSub,
      user_topic(notification.user_id),
      {:notification_created, notification.id}
    )
  end

  defp notification_actor_name(nil), do: "Пользователь"

  defp notification_actor_name(actor) do
    actor.display_name || actor.email || "Пользователь"
  end
end
