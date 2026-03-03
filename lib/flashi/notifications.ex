defmodule Flashi.Notifications do
  @moduledoc """
  Notification delivery, persistence, and notification center helpers.
  """

  import Ecto.Query, warn: false

  alias Flashi.Accounts
  alias Flashi.Billing.Payment
  alias Flashi.Catalog
  alias Flashi.Catalog.{Listing, ListingRevision}
  alias Flashi.Messaging.{Conversation, Message}
  alias Flashi.Notifications.{Follow, Notification, SavedSearch}
  alias Flashi.Repo
  alias Flashi.Trust.Deal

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

  @spec list_followed_sellers(Flashi.Accounts.User.t() | nil) :: [Follow.t()]
  def list_followed_sellers(nil), do: []

  def list_followed_sellers(user) do
    Follow
    |> where([follow], follow.follower_id == ^user.id)
    |> order_by([follow], desc: follow.inserted_at)
    |> preload([follow], [:seller])
    |> Repo.all()
  end

  @spec list_saved_searches(Flashi.Accounts.User.t() | nil) :: [SavedSearch.t()]
  def list_saved_searches(nil), do: []

  def list_saved_searches(user) do
    SavedSearch
    |> where([saved_search], saved_search.user_id == ^user.id)
    |> order_by([saved_search], desc: saved_search.inserted_at)
    |> Repo.all()
  end

  @spec save_search(Flashi.Accounts.User.t(), map()) ::
          {:ok, SavedSearch.t()} | {:error, Ecto.Changeset.t()}
  def save_search(user, attrs) do
    normalized_attrs = %{
      user_id: user.id,
      query: Map.get(attrs, "query") || Map.get(attrs, :query),
      city: normalize_city(Map.get(attrs, "city") || Map.get(attrs, :city) || user.city)
    }

    case get_saved_search(user.id, normalized_attrs.query, normalized_attrs.city) do
      %SavedSearch{} = saved_search ->
        {:ok, saved_search}

      nil ->
        %SavedSearch{}
        |> SavedSearch.changeset(normalized_attrs)
        |> Repo.insert()
    end
  end

  @spec delete_saved_search(Flashi.Accounts.User.t(), Ecto.UUID.t() | String.t()) ::
          :ok | {:error, :not_found}
  def delete_saved_search(user, saved_search_id) do
    with {:ok, normalized_id} <- Ecto.UUID.cast(saved_search_id),
         %SavedSearch{} = saved_search <- get_saved_search_by_id(user.id, normalized_id) do
      Repo.delete!(saved_search)
      :ok
    else
      :error -> {:error, :not_found}
      nil -> {:error, :not_found}
    end
  end

  @spec notify_new_interest(Conversation.t()) ::
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_new_interest(%Conversation{} = conversation) do
    buyer_name = notification_actor_name(conversation.buyer)

    create_notification_if_enabled(conversation.seller_id, "messages", %{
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
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_new_message(%Conversation{} = conversation, %Message{} = message) do
    recipient_id =
      if message.sender_id == conversation.buyer_id,
        do: conversation.seller_id,
        else: conversation.buyer_id

    actor_id = message.sender_id
    actor_name = notification_actor_name(message.sender)

    create_notification_if_enabled(recipient_id, "messages", %{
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
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_listing_approved(%Listing{} = listing) do
    create_notification_if_enabled(listing.user_id, "listing_updates", %{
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
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_listing_flagged(%Listing{} = listing) do
    create_notification_if_enabled(listing.user_id, "listing_updates", %{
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
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_listing_expired(%Listing{} = listing) do
    create_notification_if_enabled(listing.user_id, "listing_updates", %{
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
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_listing_revision_approved(%Listing{} = listing, %ListingRevision{} = revision) do
    create_notification_if_enabled(listing.user_id, "listing_updates", %{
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
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_listing_revision_rejected(%Listing{} = listing, %ListingRevision{} = revision) do
    create_notification_if_enabled(listing.user_id, "listing_updates", %{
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

  @spec notify_boost_activated(Listing.t(), Payment.t()) ::
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_boost_activated(%Listing{} = listing, %Payment{} = payment) do
    create_notification_if_enabled(listing.user_id, "listing_updates", %{
      user_id: listing.user_id,
      type: :boost_activated,
      title: "Продвижение включено",
      body:
        "YooKassa подтвердила оплату #{payment.amount |> Catalog.format_price(:fixed)}. Карточка «#{listing.title}» поднята в ленте.",
      data: %{
        "listing_id" => listing.id,
        "payment_id" => payment.id,
        "path" => "/listings/#{listing.id}/pending"
      }
    })
  end

  @spec notify_boost_payment_failed(Listing.t(), Payment.t()) ::
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_boost_payment_failed(%Listing{} = listing, %Payment{} = payment) do
    create_notification_if_enabled(listing.user_id, "listing_updates", %{
      user_id: listing.user_id,
      type: :boost_payment_failed,
      title: "Продвижение не включено",
      body:
        "YooKassa не подтвердила оплату #{payment.amount |> Catalog.format_price(:fixed)} для объявления «#{listing.title}». Попробуйте снова.",
      data: %{
        "listing_id" => listing.id,
        "payment_id" => payment.id,
        "path" => "/listings/#{listing.id}/pending"
      }
    })
  end

  @spec notify_deal_pending_confirmation(Deal.t()) ::
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_deal_pending_confirmation(%Deal{} = deal) do
    seller_name = notification_actor_name(deal.seller)

    create_notification_if_enabled(deal.buyer_id, "deal_updates", %{
      user_id: deal.buyer_id,
      actor_user_id: deal.seller_id,
      type: :deal_pending_confirmation,
      title: "Нужно подтвердить сделку",
      body:
        "#{seller_name} отметил(а) объявление «#{deal.listing.title}» как проданное. Подтвердите сделку в чате.",
      data: %{
        "deal_id" => deal.id,
        "conversation_id" => deal.conversation_id,
        "listing_id" => deal.listing_id,
        "path" => "/chats/#{deal.conversation_id}"
      }
    })
  end

  @spec notify_deal_confirmed(Deal.t()) ::
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_deal_confirmed(%Deal{} = deal) do
    buyer_name = notification_actor_name(deal.buyer)

    create_notification_if_enabled(deal.seller_id, "deal_updates", %{
      user_id: deal.seller_id,
      actor_user_id: deal.buyer_id,
      type: :deal_confirmed,
      title: "Сделка подтверждена",
      body: "#{buyer_name} подтвердил(а) сделку по объявлению «#{deal.listing.title}».",
      data: %{
        "deal_id" => deal.id,
        "conversation_id" => deal.conversation_id,
        "listing_id" => deal.listing_id,
        "path" => "/chats/#{deal.conversation_id}"
      }
    })
  end

  @spec notify_deal_auto_closed(Deal.t()) ::
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_deal_auto_closed(%Deal{} = deal) do
    create_notification_if_enabled(deal.seller_id, "deal_updates", %{
      user_id: deal.seller_id,
      type: :deal_auto_closed,
      title: "Сделка закрыта автоматически",
      body:
        "Flashi автоматически закрыл сделку по объявлению «#{deal.listing.title}», потому что покупатель не подтвердил её за 24 часа.",
      data: %{
        "deal_id" => deal.id,
        "conversation_id" => deal.conversation_id,
        "listing_id" => deal.listing_id,
        "path" => "/chats/#{deal.conversation_id}"
      }
    })
  end

  @spec notify_deal_reminder(Deal.t()) ::
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_deal_reminder(%Deal{} = deal) do
    seller_name = notification_actor_name(deal.seller)

    create_notification_if_enabled(deal.buyer_id, "deal_updates", %{
      user_id: deal.buyer_id,
      actor_user_id: deal.seller_id,
      type: :deal_reminder,
      title: "Напоминание по сделке",
      body:
        "#{seller_name} ждёт подтверждения по объявлению «#{deal.listing.title}». Откройте чат, чтобы завершить сделку.",
      data: %{
        "deal_id" => deal.id,
        "conversation_id" => deal.conversation_id,
        "listing_id" => deal.listing_id,
        "path" => "/chats/#{deal.conversation_id}"
      }
    })
  end

  @spec notify_deal_rating_requested(Deal.t()) ::
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_deal_rating_requested(%Deal{} = deal) do
    seller_name = notification_actor_name(deal.seller)

    create_notification_if_enabled(deal.buyer_id, "deal_updates", %{
      user_id: deal.buyer_id,
      actor_user_id: deal.seller_id,
      type: :deal_rating_requested,
      title: "Оцените продавца",
      body:
        "Сделка по объявлению «#{deal.listing.title}» завершена. Поделитесь впечатлением о продавце #{seller_name} в чате.",
      data: %{
        "deal_id" => deal.id,
        "conversation_id" => deal.conversation_id,
        "listing_id" => deal.listing_id,
        "path" => "/chats/#{deal.conversation_id}"
      }
    })
  end

  @spec notify_deal_unverified(Deal.t()) ::
          {:ok, Notification.t() | :disabled} | {:error, Ecto.Changeset.t()}
  def notify_deal_unverified(%Deal{} = deal) do
    seller_name = notification_actor_name(deal.seller)

    create_notification_if_enabled(deal.buyer_id, "deal_updates", %{
      user_id: deal.buyer_id,
      actor_user_id: deal.seller_id,
      type: :deal_unverified,
      title: "Сделка закрыта без подтверждения",
      body:
        "#{seller_name} закрыл(а) сделку по объявлению «#{deal.listing.title}» без подтверждения покупателя.",
      data: %{
        "deal_id" => deal.id,
        "conversation_id" => deal.conversation_id,
        "listing_id" => deal.listing_id,
        "path" => "/chats/#{deal.conversation_id}"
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
        create_notification_if_enabled(follower_id, "seller_follows", %{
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

  @spec notify_saved_search_matches(Listing.t()) :: :ok
  def notify_saved_search_matches(%Listing{} = listing) do
    searchable_text = "#{listing.title} #{listing.description}" |> String.downcase()
    listing_city = normalize_city(listing.city)

    SavedSearch
    |> where([saved_search], saved_search.city == ^listing_city)
    |> Repo.all()
    |> Enum.each(fn saved_search ->
      if saved_search.user_id != listing.user_id and
           String.contains?(searchable_text, String.downcase(saved_search.query)) do
        _ =
          create_notification_if_enabled(saved_search.user_id, "saved_searches", %{
            user_id: saved_search.user_id,
            actor_user_id: listing.user_id,
            type: :saved_search_match,
            title: "Совпадение в сохранённом поиске",
            body:
              "Появилось новое объявление «#{listing.title}» по запросу «#{saved_search.query}».",
            data: %{
              "listing_id" => listing.id,
              "saved_search_id" => saved_search.id,
              "path" => "/listings/#{listing.id}"
            }
          })
      end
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

  defp get_saved_search_by_id(user_id, saved_search_id) do
    SavedSearch
    |> where(
      [saved_search],
      saved_search.user_id == ^user_id and saved_search.id == ^saved_search_id
    )
    |> Repo.one()
  end

  defp get_saved_search(user_id, query, city) when is_binary(query) do
    normalized_query = String.trim(query)

    if normalized_query == "" do
      nil
    else
      SavedSearch
      |> where(
        [saved_search],
        saved_search.user_id == ^user_id and saved_search.query == ^normalized_query and
          saved_search.city == ^city
      )
      |> Repo.one()
    end
  end

  defp get_saved_search(_user_id, _query, _city), do: nil

  defp create_notification_if_enabled(user_id, preference_key, attrs) do
    user = Accounts.get_user(user_id)

    if Accounts.notification_enabled?(user, preference_key) do
      create_notification(attrs)
    else
      {:ok, :disabled}
    end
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

  defp normalize_city(nil), do: "moscow"

  defp normalize_city(city) do
    city
    |> to_string()
    |> String.trim()
    |> String.downcase()
    |> case do
      "" -> "moscow"
      normalized -> normalized
    end
  end
end
