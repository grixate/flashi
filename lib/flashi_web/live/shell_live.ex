defmodule FlashiWeb.ShellLive do
  @moduledoc false

  use FlashiWeb, :live_view

  alias Flashi.{Accounts, Admin, Billing, Catalog, Messaging, Moderation, Notifications, Trust}
  alias Flashi.Catalog.Listing
  alias Flashi.Messaging.Message

  @sections %{
    admin: %{
      title: "Админ-панель",
      subtitle:
        "Очереди модерации, обращения и операционные метрики будут собраны в отдельных LiveView-секциях."
    },
    chat_thread: %{
      title: "Диалог",
      subtitle: "Реалтайм-чат будет идти через topic conversation:{conversation_id}."
    },
    chats: %{
      title: "Чаты",
      subtitle: "Сегментированный список диалогов и карточек продавца."
    },
    create_listing: %{
      title: "Новое объявление",
      subtitle: "Форма публикации теперь сохраняет реальные объявления в базу данных."
    },
    feed: %{
      title: "Лента",
      subtitle: "DB-backed витрина активных объявлений с базовой сортировкой."
    },
    listing: %{
      title: "Карточка объявления",
      subtitle: "Полноразмерный просмотр активного или истёкшего объявления."
    },
    listing_pending: %{
      title: "Модерация",
      subtitle: "Публичная ссылка доступна сразу, пока объявление ждёт проверки."
    },
    notifications: %{
      title: "Уведомления",
      subtitle:
        "In-app notification center и unread-счётчики получат real-time доставку через user:{user_id}."
    },
    profile: %{
      title: "Профиль",
      subtitle: "Личный кабинет продавца, его карточки и базовые настройки."
    },
    search: %{
      title: "Поиск",
      subtitle: "Простой поиск по активным объявлениям поверх PostgreSQL."
    },
    settings: %{
      title: "Настройки",
      subtitle: "Тема, linked accounts и уведомления собраны на одной странице."
    },
    user: %{
      title: "Публичный профиль",
      subtitle: "Профиль продавца, подписки и отзывы."
    }
  }

  @impl true
  def mount(_params, _session, socket) do
    changeset = Catalog.change_listing(%Listing{}, %{}, user: socket.assigns[:current_user])
    message_changeset = Messaging.change_message(%Message{}, %{})

    if connected?(socket) do
      Messaging.subscribe_user(socket.assigns[:current_user])
      Notifications.subscribe_user(socket.assigns[:current_user])
    end

    {:ok,
     assign(socket,
       admin_audit_events: [],
       admin_panel: "queue",
       admin_moderation_queue: [],
       admin_appeals: [],
       admin_queue_filter: "all",
       admin_signal_filter: "all",
       admin_recent_users: [],
       admin_reports: [],
       admin_stats: %{},
       boost_options: Billing.boost_options(),
       categories: Catalog.category_options(),
       conditions: Catalog.condition_options(),
       deal_rating_options: deal_rating_options(),
       price_types: Catalog.price_type_options(),
       share_targets: Catalog.share_target_options(),
       chat_rows: [],
       conversation: nil,
       conversation_deal: nil,
       conversation_counterpart: nil,
       conversation_listing_status: nil,
       conversation_title: nil,
       conversations: [],
       feed_cards: [],
       followed_sellers: [],
       follows_public_user: false,
       listings: [],
       listing: nil,
       latest_revision: nil,
       appeal_form: nil,
       deal_review_form: empty_deal_review_form(),
       listing_payments: [],
       message_form: to_form(message_changeset, as: :message),
       messages: [],
       notifications: [],
       notification_filter: "all",
       public_user: nil,
       public_user_follower_count: 0,
       profile_action_deals: [],
       profile_boost_summary: Billing.boost_dashboard(nil),
       profile_completed_deals: [],
       profile_deals: [],
       profile_listings: [],
       profile_reviews: [],
       public_user_reviews: [],
       report_form: nil,
       revision_form: nil,
       saved_searches: [],
       search_query: "",
       subscribed_conversation_id: nil,
       identity_tiers: Accounts.identity_tiers(),
       notification_count: Notifications.unread_count(socket.assigns[:current_user]),
       page_copy: Map.fetch!(@sections, :feed),
       listing_form: to_form(changeset, as: :listing),
       current_user: socket.assigns[:current_user],
       theme: socket.assigns[:theme] || "dark"
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    action = socket.assigns.live_action
    base_copy = Map.fetch!(@sections, action)

    {assigns, page_copy} =
      case action do
        :admin ->
          dashboard = Admin.dashboard()

          {%{
             admin_appeals: Moderation.open_appeals(),
             admin_audit_events: dashboard.audit_events,
             admin_panel: normalize_admin_panel(params["panel"]),
             admin_stats: dashboard.stats,
             admin_moderation_queue: dashboard.moderation_queue,
             admin_queue_filter: normalize_admin_queue_filter(params["queue"]),
             admin_signal_filter: normalize_admin_signal_filter(params["signal"]),
             admin_recent_users: dashboard.recent_users,
             admin_reports: Moderation.open_reports()
           }, base_copy}

        :feed ->
          listings = Catalog.list_feed_listings()

          {%{listings: listings, feed_cards: Enum.map(listings, &Catalog.listing_card/1)},
           base_copy}

        :search ->
          query = params["q"] || ""
          listings = Catalog.search_listings(query)

          {%{
             search_query: query,
             listings: listings,
             saved_searches: Notifications.list_saved_searches(socket.assigns.current_user)
           }, base_copy}

        :create_listing ->
          changeset = Catalog.change_listing(%Listing{}, %{}, user: socket.assigns.current_user)
          {%{listing_form: to_form(changeset, as: :listing)}, base_copy}

        :notifications ->
          {%{notifications: Notifications.list_notifications(socket.assigns.current_user)},
           base_copy}

        :chats ->
          {conversations, chat_rows} = chat_assigns(socket.assigns.current_user)
          {%{conversations: conversations, chat_rows: chat_rows}, base_copy}

        :chat_thread ->
          {load_chat_thread_assigns(socket, params["id"]), base_copy}

        :listing ->
          listing =
            params["id"]
            |> Catalog.get_listing()
            |> maybe_track_listing_view(socket.assigns.current_user)

          {
            %{
              listing: listing,
              listing_payments: build_listing_payments(listing, socket.assigns.current_user),
              report_form: build_report_form(listing, socket.assigns.current_user)
            },
            listing_page_copy(base_copy, listing)
          }

        :listing_pending ->
          listing = Catalog.get_listing(params["id"])
          latest_revision = Catalog.get_latest_listing_revision(listing)

          {
            %{
              appeal_form: build_appeal_form(listing, socket.assigns.current_user),
              listing: listing,
              listing_payments: build_listing_payments(listing, socket.assigns.current_user),
              latest_revision: latest_revision,
              revision_form: build_revision_form(listing, socket.assigns.current_user)
            },
            pending_page_copy(base_copy, listing)
          }

        :profile ->
          user = socket.assigns.current_user
          profile_deals = user |> Trust.list_user_deals() |> prioritize_profile_deals(user)

          {profile_action_deals, profile_completed_deals} =
            split_profile_deals(profile_deals, user)

          {%{
             profile_action_deals: profile_action_deals,
             profile_boost_summary: Billing.boost_dashboard(user),
             profile_completed_deals: profile_completed_deals,
             profile_deals: profile_deals,
             profile_reviews: Trust.list_received_reviews(user),
             profile_listings: if(user, do: Catalog.list_user_listings(user), else: [])
           }, base_copy}

        :settings ->
          {%{
             saved_searches: Notifications.list_saved_searches(socket.assigns.current_user),
             followed_sellers: Notifications.list_followed_sellers(socket.assigns.current_user)
           }, base_copy}

        :user ->
          public_user = Accounts.get_user(params["id"])

          profile_listings =
            if(public_user,
              do: Catalog.list_user_listings(public_user, status: :active),
              else: []
            )

          {follow_state, follower_count} =
            if public_user do
              {
                Notifications.following?(socket.assigns.current_user, public_user),
                Notifications.follower_count(public_user)
              }
            else
              {false, 0}
            end

          {%{
             public_user: public_user,
             public_user_follower_count: follower_count,
             follows_public_user: follow_state,
             profile_listings: profile_listings,
             public_user_reviews:
               if(public_user, do: Trust.list_received_reviews(public_user), else: [])
           }, base_copy}

        _ ->
          {%{}, base_copy}
      end

    {:noreply,
     socket
     |> assign(assigns)
     |> assign(:page_copy, page_copy)
     |> assign(:page_title, page_copy.title)
     |> maybe_subscribe_to_conversation(assigns)}
  end

  @impl true
  def handle_event("validate_listing", %{"listing" => attrs}, socket) do
    changeset =
      %Listing{}
      |> Catalog.change_listing(attrs, user: socket.assigns.current_user)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :listing_form, to_form(changeset, as: :listing))}
  end

  def handle_event("save_listing", %{"listing" => attrs}, socket) do
    case Catalog.create_listing(socket.assigns.current_user, attrs) do
      {:ok, listing} ->
        {:noreply,
         socket
         |> put_flash(:info, "Объявление отправлено на модерацию.")
         |> push_navigate(to: ~p"/listings/#{listing.id}/pending")}

      {:error, changeset} ->
        {:noreply, assign(socket, :listing_form, to_form(changeset, as: :listing))}
    end
  end

  def handle_event("start_boost_checkout", %{"tier" => tier}, socket) do
    case owner_listing(socket) do
      nil ->
        {:noreply, put_flash(socket, :error, "Продвижение доступно только владельцу лота.")}

      listing ->
        case Billing.create_boost_payment(listing, socket.assigns.current_user, %{"tier" => tier}) do
          {:ok, _payment} ->
            {:noreply,
             socket
             |> put_flash(:info, "Платеж создан. Ожидаем подтверждение YooKassa.")
             |> refresh_listing_payments(listing.id)}

          {:error, :invalid_tier} ->
            {:noreply, put_flash(socket, :error, "Не удалось определить тариф буста.")}

          {:error, :listing_not_boostable} ->
            {:noreply, put_flash(socket, :error, "Для этого статуса буст пока недоступен.")}

          {:error, :forbidden} ->
            {:noreply, put_flash(socket, :error, "Продвижение доступно только владельцу лота.")}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, "Не удалось подготовить платеж.")}
        end
    end
  end

  def handle_event("admin_approve_listing", %{"listing_id" => listing_id}, socket) do
    case Admin.approve_listing(listing_id, socket.assigns.current_user) do
      {:ok, _listing} ->
        {:noreply,
         socket
         |> refresh_admin_dashboard()
         |> put_flash(:info, "Объявление одобрено администратором.")}

      {:error, :invalid_status} ->
        {:noreply, put_flash(socket, :error, "Объявление уже вне очереди модерации.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Объявление не найдено.")}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Действие доступно только администратору.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, "Не удалось обновить объявление.")}
    end
  end

  def handle_event("admin_flag_listing", %{"listing_id" => listing_id}, socket) do
    case Admin.flag_listing(listing_id, socket.assigns.current_user) do
      {:ok, _listing} ->
        {:noreply,
         socket
         |> refresh_admin_dashboard()
         |> put_flash(:info, "Объявление помечено для ручной проверки.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Объявление не найдено.")}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Действие доступно только администратору.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, "Не удалось обновить объявление.")}
    end
  end

  def handle_event("admin_remove_listing", %{"listing_id" => listing_id}, socket) do
    case Admin.remove_listing(listing_id, socket.assigns.current_user) do
      {:ok, _listing} ->
        {:noreply,
         socket
         |> refresh_admin_dashboard()
         |> put_flash(:info, "Объявление снято с публикации.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Объявление не найдено.")}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Действие доступно только администратору.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, "Не удалось обновить объявление.")}
    end
  end

  def handle_event("admin_ban_user", %{"user_id" => user_id}, socket) do
    case Admin.ban_user(user_id, socket.assigns.current_user) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> refresh_admin_dashboard()
         |> put_flash(:info, "Пользователь заблокирован.")}

      {:error, :cannot_ban_self} ->
        {:noreply, put_flash(socket, :error, "Нельзя заблокировать свой аккаунт.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Пользователь не найден.")}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Действие доступно только администратору.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, "Не удалось обновить пользователя.")}
    end
  end

  def handle_event("submit_report", %{"report" => attrs}, socket) do
    case {socket.assigns.current_user, socket.assigns[:listing]} do
      {nil, _} ->
        {:noreply, redirect(socket, to: ~p"/login")}

      {user, %Listing{} = listing} ->
        case Moderation.submit_report(user, listing, attrs) do
          {:ok, _report} ->
            {:noreply,
             socket
             |> assign(:report_form, build_report_form(listing, user))
             |> put_flash(:info, "Жалоба отправлена в очередь модерации.")}

          {:error, :cannot_report_own_listing} ->
            {:noreply, put_flash(socket, :error, "Нельзя жаловаться на своё объявление.")}

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply, assign(socket, :report_form, to_form(changeset, as: :report))}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Объявление недоступно.")}
    end
  end

  def handle_event("submit_appeal", %{"appeal" => attrs}, socket) do
    case {socket.assigns.current_user, socket.assigns[:listing]} do
      {nil, _} ->
        {:noreply, redirect(socket, to: ~p"/login")}

      {user, %Listing{} = listing} ->
        case Moderation.submit_appeal(user, listing, attrs) do
          {:ok, _appeal} ->
            {:noreply,
             socket
             |> assign(:appeal_form, build_appeal_form(listing, user))
             |> put_flash(:info, "Апелляция отправлена на ручную проверку.")}

          {:error, :not_listing_owner} ->
            {:noreply, put_flash(socket, :error, "Апелляцию может подать только владелец лота.")}

          {:error, :listing_not_appealable} ->
            {:noreply, put_flash(socket, :error, "Для этого статуса апелляция недоступна.")}

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply, assign(socket, :appeal_form, to_form(changeset, as: :appeal))}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Объявление недоступно.")}
    end
  end

  def handle_event("admin_resolve_report", %{"report_id" => report_id}, socket) do
    case Moderation.resolve_report(report_id, socket.assigns.current_user) do
      {:ok, _report} ->
        {:noreply,
         socket
         |> refresh_admin_dashboard()
         |> put_flash(:info, "Жалоба закрыта.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Жалоба не найдена.")}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Действие доступно только администратору.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, "Не удалось закрыть жалобу.")}
    end
  end

  def handle_event("admin_dismiss_report", %{"report_id" => report_id}, socket) do
    case Moderation.dismiss_report(report_id, socket.assigns.current_user) do
      {:ok, _report} ->
        {:noreply,
         socket
         |> refresh_admin_dashboard()
         |> put_flash(:info, "Жалоба отклонена.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Жалоба не найдена.")}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Действие доступно только администратору.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, "Не удалось обновить жалобу.")}
    end
  end

  def handle_event("admin_approve_appeal", %{"appeal_id" => appeal_id}, socket) do
    case Moderation.approve_appeal(appeal_id, socket.assigns.current_user) do
      {:ok, _appeal} ->
        {:noreply,
         socket
         |> refresh_admin_dashboard()
         |> put_flash(:info, "Апелляция одобрена, объявление восстановлено.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Апелляция не найдена.")}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Действие доступно только администратору.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, "Не удалось обработать апелляцию.")}
    end
  end

  def handle_event("admin_reject_appeal", %{"appeal_id" => appeal_id}, socket) do
    case Moderation.reject_appeal(appeal_id, socket.assigns.current_user) do
      {:ok, _appeal} ->
        {:noreply,
         socket
         |> refresh_admin_dashboard()
         |> put_flash(:info, "Апелляция отклонена.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Апелляция не найдена.")}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, "Действие доступно только администратору.")}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, "Не удалось обработать апелляцию.")}
    end
  end

  def handle_event("flash_interest", %{"listing_id" => listing_id}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/login")}

      user ->
        case Catalog.get_listing(listing_id) do
          nil ->
            {:noreply, put_flash(socket, :error, "Объявление не найдено.")}

          listing ->
            case Messaging.flash_interest(listing, user) do
              {:ok, conversation} ->
                {:noreply, push_navigate(socket, to: ~p"/chats/#{conversation.id}")}

              {:error, :own_listing} ->
                {:noreply, put_flash(socket, :error, "Нельзя открыть чат со своим объявлением.")}

              {:error, :listing_unavailable} ->
                {:noreply,
                 put_flash(socket, :error, "Новые чаты доступны только для активных объявлений.")}

              {:error, %Ecto.Changeset{}} ->
                {:noreply, put_flash(socket, :error, "Не удалось открыть диалог.")}
            end
        end
    end
  end

  def handle_event("follow_seller", _params, socket) do
    case socket.assigns do
      %{current_user: nil} ->
        {:noreply, redirect(socket, to: ~p"/login")}

      %{current_user: current_user, public_user: public_user} when not is_nil(public_user) ->
        case Notifications.follow_seller(current_user, public_user) do
          {:ok, _follow} ->
            {:noreply,
             socket
             |> refresh_public_user_profile()
             |> put_flash(:info, "Вы подписались на продавца.")}

          {:error, :cannot_follow_self} ->
            {:noreply, put_flash(socket, :error, "Нельзя подписаться на свой профиль.")}

          {:error, %Ecto.Changeset{}} ->
            {:noreply, put_flash(socket, :error, "Не удалось сохранить подписку.")}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Профиль недоступен.")}
    end
  end

  def handle_event("save_search", %{"query" => query}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/login")}

      user ->
        case Notifications.save_search(user, %{"query" => query, "city" => user.city}) do
          {:ok, _saved_search} ->
            {:noreply,
             socket
             |> assign(:saved_searches, Notifications.list_saved_searches(user))
             |> put_flash(:info, "Поиск сохранён.")}

          {:error, %Ecto.Changeset{}} ->
            {:noreply,
             put_flash(socket, :error, "Введите более конкретный запрос для сохранения.")}
        end
    end
  end

  def handle_event("delete_saved_search", %{"saved_search_id" => saved_search_id}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/login")}

      user ->
        case Notifications.delete_saved_search(user, saved_search_id) do
          :ok ->
            {:noreply,
             socket
             |> assign(:saved_searches, Notifications.list_saved_searches(user))
             |> put_flash(:info, "Сохранённый поиск удалён.")}

          {:error, :not_found} ->
            {:noreply, put_flash(socket, :error, "Сохранённый поиск не найден.")}
        end
    end
  end

  def handle_event("unfollow_seller", _params, socket) do
    case socket.assigns do
      %{current_user: nil} ->
        {:noreply, redirect(socket, to: ~p"/login")}

      %{current_user: current_user, public_user: public_user} when not is_nil(public_user) ->
        case Notifications.unfollow_seller(current_user, public_user) do
          :ok ->
            {:noreply,
             socket
             |> refresh_public_user_profile()
             |> put_flash(:info, "Подписка снята.")}

          {:error, :cannot_follow_self} ->
            {:noreply, put_flash(socket, :error, "Нельзя отписаться от своего профиля.")}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Профиль недоступен.")}
    end
  end

  def handle_event("unfollow_followed_seller", %{"seller_id" => seller_id}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/login")}

      current_user ->
        case Accounts.get_user(seller_id) do
          nil ->
            {:noreply, put_flash(socket, :error, "Продавец не найден.")}

          seller ->
            case Notifications.unfollow_seller(current_user, seller) do
              :ok ->
                {:noreply,
                 socket
                 |> assign(:followed_sellers, Notifications.list_followed_sellers(current_user))
                 |> put_flash(:info, "Подписка снята.")}

              {:error, :cannot_follow_self} ->
                {:noreply, put_flash(socket, :error, "Нельзя отписаться от своего профиля.")}
            end
        end
    end
  end

  def handle_event("validate_message", %{"message" => attrs}, socket) do
    changeset =
      %Message{}
      |> Messaging.change_message(message_form_attrs(socket, attrs))
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :message_form, to_form(changeset, as: :message))}
  end

  def handle_event("send_message", %{"message" => attrs}, socket) do
    case chat_participant(socket) do
      nil ->
        {:noreply, put_flash(socket, :error, "Диалог недоступен.")}

      conversation ->
        case Messaging.create_message(conversation, socket.assigns.current_user, attrs) do
          {:ok, _message} ->
            refreshed_socket =
              socket
              |> refresh_chat_thread(conversation.id)
              |> assign(:message_form, empty_message_form())

            {:noreply, refreshed_socket}

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply,
             assign(
               socket,
               :message_form,
               to_form(%{changeset | action: :validate}, as: :message)
             )}

          {:error, :forbidden} ->
            {:noreply, put_flash(socket, :error, "Вы не участник этого диалога.")}

          {:error, :conversation_closed} ->
            {:noreply, put_flash(socket, :error, "Диалог закрыт для новых сообщений.")}
        end
    end
  end

  def handle_event("mark_all_notifications_read", _params, socket) do
    Notifications.mark_all_read(socket.assigns.current_user)

    {:noreply,
     socket
     |> assign(:notifications, Notifications.list_notifications(socket.assigns.current_user))
     |> assign(:notification_count, Notifications.unread_count(socket.assigns.current_user))
     |> put_flash(:info, "Все уведомления отмечены прочитанными.")}
  end

  def handle_event("set_notification_filter", %{"filter" => filter}, socket) do
    {:noreply, assign(socket, :notification_filter, normalize_notification_filter(filter))}
  end

  def handle_event("toggle_notification_preference", %{"key" => key}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/login")}

      user ->
        enabled = not notification_preference_enabled?(user, key)

        case Accounts.update_notification_preference(user, key, enabled) do
          {:ok, updated_user} ->
            {:noreply, assign(socket, :current_user, updated_user)}

          {:error, :invalid_preference} ->
            {:noreply, put_flash(socket, :error, "Неизвестная категория уведомлений.")}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, "Не удалось обновить настройки уведомлений.")}
        end
    end
  end

  def handle_event("mark_listing_sold", _params, socket) do
    case socket.assigns do
      %{current_user: nil} ->
        {:noreply, redirect(socket, to: ~p"/login")}

      %{current_user: user, conversation: conversation}
      when not is_nil(user) and not is_nil(conversation) ->
        case Trust.mark_listing_sold(conversation, user) do
          {:ok, _deal} ->
            {:noreply,
             socket
             |> refresh_chat_thread(conversation.id)
             |> put_flash(:info, "Сделка отмечена как проданная. Ждём подтверждение покупателя.")}

          {:error, :forbidden} ->
            {:noreply, put_flash(socket, :error, "Только продавец может отметить сделку.")}

          {:error, :listing_not_active} ->
            {:noreply,
             put_flash(socket, :error, "Сделку можно запустить только для активного лота.")}

          {:error, %Ecto.Changeset{}} ->
            {:noreply, put_flash(socket, :error, "Не удалось создать сделку.")}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Диалог недоступен.")}
    end
  end

  def handle_event("confirm_deal", _params, socket) do
    case socket.assigns do
      %{current_user: nil} ->
        {:noreply, redirect(socket, to: ~p"/login")}

      %{current_user: user, conversation_deal: deal, conversation: conversation}
      when not is_nil(user) and not is_nil(deal) and not is_nil(conversation) ->
        case Trust.confirm_deal(deal, user) do
          {:ok, _deal} ->
            {:noreply,
             socket
             |> refresh_chat_thread(conversation.id)
             |> put_flash(:info, "Сделка подтверждена. Она появится в истории профиля.")}

          {:error, :forbidden} ->
            {:noreply, put_flash(socket, :error, "Только покупатель может подтвердить сделку.")}

          {:error, :invalid_state} ->
            {:noreply, put_flash(socket, :error, "Сделка уже закрыта или недоступна.")}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Сделка недоступна.")}
    end
  end

  def handle_event("finalize_unverified_deal", _params, socket) do
    case socket.assigns do
      %{current_user: nil} ->
        {:noreply, redirect(socket, to: ~p"/login")}

      %{current_user: user, conversation_deal: deal, conversation: conversation}
      when not is_nil(user) and not is_nil(deal) and not is_nil(conversation) ->
        case Trust.finalize_unverified(deal, user) do
          {:ok, _deal} ->
            {:noreply,
             socket
             |> refresh_chat_thread(conversation.id)
             |> put_flash(:info, "Сделка закрыта без подтверждения покупателя.")}

          {:error, :forbidden} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               "Только продавец может завершить сделку без подтверждения."
             )}

          {:error, :invalid_state} ->
            {:noreply, put_flash(socket, :error, "Сделка уже закрыта или недоступна.")}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Сделка недоступна.")}
    end
  end

  def handle_event("send_deal_reminder", _params, socket) do
    case socket.assigns do
      %{current_user: nil} ->
        {:noreply, redirect(socket, to: ~p"/login")}

      %{current_user: user, conversation_deal: deal, conversation: conversation}
      when not is_nil(user) and not is_nil(deal) and not is_nil(conversation) ->
        case Trust.send_buyer_reminder(deal, user) do
          {:ok, _deal} ->
            {:noreply,
             socket
             |> refresh_chat_thread(conversation.id)
             |> put_flash(:info, "Напоминание отправлено покупателю.")}

          {:error, :forbidden} ->
            {:noreply, put_flash(socket, :error, "Только продавец может отправить напоминание.")}

          {:error, :invalid_state} ->
            {:noreply,
             put_flash(socket, :error, "Напоминание доступно только для ожидающих сделок.")}

          {:error, :cooldown} ->
            {:noreply,
             put_flash(socket, :error, "Напоминание уже отправлено недавно. Подождите немного.")}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Сделка недоступна.")}
    end
  end

  def handle_event("submit_deal_review", %{"deal_review" => attrs}, socket) do
    case socket.assigns do
      %{current_user: nil} ->
        {:noreply, redirect(socket, to: ~p"/login")}

      %{current_user: user, conversation_deal: deal, conversation: conversation}
      when not is_nil(user) and not is_nil(deal) and not is_nil(conversation) ->
        case Trust.rate_seller(deal, user, attrs) do
          {:ok, _deal} ->
            {:noreply,
             socket
             |> refresh_chat_thread(conversation.id)
             |> assign(:deal_review_form, empty_deal_review_form())
             |> put_flash(:info, "Спасибо. Оценка продавца сохранена.")}

          {:error, :forbidden} ->
            {:noreply, put_flash(socket, :error, "Только покупатель может оценить продавца.")}

          {:error, :invalid_state} ->
            {:noreply,
             put_flash(socket, :error, "Оценка доступна только после завершения сделки.")}

          {:error, %Ecto.Changeset{}} ->
            {:noreply,
             socket
             |> assign(:deal_review_form, deal_review_form(attrs))
             |> put_flash(:error, "Проверьте оценку и комментарий.")}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Сделка недоступна.")}
    end
  end

  def handle_event("share_listing", %{"target" => target}, socket) do
    case socket.assigns[:listing] do
      nil ->
        {:noreply, put_flash(socket, :error, "Объявление не найдено.")}

      listing ->
        case Catalog.record_share_event(listing, target, actor: socket.assigns.current_user) do
          {:ok, updated_listing} ->
            {:noreply,
             socket
             |> assign(:listing, updated_listing)
             |> put_flash(:info, share_flash_message(target))}

          {:error, :invalid_target} ->
            {:noreply, put_flash(socket, :error, "Неизвестный способ шаринга.")}

          {:error, :listing_not_shareable} ->
            {:noreply, put_flash(socket, :error, "Это объявление сейчас нельзя шарить.")}
        end
    end
  end

  def handle_event("repost_listing", _params, socket) do
    case owner_listing(socket) do
      nil ->
        {:noreply, put_flash(socket, :error, "Переопубликовать может только владелец.")}

      listing ->
        case Catalog.repost_listing(listing, actor: socket.assigns.current_user) do
          {:ok, reposted_listing} ->
            {:noreply,
             socket
             |> put_flash(:info, "Объявление размещено заново и отправлено на модерацию.")
             |> push_navigate(to: ~p"/listings/#{reposted_listing.id}/pending")}

          {:error, :listing_not_repostable} ->
            {:noreply,
             put_flash(socket, :error, "Переопубликовать можно только истёкшее объявление.")}

          {:error, :forbidden} ->
            {:noreply, put_flash(socket, :error, "Переопубликовать может только владелец.")}

          {:error, %Ecto.Changeset{}} ->
            {:noreply, put_flash(socket, :error, "Не удалось создать повторное объявление.")}
        end
    end
  end

  def handle_event("update_listing_price", %{"price_update" => attrs}, socket) do
    case owner_listing(socket) do
      nil ->
        {:noreply, put_flash(socket, :error, "Редактировать объявление может только владелец.")}

      listing ->
        case Catalog.update_listing_price(listing, attrs, actor: socket.assigns.current_user) do
          {:ok, _updated_listing} ->
            {:noreply,
             socket
             |> refresh_pending_listing(listing.id)
             |> put_flash(:info, "Цена обновлена без повторной модерации.")}

          {:error, %Ecto.Changeset{}} ->
            {:noreply, put_flash(socket, :error, "Укажите корректную цену в рублях.")}

          {:error, :listing_not_editable} ->
            {:noreply, put_flash(socket, :error, "Это объявление уже нельзя менять.")}

          {:error, :forbidden} ->
            {:noreply,
             put_flash(socket, :error, "Редактировать объявление может только владелец.")}
        end
    end
  end

  def handle_event("validate_revision", %{"revision" => attrs}, socket) do
    case owner_listing(socket) do
      nil ->
        {:noreply, socket}

      listing ->
        changeset =
          listing
          |> Catalog.change_listing_revision(attrs)
          |> Map.put(:action, :validate)

        {:noreply, assign(socket, :revision_form, to_form(changeset, as: :revision))}
    end
  end

  def handle_event("submit_revision", %{"revision" => attrs}, socket) do
    case owner_listing(socket) do
      nil ->
        {:noreply, put_flash(socket, :error, "Редактировать объявление может только владелец.")}

      listing ->
        case Catalog.submit_listing_revision(listing, attrs, actor: socket.assigns.current_user) do
          {:ok, _revision} ->
            socket = refresh_pending_listing(socket, listing.id)
            {flash_kind, flash_message} = revision_flash(socket.assigns.latest_revision)

            {:noreply, put_flash(socket, flash_kind, flash_message)}

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply,
             assign(
               socket,
               :revision_form,
               to_form(%{changeset | action: :validate}, as: :revision)
             )}

          {:error, :listing_not_editable} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               "Только активные объявления отправляются на повторную модерацию."
             )}

          {:error, :forbidden} ->
            {:noreply,
             put_flash(socket, :error, "Редактировать объявление может только владелец.")}
        end
    end
  end

  @impl true
  def handle_info({:conversation_updated, conversation_id}, socket) do
    case socket.assigns do
      %{live_action: :chats, current_user: current_user} when not is_nil(current_user) ->
        {conversations, chat_rows} = chat_assigns(current_user)
        {:noreply, assign(socket, conversations: conversations, chat_rows: chat_rows)}

      %{live_action: :chat_thread, conversation: %{id: ^conversation_id}} ->
        {:noreply, refresh_chat_thread(socket, conversation_id)}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_info({:notification_created, _notification_id}, socket) do
    socket =
      socket
      |> assign(:notification_count, Notifications.unread_count(socket.assigns.current_user))

    if socket.assigns.live_action == :notifications and socket.assigns.current_user do
      {:noreply,
       assign(
         socket,
         :notifications,
         Notifications.list_notifications(socket.assigns.current_user)
       )}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:message_created, _message_id}, socket) do
    case socket.assigns do
      %{live_action: :chat_thread, conversation: %{id: conversation_id}} ->
        {:noreply, refresh_chat_thread(socket, conversation_id)}

      _ ->
        {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flashi-shell">
      <%= if @live_action == :feed do %>
        <header id="feed-menu-bar" class="mb-4 flex items-center gap-3">
          <div class="flex size-12 shrink-0 items-center justify-center rounded-full border border-border bg-surface text-[11px] font-semibold uppercase tracking-[0.18em] text-secondary">
            МСК
          </div>
          <.link
            navigate={~p"/search"}
            class="card-shadow flex flex-1 items-center justify-between gap-3 rounded-full border border-border bg-surface px-4 py-3"
          >
            <div>
              <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Москва</p>
              <p class="mt-0.5 text-sm italic text-primary">Категории</p>
            </div>
            <span class="rounded-full bg-urgency/10 px-3 py-2 text-xs font-semibold text-urgency">
              <%= length(@feed_cards) %>
            </span>
          </.link>
          <%= if @current_user do %>
            <.link
              navigate={~p"/notifications"}
              class="relative flex size-12 shrink-0 items-center justify-center rounded-full border border-border bg-surface text-sm text-secondary"
            >
              🔔
              <span class="absolute -right-1 -top-1 rounded-full bg-urgency px-1.5 py-0.5 text-[10px] font-semibold text-white">
                <%= @notification_count %>
              </span>
            </.link>
          <% else %>
            <.link
              navigate={~p"/login"}
              class="rounded-full border border-border bg-surface px-3 py-2 text-xs font-medium text-secondary"
            >
              Войти
            </.link>
          <% end %>
        </header>
      <% else %>
        <%= if @live_action not in [:search, :chats, :chat_thread] do %>
          <header class="glass-panel rounded-[32px] px-4 py-4">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Flashi MVP</p>
                <h1 class="mt-1 text-2xl font-semibold text-primary"><%= @page_copy.title %></h1>
              </div>
              <%= if @current_user do %>
                <.link
                  navigate={~p"/notifications"}
                  class="relative rounded-full border border-border px-3 py-2 text-sm text-secondary"
                >
                  🔔
                  <span class="absolute -right-1 -top-1 rounded-full bg-urgency px-1.5 py-0.5 text-[10px] font-semibold text-white">
                    <%= @notification_count %>
                  </span>
                </.link>
              <% else %>
                <.link
                  navigate={~p"/login"}
                  class="rounded-full border border-border px-3 py-2 text-xs font-medium text-secondary"
                >
                  Войти
                </.link>
              <% end %>
            </div>

            <div class="mt-4 flex items-center gap-3 rounded-[28px] border border-border bg-elevated px-4 py-3">
              <div class="flex-1">
                <p class="text-xs text-muted">Москва</p>
                <p class="text-sm font-medium text-primary">Центральный округ</p>
              </div>
              <.link
                navigate={~p"/search"}
                class="rounded-full border border-border px-3 py-2 text-xs text-secondary"
              >
                Поиск
              </.link>
            </div>
          </header>
        <% end %>
      <% end %>

      <main class="flex-1 py-4">
        <section :if={@live_action == :feed} class="space-y-4">
          <%= if @listings == [] do %>
            <div class="rounded-[32px] border border-border bg-surface p-6">
              <p class="text-lg font-semibold text-primary">Здесь пока пусто</p>
              <p class="mt-2 text-sm leading-6 text-secondary">
                Создайте первое объявление, чтобы проверить полный цикл публикации.
              </p>
              <.link
                :if={@current_user}
                navigate={~p"/listings/new"}
                class="sunrise-button mt-4 inline-flex px-4 py-3"
              >
                Создать объявление
              </.link>
            </div>
          <% else %>
            <div
              id="feed-cards"
              class="flex items-center justify-between gap-3 rounded-[28px] border border-border bg-surface px-4 py-3"
            >
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Сейчас в ленте</p>
                <p class="mt-1 text-sm text-secondary">
                  Карточки идут сразу после верхней строки навигации.
                </p>
              </div>
              <span class="rounded-full bg-urgency/10 px-3 py-2 text-xs font-semibold text-urgency">
                <%= length(@feed_cards) %>
              </span>
            </div>

            <div id="feed-preview" phx-hook="FeedSwipe" class="space-y-4">
              <article
                :for={card <- @feed_cards}
                class={[
                  "card-shadow rounded-[40px] border border-border p-5",
                  if(card.thumbnail_url, do: "relative overflow-hidden", else: "bg-gradient-to-br from-zinc-900 to-zinc-800")
                ]}
                style={
                  if card.thumbnail_url do
                    "background: linear-gradient(to bottom, rgba(15,15,15,0.5) 0%, rgba(15,15,15,0.9) 65%), url(#{card.thumbnail_url}) center / cover no-repeat;"
                  end
                }
              >
                <div class="flex items-start justify-between gap-3">
                  <div>
                    <p class="text-xs uppercase tracking-[0.2em] text-secondary">
                      <%= card.badge %>
                    </p>
                    <h2 class="mt-2 text-xl font-semibold text-white"><%= card.title %></h2>
                    <p class="mt-1 text-sm italic text-zinc-300"><%= card.condition %></p>
                  </div>
                  <.link
                    navigate={~p"/listings/#{card.id}"}
                    class="rounded-full border border-white/15 px-3 py-1 text-xs text-zinc-200"
                  >
                    Открыть
                  </.link>
                </div>

                <div class="mt-16 flex items-end justify-between gap-3">
                  <div>
                    <p class="text-2xl font-bold text-white"><%= card.price %></p>
                    <p class="mt-1 text-sm text-zinc-300"><%= card.location %></p>
                    <p class="mt-3 inline-flex rounded-full bg-white/10 px-3 py-1 text-xs font-medium text-orange-200">
                      <%= card.timer %>
                    </p>
                  </div>
                  <button
                    type="button"
                    class="sunrise-button px-4 py-3"
                    phx-click="flash_interest"
                    phx-value-listing_id={card.id}
                    disabled={!@current_user}
                  >
                    Заинтересован
                  </button>
                </div>
              </article>
            </div>
          <% end %>
        </section>

        <section :if={@live_action == :search} class="space-y-4">
          <div id="search-form" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center gap-3">
              <.link
                navigate={~p"/"}
                class="flex size-12 shrink-0 items-center justify-center rounded-full border border-border bg-elevated text-base text-primary"
              >
                ←
              </.link>

              <form
                action={~p"/search"}
                method="get"
                class="flex flex-1 items-center gap-3 rounded-[28px] border border-border bg-elevated px-4 py-3"
              >
                <input
                  type="text"
                  name="q"
                  value={@search_query}
                  placeholder="Категории"
                  class="w-full bg-transparent text-sm text-primary placeholder:text-muted focus:outline-none"
                />
                <button
                  type="submit"
                  class="rounded-full bg-urgency px-3 py-2 text-xs font-semibold text-white"
                >
                  Искать
                </button>
              </form>
            </div>

            <button
              :if={@current_user && String.trim(@search_query) != ""}
              type="button"
              phx-click="save_search"
              phx-value-query={@search_query}
              class="mt-4 rounded-full border border-border bg-elevated px-4 py-3 text-sm font-medium text-primary"
            >
              Сохранить поиск
            </button>
          </div>

          <%= if @current_user && @saved_searches != [] do %>
            <div id="search-saved" class="rounded-[32px] border border-border bg-surface p-5">
              <div class="flex items-center justify-between gap-3">
                <div>
                  <p class="text-xs uppercase tracking-[0.22em] text-muted">Выбранные запросы</p>
                  <h2 class="mt-2 text-sm font-semibold text-primary">Мои сохранённые поиски</h2>
                </div>
                <span class="text-xs text-muted"><%= length(@saved_searches) %></span>
              </div>
              <div class="mt-4 flex flex-wrap gap-2">
                <div
                  :for={saved_search <- @saved_searches}
                  class="inline-flex items-center gap-2 rounded-full border border-border bg-elevated px-3 py-2 text-xs text-secondary"
                >
                  <.link navigate={~p"/search?q=#{saved_search.query}"} class="truncate">
                    <%= saved_search.query %>
                  </.link>
                  <button
                    type="button"
                    phx-click="delete_saved_search"
                    phx-value-saved_search_id={saved_search.id}
                    class="rounded-full border border-border px-2 py-1 text-[11px] font-medium text-muted transition hover:text-primary"
                    aria-label="Удалить сохранённый поиск"
                  >
                    Удалить
                  </button>
                </div>
              </div>
            </div>
          <% end %>

          <div id="search-results" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Результаты</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Что нашлось</h2>
              </div>
              <span class="text-xs text-muted"><%= length(@listings) %></span>
            </div>

            <%= if @listings == [] do %>
              <div class="mt-4 rounded-[24px] border border-border bg-elevated p-5 text-sm text-secondary">
                <%= if @search_query == "" do
                  "Введите запрос, чтобы искать по текущим активным объявлениям."
                else
                  "По запросу «#{@search_query}» пока ничего не найдено."
                end %>
              </div>
            <% else %>
              <div class="mt-4 space-y-3">
                <.listing_summary :for={listing <- @listings} listing={listing} />
              </div>
            <% end %>
          </div>
        </section>

        <section :if={@live_action == :create_listing} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5">
            <div class="rounded-[32px] bg-gradient-to-br from-zinc-950 via-zinc-900 to-zinc-800 p-5 text-white">
              <p class="text-xs uppercase tracking-[0.22em] text-zinc-300">Новая карточка</p>
              <h2 class="mt-2 text-3xl font-semibold">Создать объявление</h2>
              <p class="mt-3 max-w-md text-sm leading-6 text-zinc-300"><%= @page_copy.subtitle %></p>

              <div class="mt-6 grid grid-cols-3 gap-3">
                <.profile_action_tile
                  title="Медиа"
                  subtitle="1 кадр 9:16"
                  href="#listing-media"
                  emphasized
                />
                <.profile_action_tile title="Буст" subtitle="99 ₽" href="#listing-promo" />
                <.profile_action_tile
                  title="Жизнь"
                  subtitle="72 часа"
                  href="#listing-submit"
                />
              </div>
            </div>

            <div
              id="listing-media"
              class="mt-5 rounded-[28px] border border-dashed border-border bg-elevated p-6 text-center"
            >
              <div class="mx-auto flex size-20 items-center justify-center rounded-[24px] bg-surface text-2xl">
                +
              </div>
              <p class="mt-4 text-sm font-medium text-primary">1 видео или фото (9:16)</p>
              <p class="mt-2 text-xs text-secondary">
                На этом этапе медиа ещё не загружается, но жизненный цикл объявления уже рабочий.
              </p>
            </div>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <.form
              id="listing-form"
              for={@listing_form}
              phx-change="validate_listing"
              phx-submit="save_listing"
              class="space-y-5"
            >
              <div class="rounded-[28px] border border-border bg-elevated p-4">
                <div class="flex items-center justify-between gap-3">
                  <div>
                    <p class="text-xs uppercase tracking-[0.18em] text-muted">Что продаёте</p>
                    <h3 class="mt-2 text-lg font-semibold text-primary">Основная информация</h3>
                  </div>
                  <span class="text-xs text-secondary">Шаг 1</span>
                </div>

                <div class="mt-4 space-y-3">
                  <.input
                    field={@listing_form[:title]}
                    label="Заголовок"
                    placeholder="Например, iPhone 15 Pro Max 256GB"
                    maxlength="250"
                  />
                  <.input
                    field={@listing_form[:description]}
                    type="textarea"
                    label="Описание"
                    placeholder="Опишите состояние, комплектацию и условия встречи"
                  />
                  <.input
                    field={@listing_form[:category_id]}
                    type="select"
                    label="Категория"
                    options={@categories}
                  />
                  <.input
                    field={@listing_form[:condition]}
                    type="select"
                    label="Состояние"
                    options={@conditions}
                  />
                </div>
              </div>

              <div class="rounded-[28px] border border-border bg-elevated p-4">
                <div class="flex items-center justify-between gap-3">
                  <div>
                    <p class="text-xs uppercase tracking-[0.18em] text-muted">Цена и условия</p>
                    <h3 class="mt-2 text-lg font-semibold text-primary">Сколько хотите получить</h3>
                  </div>
                  <span class="text-xs text-secondary">Шаг 2</span>
                </div>

                <div class="mt-4 grid grid-cols-2 gap-3">
                  <.input
                    field={@listing_form[:price]}
                    type="number"
                    label="Цена (в рублях)"
                    placeholder="89000"
                  />
                  <.input
                    field={@listing_form[:price_type]}
                    type="select"
                    label="Тип цены"
                    options={@price_types}
                  />
                </div>
              </div>

              <div class="rounded-[28px] border border-border bg-elevated p-4">
                <div class="flex items-center justify-between gap-3">
                  <div>
                    <p class="text-xs uppercase tracking-[0.18em] text-muted">Где встретиться</p>
                    <h3 class="mt-2 text-lg font-semibold text-primary">Локация объявления</h3>
                  </div>
                  <span class="text-xs text-secondary">Шаг 3</span>
                </div>

                <div class="mt-4 grid grid-cols-2 gap-3">
                  <.input field={@listing_form[:city]} label="Город" placeholder="moscow" />
                  <.input
                    field={@listing_form[:district]}
                    label="Район"
                    placeholder="Пресненский"
                  />
                </div>
              </div>

              <div id="listing-promo" class="rounded-[28px] border border-border bg-elevated p-4">
                <div class="flex items-center justify-between gap-3">
                  <div>
                    <p class="text-xs uppercase tracking-[0.18em] text-muted">Продвижение</p>
                    <h3 class="mt-2 text-lg font-semibold text-primary">Дополнительный охват</h3>
                  </div>
                  <span class="text-xs text-secondary">Опционально</span>
                </div>

                <div class="mt-4 space-y-3">
                  <div
                    :for={option <- @boost_options}
                    class="rounded-[20px] border border-border bg-surface px-4 py-3 text-sm text-secondary"
                  >
                    <div class="flex items-center justify-between gap-3">
                      <span><%= option.label %></span>
                      <span><%= Catalog.format_price(option.amount, :fixed) %></span>
                    </div>
                    <p class="mt-2 text-xs text-muted"><%= option.subtitle %></p>
                  </div>
                  <div class="rounded-[20px] border border-border bg-surface px-4 py-3 text-sm text-muted">
                    ⏳ Автопродление на 72 часа — скоро
                  </div>
                </div>
              </div>

              <div id="listing-submit" class="rounded-[28px] border border-border bg-elevated p-4">
                <p class="text-xs uppercase tracking-[0.18em] text-muted">Публикация</p>
                <p class="mt-2 text-sm leading-6 text-secondary">
                  После отправки карточка сразу уйдёт на модерацию и получит публичную ссылку.
                </p>
                <button type="submit" class="sunrise-button mt-4 w-full px-4 py-3">
                  Опубликовать
                </button>
              </div>
            </.form>
          </div>
        </section>

        <section :if={@live_action == :listing and @listing} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5">
            <div class="rounded-[32px] bg-gradient-to-br from-zinc-950 via-zinc-900 to-zinc-800 p-5 text-white">
              <div class="flex items-start justify-between gap-3">
                <div>
                  <p class="text-xs uppercase tracking-[0.22em] text-zinc-300">
                    <%= Catalog.badge_label(@listing) %>
                  </p>
                  <h2 class="mt-2 text-3xl font-semibold"><%= @listing.title %></h2>
                  <p class="mt-2 text-sm italic text-zinc-300">
                    <%= Catalog.condition_label(@listing.condition) %>
                  </p>
                </div>
                <p class="rounded-full border border-white/10 bg-white/5 px-3 py-1 text-xs text-zinc-200">
                  <%= Catalog.countdown_label(@listing) %>
                </p>
              </div>

              <div class="mt-5 rounded-[28px] border border-white/10 bg-white/5 p-5">
                <div class="flex items-center gap-4">
                  <div class="flex size-20 shrink-0 items-center justify-center rounded-[24px] bg-white/10 text-2xl font-semibold">
                    <%= chat_label_initials(@listing.title) %>
                  </div>
                  <div class="min-w-0 flex-1">
                    <p class="text-4xl font-bold">
                      <%= Catalog.format_price(@listing.price, @listing.price_type) %>
                    </p>
                    <p class="mt-2 text-sm text-zinc-300"><%= Catalog.location_label(@listing) %></p>
                    <p class="mt-3 text-xs uppercase tracking-[0.18em] text-zinc-400">
                      Быстрый просмотр лота
                    </p>
                  </div>
                </div>
              </div>

              <div class="mt-5 grid grid-cols-3 gap-3">
                <.profile_action_tile
                  title="Продавец"
                  subtitle={seller_identity_copy(@listing.user)}
                  navigate={~p"/users/#{@listing.user_id}"}
                  emphasized
                />
                <.profile_action_tile
                  title="Статус"
                  subtitle={Catalog.badge_label(@listing)}
                  href="#listing-activity"
                />
                <.profile_action_tile
                  title="Детали"
                  subtitle="Описание"
                  href="#listing-details"
                />
              </div>
            </div>

            <div id="listing-details" class="mt-5 rounded-[24px] border border-border bg-elevated p-4">
              <div class="flex items-center justify-between gap-3">
                <p class="text-xs uppercase tracking-[0.18em] text-muted">О продавце</p>
                <span class="text-xs text-secondary">
                  <%= seller_reputation_copy(@listing.user) || "Новый продавец" %>
                </span>
              </div>
              <div class="mt-3 flex items-center justify-between gap-3">
                <.link
                  navigate={~p"/users/#{@listing.user_id}"}
                  class="text-sm font-medium text-primary"
                >
                  <%= @listing.user.display_name %>
                </.link>
                <span class="text-xs text-secondary"><%= @listing.user.city %></span>
              </div>
            </div>

            <div class="mt-5 rounded-[24px] border border-border bg-elevated p-4">
              <p class="text-xs uppercase tracking-[0.18em] text-muted">Описание</p>
              <p class="mt-3 text-sm leading-6 text-secondary whitespace-pre-line">
                <%= @listing.description %>
              </p>
            </div>

            <div
              id="listing-activity"
              class="mt-5 rounded-[24px] border border-border bg-elevated p-4"
            >
              <div class="flex items-center justify-between gap-3">
                <p class="text-xs uppercase tracking-[0.18em] text-muted">Активность лота</p>
                <span class="text-xs text-secondary"><%= Catalog.badge_label(@listing) %></span>
              </div>

              <div class="mt-4 grid grid-cols-3 gap-3">
                <div class="rounded-[20px] border border-border bg-surface px-4 py-3">
                  <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Просмотры</p>
                  <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.view_count %></p>
                </div>
                <div class="rounded-[20px] border border-border bg-surface px-4 py-3">
                  <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Шеринги</p>
                  <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.share_count %></p>
                </div>
                <div class="rounded-[20px] border border-border bg-surface px-4 py-3">
                  <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Репосты</p>
                  <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.repost_count %></p>
                </div>
              </div>
            </div>

            <.boost_management_panel
              :if={owner_listing?(@current_user, @listing)}
              anchor_id="listing-boost"
              listing={@listing}
              payments={@listing_payments}
              boost_options={@boost_options}
            />

            <div class="mt-5 flex flex-wrap gap-3">
              <.link
                :if={@current_user && @current_user.id == @listing.user_id}
                navigate={~p"/listings/#{@listing.id}/pending"}
                class="sunrise-button px-4 py-3"
              >
                Проверить статус
              </.link>
              <button
                :if={owner_listing?(@current_user, @listing) && @listing.status == :expired}
                type="button"
                phx-click="repost_listing"
                class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm font-medium text-primary"
              >
                Разместить снова
              </button>
              <button
                :if={!(@current_user && @current_user.id == @listing.user_id)}
                type="button"
                class="sunrise-button px-4 py-3"
                phx-click="flash_interest"
                phx-value-listing_id={@listing.id}
                disabled={!@current_user || @listing.status != :active}
              >
                ⚡ Написать
              </button>
            </div>

            <div
              :if={@report_form && !owner_listing?(@current_user, @listing)}
              id="listing-report"
              class="mt-5 rounded-[24px] border border-border bg-elevated p-4"
            >
              <div class="flex items-center justify-between gap-3">
                <div>
                  <p class="text-xs uppercase tracking-[0.18em] text-muted">Безопасность</p>
                  <h3 class="mt-2 text-sm font-semibold text-primary">Пожаловаться на лот</h3>
                </div>
                <span class="text-xs text-secondary">Ручная проверка</span>
              </div>

              <.form for={@report_form} phx-submit="submit_report" class="mt-4 space-y-3">
                <.input
                  field={@report_form[:reason]}
                  type="select"
                  label="Причина"
                  options={report_reason_options()}
                />
                <.input
                  field={@report_form[:details]}
                  type="textarea"
                  label="Комментарий"
                  placeholder="Коротко опишите, что не так"
                />
                <button
                  type="submit"
                  class="w-full rounded-[20px] border border-border px-4 py-3 text-sm font-medium text-secondary"
                >
                  Отправить жалобу
                </button>
              </.form>
            </div>

            <.share_actions
              :if={shareable_listing?(@listing)}
              listing={@listing}
              share_targets={@share_targets}
            />
          </div>
        </section>

        <section :if={@live_action == :listing and is_nil(@listing)} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5 text-sm text-secondary">
            Объявление не найдено.
          </div>
        </section>

        <section :if={@live_action == :listing_pending and @listing} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-6">
            <div class="rounded-[32px] bg-gradient-to-br from-zinc-950 via-zinc-900 to-zinc-800 p-5 text-white">
              <div class="flex flex-col items-center text-center">
                <div class="flex size-24 items-center justify-center rounded-[28px] bg-white/10 text-3xl font-semibold">
                  <%= chat_label_initials(@listing.title) %>
                </div>
                <p class="mt-5 text-xs uppercase tracking-[0.22em] text-zinc-300">
                  Статус публикации
                </p>
                <h2 class="mt-2 text-2xl font-semibold"><%= @listing.title %></h2>
                <p class="mt-3 max-w-md text-sm leading-6 text-zinc-300">
                  <%= pending_status_copy(@listing) %>
                </p>
              </div>

              <div class="mt-6 grid grid-cols-3 gap-3">
                <.profile_action_tile
                  title="Ссылка"
                  subtitle="Публичная"
                  href="#pending-share"
                  emphasized
                />
                <.profile_action_tile
                  title="Цена"
                  subtitle={Catalog.format_price(@listing.price, @listing.price_type)}
                  href="#pending-price"
                />
                <.profile_action_tile
                  title="Ревизия"
                  subtitle={
                    if(@latest_revision,
                      do: revision_status_copy(@latest_revision),
                      else: "Не отправлялась"
                    )
                  }
                  href="#pending-revision"
                />
              </div>
            </div>

            <div id="pending-share" class="mt-5 rounded-[24px] border border-border bg-elevated p-4">
              <div class="flex items-center justify-between gap-3">
                <p class="text-xs uppercase tracking-[0.18em] text-muted">Публичная ссылка</p>
                <span class="text-xs text-secondary"><%= Catalog.badge_label(@listing) %></span>
              </div>
              <p class="mt-3 break-all text-sm text-primary">
                <%= url(~p"/listings/#{@listing.id}") %>
              </p>
            </div>

            <div class="mt-5 rounded-[24px] border border-border bg-elevated p-4">
              <div class="flex items-center justify-between gap-3">
                <p class="text-xs uppercase tracking-[0.18em] text-muted">Активность лота</p>
                <span class="text-xs text-secondary"><%= Catalog.countdown_label(@listing) %></span>
              </div>

              <div class="mt-4 grid grid-cols-3 gap-3">
                <div class="rounded-[20px] border border-border bg-surface px-4 py-3">
                  <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Просмотры</p>
                  <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.view_count %></p>
                </div>
                <div class="rounded-[20px] border border-border bg-surface px-4 py-3">
                  <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Шеринги</p>
                  <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.share_count %></p>
                </div>
                <div class="rounded-[20px] border border-border bg-surface px-4 py-3">
                  <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Репосты</p>
                  <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.repost_count %></p>
                </div>
              </div>
            </div>

            <.boost_management_panel
              :if={owner_listing?(@current_user, @listing)}
              anchor_id="pending-boost"
              listing={@listing}
              payments={@listing_payments}
              boost_options={@boost_options}
            />

            <div class="mt-5 flex flex-wrap gap-3">
              <%= if @listing.status == :active do %>
                <.link
                  navigate={~p"/listings/#{@listing.id}"}
                  class="sunrise-button inline-flex px-4 py-3"
                >
                  Открыть объявление
                </.link>
              <% end %>

              <button
                :if={owner_listing?(@current_user, @listing) && @listing.status == :expired}
                type="button"
                phx-click="repost_listing"
                class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm font-medium text-primary"
              >
                Разместить снова
              </button>
            </div>
          </div>

          <.share_actions
            :if={shareable_listing?(@listing)}
            listing={@listing}
            share_targets={@share_targets}
          />

          <%= if owner_listing?(@current_user, @listing) do %>
            <div id="pending-price" class="rounded-[32px] border border-border bg-surface p-6">
              <h3 class="text-lg font-semibold text-primary">Быстрое обновление цены</h3>
              <p class="mt-2 text-sm leading-6 text-secondary">
                Цена обновляется сразу и не отправляет объявление на повторную модерацию.
              </p>

              <form phx-submit="update_listing_price" class="mt-4 flex gap-3">
                <input
                  type="number"
                  name="price_update[price]"
                  value={price_input_value(@listing)}
                  min="0"
                  class="w-full rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-primary"
                />
                <button type="submit" class="sunrise-button px-4 py-3">Обновить</button>
              </form>
            </div>

            <div id="pending-revision" class="rounded-[32px] border border-border bg-surface p-6">
              <div class="flex items-start justify-between gap-3">
                <div>
                  <h3 class="text-lg font-semibold text-primary">Редактирование через ревизию</h3>
                  <p class="mt-2 text-sm leading-6 text-secondary">
                    Заголовок и описание проходят повторную автопроверку перед публикацией.
                  </p>
                </div>
                <span
                  :if={@latest_revision}
                  class="rounded-full border border-border px-3 py-1 text-xs text-secondary"
                >
                  <%= revision_status_copy(@latest_revision) %>
                </span>
              </div>

              <.form
                :if={@revision_form}
                for={@revision_form}
                phx-change="validate_revision"
                phx-submit="submit_revision"
                class="mt-4 space-y-3"
              >
                <.input
                  field={@revision_form[:title]}
                  label="Новый заголовок"
                  maxlength="250"
                />
                <.input
                  field={@revision_form[:description]}
                  type="textarea"
                  label="Новое описание"
                />
                <button type="submit" class="sunrise-button w-full px-4 py-3">
                  Отправить ревизию
                </button>
              </.form>
            </div>

            <div
              :if={@appeal_form && @listing.status in [:flagged, :removed]}
              id="pending-appeal"
              class="rounded-[32px] border border-border bg-surface p-6"
            >
              <div class="flex items-center justify-between gap-3">
                <div>
                  <h3 class="text-lg font-semibold text-primary">Апелляция</h3>
                  <p class="mt-2 text-sm leading-6 text-secondary">
                    Если автопроверка ошиблась, опишите контекст для ручного ревью.
                  </p>
                </div>
                <span class="text-xs text-secondary">Stage 6</span>
              </div>

              <.form for={@appeal_form} phx-submit="submit_appeal" class="mt-4 space-y-3">
                <.input
                  field={@appeal_form[:reason]}
                  type="textarea"
                  label="Почему объявление нужно вернуть"
                  placeholder="Например, это обычный товар, а текст был неправильно интерпретирован"
                />
                <button type="submit" class="sunrise-button w-full px-4 py-3">
                  Отправить апелляцию
                </button>
              </.form>
            </div>
          <% end %>
        </section>

        <section :if={@live_action == :listing_pending and is_nil(@listing)} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5 text-sm text-secondary">
            Объявление не найдено.
          </div>
        </section>

        <section :if={@live_action == :admin} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Stage 6</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Модерация и операции</h2>
              </div>
              <span class="rounded-full border border-border bg-elevated px-3 py-2 text-xs text-secondary">
                Admin
              </span>
            </div>

            <p class="mt-3 text-sm leading-6 text-secondary"><%= @page_copy.subtitle %></p>

            <div class="mt-5 grid grid-cols-2 gap-3 sm:grid-cols-3">
              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">На модерации</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= Map.get(@admin_stats, :pending_count, 0) %>
                </p>
              </div>
              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Флаги</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= Map.get(@admin_stats, :flagged_count, 0) %>
                </p>
              </div>
              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Активны</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= Map.get(@admin_stats, :active_count, 0) %>
                </p>
              </div>
              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Пользователи</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= Map.get(@admin_stats, :user_count, 0) %>
                </p>
              </div>
              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Заблокированы</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= Map.get(@admin_stats, :banned_user_count, 0) %>
                </p>
              </div>
              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Сделки</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= Map.get(@admin_stats, :deal_count, 0) %>
                </p>
              </div>
            </div>
          </div>

          <div id="admin-panels" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Навигация</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Панели админки</h2>
              </div>
              <span class="text-xs text-secondary"><%= admin_panel_label(@admin_panel) %></span>
            </div>

            <div class="mt-4 flex flex-wrap gap-2">
              <.admin_panel_link
                :for={{value, label} <- admin_panel_options()}
                panel={value}
                label={label}
                current_panel={@admin_panel}
              />
            </div>
          </div>

          <div
            :if={@admin_panel == "queue"}
            id="admin-moderation"
            class="rounded-[32px] border border-border bg-surface p-5"
          >
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Очередь</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Ручная модерация</h2>
              </div>
              <span class="text-xs text-muted">
                <%= admin_queue_count(
                  @admin_moderation_queue,
                  @admin_queue_filter,
                  @admin_signal_filter
                ) %>
              </span>
            </div>

            <div class="mt-4 flex flex-wrap gap-2">
              <.admin_queue_link
                :for={{value, label} <- admin_queue_filter_options()}
                queue_filter={value}
                label={label}
                current_filter={@admin_queue_filter}
                signal_filter={@admin_signal_filter}
              />
            </div>

            <div class="mt-3 flex flex-wrap gap-2">
              <.admin_signal_link
                :for={{value, label} <- admin_signal_filter_options()}
                queue_filter={@admin_queue_filter}
                signal_filter={value}
                label={label}
                current_filter={@admin_signal_filter}
              />
            </div>

            <div class="mt-4 grid grid-cols-3 gap-2">
              <.link
                id="admin-priority-urgent"
                navigate={~p"/admin?panel=queue&queue=urgent&signal=#{@admin_signal_filter}"}
                class={admin_priority_card_classes(@admin_queue_filter, "urgent")}
              >
                <p class="text-[11px] uppercase tracking-[0.22em] text-muted">Срочные</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= admin_priority_count(@admin_moderation_queue, @admin_signal_filter, :urgent) %>
                </p>
              </.link>
              <.link
                id="admin-priority-review"
                navigate={~p"/admin?panel=queue&queue=review&signal=#{@admin_signal_filter}"}
                class={admin_priority_card_classes(@admin_queue_filter, "review")}
              >
                <p class="text-[11px] uppercase tracking-[0.22em] text-muted">Скоро</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= admin_priority_count(@admin_moderation_queue, @admin_signal_filter, :review) %>
                </p>
              </.link>
              <.link
                id="admin-priority-normal"
                navigate={~p"/admin?panel=queue&queue=normal&signal=#{@admin_signal_filter}"}
                class={admin_priority_card_classes(@admin_queue_filter, "normal")}
              >
                <p class="text-[11px] uppercase tracking-[0.22em] text-muted">Обычные</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= admin_priority_count(@admin_moderation_queue, @admin_signal_filter, :normal) %>
                </p>
              </.link>
            </div>

            <%= if filtered_admin_moderation_queue(
              @admin_moderation_queue,
              @admin_queue_filter,
              @admin_signal_filter
            ) == [] do %>
              <p class="mt-4 text-sm text-secondary">
                Очередь пуста. Автомодерация справляется сама.
              </p>
            <% else %>
              <div class="mt-4 space-y-3">
                <.admin_listing_row
                  :for={
                    listing <-
                      filtered_admin_moderation_queue(
                        @admin_moderation_queue,
                        @admin_queue_filter,
                        @admin_signal_filter
                      )
                  }
                  listing={listing}
                />
              </div>
            <% end %>
          </div>

          <div
            :if={@admin_panel == "reports"}
            id="admin-reports"
            class="rounded-[32px] border border-border bg-surface p-5"
          >
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Жалобы</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Открытые репорты</h2>
              </div>
              <span class="text-xs text-muted"><%= length(@admin_reports) %></span>
            </div>

            <%= if @admin_reports == [] do %>
              <p class="mt-4 text-sm text-secondary">Новых жалоб нет.</p>
            <% else %>
              <div class="mt-4 space-y-3">
                <.admin_report_row :for={report <- @admin_reports} report={report} />
              </div>
            <% end %>
          </div>

          <div
            :if={@admin_panel == "appeals"}
            id="admin-appeals"
            class="rounded-[32px] border border-border bg-surface p-5"
          >
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Апелляции</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Открытые обращения</h2>
              </div>
              <span class="text-xs text-muted"><%= length(@admin_appeals) %></span>
            </div>

            <%= if @admin_appeals == [] do %>
              <p class="mt-4 text-sm text-secondary">Открытых апелляций нет.</p>
            <% else %>
              <div class="mt-4 space-y-3">
                <.admin_appeal_row :for={appeal <- @admin_appeals} appeal={appeal} />
              </div>
            <% end %>
          </div>

          <div
            :if={@admin_panel == "audit"}
            id="admin-audit"
            class="rounded-[32px] border border-border bg-surface p-5"
          >
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Аудит</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Последние действия</h2>
              </div>
              <span class="text-xs text-muted"><%= length(@admin_audit_events) %></span>
            </div>

            <%= if @admin_audit_events == [] do %>
              <p class="mt-4 text-sm text-secondary">Пока нет действий для журнала.</p>
            <% else %>
              <div class="mt-4 space-y-3">
                <.admin_audit_row :for={event <- @admin_audit_events} event={event} />
              </div>
            <% end %>
          </div>

          <div
            :if={@admin_panel == "users"}
            id="admin-users"
            class="rounded-[32px] border border-border bg-surface p-5"
          >
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Пользователи</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Последние аккаунты</h2>
              </div>
              <span class="text-xs text-muted"><%= length(@admin_recent_users) %></span>
            </div>

            <div class="mt-4 space-y-3">
              <.admin_user_row
                :for={user <- @admin_recent_users}
                user={user}
                current_user={@current_user}
              />
            </div>
          </div>
        </section>

        <section :if={@live_action == :notifications} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5">
            <.profile_identity_badge user={@current_user} count={@notification_count} />

            <p class="mt-4 text-center text-sm text-secondary"><%= @page_copy.subtitle %></p>
            <p class="mt-2 text-center text-xs font-medium text-muted">
              Фильтр: <%= notification_filter_label(@notification_filter) %>
            </p>

            <div class="mt-6 grid grid-cols-3 gap-3">
              <.profile_action_tile
                title="Срочные"
                subtitle={
                  Integer.to_string(
                    action_required_notification_count(
                      filtered_notifications(@notifications, @notification_filter),
                      @current_user
                    )
                  )
                }
                href="#notifications-priority"
                emphasized
              />
              <.profile_action_tile
                title="Новые"
                subtitle={
                  Integer.to_string(
                    length(unread_notifications(@notifications, @notification_filter))
                  )
                }
                href="#notifications-updates"
              />
              <.profile_action_tile
                title="Фильтр"
                subtitle={notification_filter_label(@notification_filter)}
                href="#notifications-filters"
              />
            </div>

            <button
              type="button"
              phx-click="mark_all_notifications_read"
              class="mt-5 w-full rounded-[20px] border border-border px-3 py-3 text-xs font-medium text-secondary"
            >
              Прочитать всё
            </button>
          </div>

          <div id="notifications-filters" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Лента событий</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Фильтры уведомлений</h2>
              </div>
              <span class="text-xs text-secondary">По типу</span>
            </div>

            <div class="mt-4 flex flex-wrap gap-2">
              <button
                :for={{value, label} <- notification_filter_options()}
                type="button"
                phx-click="set_notification_filter"
                phx-value-filter={value}
                class={[
                  "rounded-full px-3 py-2 text-xs font-medium transition",
                  @notification_filter == value &&
                    "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
                  @notification_filter != value && "border border-border bg-elevated text-secondary"
                ]}
              >
                <%= label %>
              </button>
            </div>
          </div>

          <%= if filtered_notifications(@notifications, @notification_filter) == [] do %>
            <div class="rounded-[32px] border border-border bg-surface p-5 text-sm text-secondary">
              Пока нет уведомлений.
            </div>
          <% else %>
            <div
              :if={
                action_required_notifications(
                  filtered_notifications(@notifications, @notification_filter),
                  @current_user
                ) != []
              }
              id="notifications-priority"
              class="rounded-[32px] border border-border bg-surface p-5"
            >
              <div class="flex items-center justify-between gap-3">
                <div>
                  <p class="text-xs font-semibold uppercase tracking-[0.22em] text-muted">
                    <%= action_required_notification_summary_copy(
                      filtered_notifications(@notifications, @notification_filter),
                      @current_user
                    ) %>
                  </p>
                  <p class="mt-2 text-sm text-secondary">
                    Важные уведомления уже содержат следующий шаг прямо в карточке.
                  </p>
                </div>
                <span class="rounded-full bg-urgency px-2 py-1 text-[11px] font-semibold text-white">
                  <%= length(
                    action_required_notifications(
                      filtered_notifications(@notifications, @notification_filter),
                      @current_user
                    )
                  ) %>
                </span>
              </div>

              <div class="mt-4 space-y-3">
                <.notification_card
                  :for={
                    notification <-
                      action_required_notifications(
                        filtered_notifications(@notifications, @notification_filter),
                        @current_user
                      )
                  }
                  notification={notification}
                  current_user={@current_user}
                />
              </div>
            </div>

            <div
              :if={
                notification_backlog(
                  filtered_notifications(@notifications, @notification_filter),
                  @current_user
                ) != []
              }
              id="notifications-updates"
              class="rounded-[32px] border border-border bg-surface p-5"
            >
              <div class="flex items-center justify-between gap-3">
                <div>
                  <p class="text-xs font-semibold uppercase tracking-[0.22em] text-muted">
                    Остальные обновления
                  </p>
                  <p class="mt-2 text-sm text-secondary">
                    Все непрочитанные и архивные уведомления без срочного действия.
                  </p>
                </div>
                <span class="text-xs text-muted">
                  <%= length(
                    notification_backlog(
                      filtered_notifications(@notifications, @notification_filter),
                      @current_user
                    )
                  ) %>
                </span>
              </div>

              <div class="mt-4 space-y-3">
                <.notification_card
                  :for={
                    notification <-
                      notification_backlog(
                        filtered_notifications(@notifications, @notification_filter),
                        @current_user
                      )
                  }
                  notification={notification}
                  current_user={@current_user}
                />
              </div>
            </div>
          <% end %>
        </section>

        <section :if={@live_action == :chats} class="space-y-4">
          <div id="chat-tabs" class="rounded-full border border-border bg-surface p-1">
            <div class="grid grid-cols-2 gap-1">
              <span class="rounded-full bg-gradient-to-r from-sunriseFrom to-sunriseTo px-4 py-3 text-center text-sm font-semibold text-white">
                Общение
              </span>
              <.link
                navigate={~p"/profile"}
                class="rounded-full px-4 py-3 text-center text-sm font-semibold text-primary"
              >
                Мои карточки
              </.link>
            </div>
          </div>

          <div class="flex items-center justify-between gap-3 rounded-[24px] border border-border bg-surface px-4 py-3">
            <div>
              <p class="text-xs uppercase tracking-[0.18em] text-muted">Чаты</p>
              <p class="mt-1 text-sm text-secondary">
                Непрочитано: <%= total_chat_unread_count(@chat_rows) %>
              </p>
            </div>
            <div class="flex items-center gap-2">
              <span
                :if={chat_action_required_summary_copy(@chat_rows, @current_user)}
                class="rounded-full bg-urgency px-2 py-1 text-[11px] font-semibold text-white"
              >
                <%= chat_action_required_summary_copy(@chat_rows, @current_user) %>
              </span>
              <.link
                navigate={~p"/notifications"}
                class="rounded-full border border-border px-3 py-2 text-xs text-secondary"
              >
                <%= @notification_count %> новых
              </.link>
            </div>
          </div>

          <%= if @chat_rows == [] do %>
            <div class="rounded-[32px] border border-border bg-surface p-5 text-sm text-secondary">
              Пока нет диалогов. Откройте активное объявление и нажмите «Заинтересован».
            </div>
          <% else %>
            <div
              :if={chat_action_rows(@chat_rows, @current_user) != []}
              id="chat-priority"
              class="space-y-3"
            >
              <div class="flex items-center justify-between gap-3 px-1">
                <div>
                  <p class="text-xs font-semibold uppercase tracking-[0.22em] text-muted">
                    <%= chat_action_required_summary_copy(@chat_rows, @current_user) %>
                  </p>
                  <p class="mt-2 text-sm text-secondary">
                    Сначала показаны чаты, где нужно завершить текущий шаг по сделке.
                  </p>
                </div>
                <span class="rounded-full bg-urgency px-2 py-1 text-[11px] font-semibold text-white">
                  <%= length(chat_action_rows(@chat_rows, @current_user)) %>
                </span>
              </div>

              <div class="space-y-3">
                <.chat_summary :for={row <- chat_action_rows(@chat_rows, @current_user)} row={row} />
              </div>
            </div>

            <div id="chat-list" class="space-y-3">
              <div class="flex items-center justify-between gap-3 px-1">
                <div>
                  <p class="text-xs font-semibold uppercase tracking-[0.22em] text-muted">
                    Остальные диалоги
                  </p>
                  <p class="mt-2 text-sm text-secondary">
                    Сохранённая история переписки и сделки без срочных действий.
                  </p>
                </div>
                <span class="text-xs text-muted">
                  <%= length(chat_backlog_rows(@chat_rows, @current_user)) %>
                </span>
              </div>

              <div :if={chat_backlog_rows(@chat_rows, @current_user) != []} class="space-y-3">
                <.chat_summary :for={row <- chat_backlog_rows(@chat_rows, @current_user)} row={row} />
              </div>
            </div>
          <% end %>
        </section>

        <section :if={@live_action == :chat_thread and @conversation} class="space-y-4">
          <div id="chat-thread-bar" class="rounded-[28px] border border-border bg-surface p-4">
            <div class="flex items-start gap-3">
              <.link
                navigate={~p"/chats"}
                class="flex size-12 shrink-0 items-center justify-center rounded-full border border-border bg-elevated text-base text-primary"
              >
                ←
              </.link>

              <div class="min-w-0 flex-1">
                <div class="flex items-start justify-between gap-3">
                  <div class="min-w-0">
                    <p class="truncate text-sm font-semibold text-primary">
                      <%= @conversation_title %>
                    </p>
                    <p class="mt-1 text-xs text-secondary"><%= @conversation_counterpart %></p>
                  </div>
                  <span class="rounded-full border border-border bg-elevated px-3 py-2 text-[11px] text-secondary">
                    <%= @conversation_listing_status %>
                  </span>
                </div>

                <div class="mt-3 flex flex-wrap gap-2">
                  <.link
                    navigate={~p"/listings/#{@conversation.listing_id}"}
                    class="rounded-full border border-border px-3 py-2 text-xs text-secondary"
                  >
                    Карточка лота
                  </.link>
                  <span class="rounded-full border border-border px-3 py-2 text-xs text-secondary">
                    <%= if @conversation_deal,
                      do: deal_status_copy(@conversation_deal.status),
                      else: "Сделка не начата" %>
                  </span>
                  <span class="rounded-full border border-border px-3 py-2 text-xs text-secondary">
                    Сообщений: <%= length(@messages) %>
                  </span>
                </div>
              </div>
            </div>
          </div>

          <div id="chat-deal" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-start justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Сделка</p>
                <p class="mt-2 text-sm text-secondary">
                  <%= deal_status_banner(@conversation_deal, @current_user) %>
                </p>
              </div>

              <span
                :if={@conversation_deal}
                class="rounded-full border border-border px-3 py-1 text-xs text-secondary"
              >
                <%= deal_status_copy(@conversation_deal.status) %>
              </span>
            </div>

            <div
              :if={@conversation_deal}
              class="mt-4 rounded-[20px] border border-border bg-elevated p-4"
            >
              <p class="text-sm font-medium text-primary">
                <%= deal_party_label(@conversation_deal, @current_user) %>
              </p>
              <p class="mt-1 text-xs text-secondary">
                <%= deal_timing_copy(@conversation_deal) %>
              </p>
              <p :if={deal_deadline_copy(@conversation_deal)} class="mt-1 text-xs text-muted">
                <%= deal_deadline_copy(@conversation_deal) %>
              </p>
              <p :if={deal_rating_copy(@conversation_deal)} class="mt-2 text-xs text-secondary">
                <%= deal_rating_copy(@conversation_deal) %>
              </p>
              <p :if={deal_reminder_copy(@conversation_deal)} class="mt-1 text-xs text-muted">
                <%= deal_reminder_copy(@conversation_deal) %>
              </p>
              <p
                :if={@conversation && seller_reputation_copy(@conversation.seller)}
                class="mt-1 text-xs text-muted"
              >
                Рейтинг продавца: <%= seller_reputation_copy(@conversation.seller) %>
              </p>
            </div>

            <div class="mt-4 flex flex-wrap gap-3">
              <button
                :if={can_mark_deal_sold?(@conversation, @conversation_deal, @current_user)}
                type="button"
                phx-click="mark_listing_sold"
                class="sunrise-button px-4 py-3"
              >
                Отметить как продано
              </button>

              <button
                :if={can_confirm_deal?(@conversation_deal, @current_user)}
                type="button"
                phx-click="confirm_deal"
                class="sunrise-button px-4 py-3"
              >
                Подтвердить сделку
              </button>

              <button
                :if={can_finalize_unverified_deal?(@conversation_deal, @current_user)}
                type="button"
                phx-click="finalize_unverified_deal"
                class="rounded-[20px] border border-border px-4 py-3 text-sm font-medium text-secondary"
              >
                Закрыть без подтверждения
              </button>

              <button
                :if={can_send_deal_reminder?(@conversation_deal, @current_user)}
                type="button"
                phx-click="send_deal_reminder"
                class="rounded-[20px] border border-border px-4 py-3 text-sm font-medium text-secondary"
              >
                Напомнить покупателю
              </button>
            </div>

            <.form
              :if={can_rate_seller?(@conversation_deal, @current_user)}
              for={@deal_review_form}
              phx-submit="submit_deal_review"
              class="mt-4 space-y-3"
            >
              <.input
                field={@deal_review_form[:buyer_rating]}
                type="select"
                label="Оценка продавца"
                options={@deal_rating_options}
              />
              <.input
                field={@deal_review_form[:buyer_review]}
                type="textarea"
                label="Комментарий"
                placeholder="Для оценки ниже 3 звёзд комментарий обязателен"
              />
              <button type="submit" class="sunrise-button w-full px-4 py-3">
                Сохранить оценку
              </button>
            </.form>
          </div>

          <div id="chat-messages" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Сообщения</p>
                <h3 class="mt-2 text-lg font-semibold text-primary">История диалога</h3>
              </div>
              <span class="text-xs text-muted"><%= length(@messages) %></span>
            </div>

            <%= if @messages == [] do %>
              <p class="mt-4 text-sm text-secondary">
                Диалог открыт. Напишите первое сообщение, чтобы договориться о сделке.
              </p>
            <% else %>
              <div class="mt-4 space-y-3">
                <.message_bubble
                  :for={message <- @messages}
                  message={message}
                  current_user={@current_user}
                />
              </div>
            <% end %>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Ответ</p>
                <h3 class="mt-2 text-lg font-semibold text-primary">Написать сообщение</h3>
              </div>
              <span class="text-xs text-secondary">Live</span>
            </div>

            <.form
              for={@message_form}
              phx-change="validate_message"
              phx-submit="send_message"
              class="mt-4 space-y-3"
            >
              <.input
                field={@message_form[:body]}
                type="textarea"
                label="Сообщение"
                placeholder="Например, смогу подъехать сегодня после 19:00"
              />
              <button type="submit" class="sunrise-button w-full px-4 py-3">Отправить</button>
            </.form>
          </div>
        </section>

        <section :if={@live_action == :chat_thread and is_nil(@conversation)} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5 text-sm text-secondary">
            Диалог не найден или недоступен.
          </div>
        </section>

        <section :if={@live_action == :profile} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5">
            <.profile_identity_badge user={@current_user} count={@current_user.deal_count || 0} />

            <div class="mt-6 grid grid-cols-[1.4fr_1fr_1fr] gap-3">
              <.profile_action_tile
                title="Сделки"
                subtitle="Быстрый доступ"
                href="#profile-deals"
                emphasized
              />
              <.profile_action_tile
                title="Редактировать"
                subtitle="Имя и город"
                href="#profile-editor"
              />
              <.profile_action_tile
                title="Настройки"
                subtitle="Уведомления"
                navigate={~p"/settings"}
              />
            </div>
          </div>

          <div id="profile-editor" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Профиль</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Редактировать профиль</h2>
              </div>
              <span class="text-xs text-secondary">
                <%= if @current_user.vk_id, do: "VK привязан", else: "VK не привязан" %>
              </span>
            </div>

            <p class="mt-3 text-sm text-secondary">
              <%= @current_user.email || "Email не привязан" %>
            </p>

            <.form for={%{}} action={~p"/auth/profile"} method="post" class="mt-5 space-y-3">
              <input type="hidden" name="_method" value="put" />
              <input
                type="text"
                name="user[display_name]"
                value={@current_user.display_name}
                class="w-full rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-primary"
              />
              <input
                type="text"
                name="user[city]"
                value={@current_user.city}
                class="w-full rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-primary"
              />
              <input
                type="text"
                name="user[district]"
                value={@current_user.district || ""}
                placeholder="Район"
                class="w-full rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-primary placeholder:text-muted"
              />
              <button type="submit" class="sunrise-button w-full px-4 py-3">Сохранить профиль</button>
            </.form>
          </div>

          <.reputation_snapshot
            :if={@current_user}
            user={@current_user}
            review_count={length(@profile_reviews)}
          />

          <div id="profile-boosts" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Продвижение</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Бусты и платежи</h2>
              </div>
              <.link
                navigate={~p"/listings/new#listing-promo"}
                class="rounded-[20px] border border-border px-3 py-2 text-xs text-secondary"
              >
                Запустить
              </.link>
            </div>

            <div class="mt-4 grid grid-cols-3 gap-3">
              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Активные бусты</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= @profile_boost_summary.active_boosts %>
                </p>
              </div>
              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Успешных оплат</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= @profile_boost_summary.successful_payments %>
                </p>
              </div>
              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Суммарно</p>
                <p class="mt-2 text-lg font-semibold text-primary">
                  <%= Catalog.format_price(@profile_boost_summary.total_spend, :fixed) %>
                </p>
              </div>
            </div>

            <div class="mt-4 rounded-[24px] border border-border bg-elevated p-4">
              <div class="flex items-center justify-between gap-3">
                <p class="text-xs uppercase tracking-[0.18em] text-muted">Последние оплаты</p>
                <span class="text-xs text-secondary">
                  <%= length(@profile_boost_summary.recent_payments) %>
                </span>
              </div>

              <%= if @profile_boost_summary.recent_payments == [] do %>
                <p class="mt-3 text-sm text-secondary">
                  История появится после первого подтверждённого платежа.
                </p>
              <% else %>
                <div class="mt-3 space-y-3">
                  <div
                    :for={payment <- @profile_boost_summary.recent_payments}
                    class="rounded-[20px] border border-border bg-surface px-4 py-3"
                  >
                    <div class="flex items-center justify-between gap-3">
                      <span class="text-sm font-medium text-primary">
                        <%= payment_kind_copy(payment) %>
                      </span>
                      <span class="text-xs text-secondary">
                        <%= Catalog.format_price(payment.amount, :fixed) %>
                      </span>
                    </div>
                    <p class="mt-2 text-xs text-secondary">
                      <%= Billing.payment_status_copy(payment) %>
                    </p>
                  </div>
                </div>
              <% end %>
            </div>
          </div>

          <div id="profile-deals" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <h2 class="text-lg font-semibold text-primary">Мои сделки</h2>
              <div class="flex items-center gap-2">
                <span
                  :if={action_required_summary_copy(@profile_deals, @current_user)}
                  class="rounded-full bg-urgency px-2 py-1 text-[11px] font-semibold text-white"
                >
                  <%= action_required_summary_copy(@profile_deals, @current_user) %>
                </span>
                <span
                  :if={pending_deal_badge_copy(@profile_deals, @current_user)}
                  class="text-xs text-secondary"
                >
                  <%= pending_deal_badge_copy(@profile_deals, @current_user) %>
                </span>
                <span class="text-xs text-muted"><%= length(@profile_deals) %></span>
              </div>
            </div>
            <%= if @profile_deals == [] do %>
              <p class="mt-3 text-sm text-secondary">
                Пока нет сделок. Они появятся после продажи и подтверждения в чате.
              </p>
            <% else %>
              <div class="mt-4 grid grid-cols-3 gap-3">
                <div class="rounded-[24px] border border-border bg-elevated p-4">
                  <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Сразу от вас</p>
                  <p class="mt-2 text-lg font-semibold text-primary">
                    <%= profile_immediate_action_count(@profile_deals, @current_user) %>
                  </p>
                </div>
                <div class="rounded-[24px] border border-border bg-elevated p-4">
                  <p class="text-[11px] uppercase tracking-[0.18em] text-muted">
                    Ждут другую сторону
                  </p>
                  <p class="mt-2 text-lg font-semibold text-primary">
                    <%= profile_waiting_on_other_side_count(@profile_deals, @current_user) %>
                  </p>
                </div>
                <div class="rounded-[24px] border border-border bg-elevated p-4">
                  <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Без срочных</p>
                  <p class="mt-2 text-lg font-semibold text-primary">
                    <%= profile_settled_count(@profile_deals, @current_user) %>
                  </p>
                </div>
              </div>

              <div class="mt-4 space-y-4">
                <div :if={@profile_action_deals != []} class="space-y-3">
                  <div class="flex items-center justify-between gap-3">
                    <p class="text-xs font-semibold uppercase tracking-[0.22em] text-muted">
                      Нужен ваш шаг
                    </p>
                    <span class="text-xs text-secondary"><%= length(@profile_action_deals) %></span>
                  </div>
                  <div class="space-y-3">
                    <.profile_deal_row
                      :for={deal <- @profile_action_deals}
                      deal={deal}
                      current_user={@current_user}
                    />
                  </div>
                </div>

                <div :if={@profile_completed_deals != []} class="space-y-3">
                  <div class="flex items-center justify-between gap-3">
                    <p class="text-xs font-semibold uppercase tracking-[0.22em] text-muted">
                      Завершены и без срочных действий
                    </p>
                    <span class="text-xs text-secondary">
                      <%= length(@profile_completed_deals) %>
                    </span>
                  </div>
                  <div class="space-y-3">
                    <.profile_deal_row
                      :for={deal <- @profile_completed_deals}
                      deal={deal}
                      current_user={@current_user}
                    />
                  </div>
                </div>
              </div>
            <% end %>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <h2 class="text-lg font-semibold text-primary">Мои объявления</h2>
              <.link
                navigate={~p"/listings/new"}
                class="rounded-[20px] border border-border px-3 py-2 text-xs text-secondary"
              >
                Новое
              </.link>
            </div>
            <%= if @profile_listings == [] do %>
              <p class="mt-3 text-sm text-secondary">Пока нет созданных объявлений.</p>
            <% else %>
              <div class="mt-4 space-y-3">
                <.listing_summary :for={listing <- @profile_listings} listing={listing} />
              </div>
            <% end %>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <h2 class="text-lg font-semibold text-primary">Отзывы покупателей</h2>
              <span class="text-xs text-muted"><%= length(@profile_reviews) %></span>
            </div>
            <%= if @profile_reviews == [] do %>
              <p class="mt-3 text-sm text-secondary">
                Отзывы появятся после завершённых сделок и оценок от покупателей.
              </p>
            <% else %>
              <div class="mt-4 space-y-3">
                <.review_card :for={review <- @profile_reviews} review={review} />
              </div>
            <% end %>
          </div>
        </section>

        <section :if={@live_action == :settings} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5">
            <.profile_identity_badge
              user={@current_user}
              count={enabled_notification_preference_count(@current_user)}
            />

            <p class="mt-4 text-center text-sm text-secondary"><%= @page_copy.subtitle %></p>
            <p class="mt-2 text-center text-xs font-medium text-muted">
              Активны: <%= enabled_notification_preference_count(@current_user) %>
            </p>

            <div class="mt-6 grid grid-cols-3 gap-3">
              <.profile_action_tile
                title="Уведомления"
                subtitle={"#{enabled_notification_preference_count(@current_user)} активны"}
                href="#settings-notifications"
                emphasized
              />
              <.profile_action_tile
                title="Подписки"
                subtitle={Integer.to_string(length(@followed_sellers))}
                href="#settings-follows"
              />
              <.profile_action_tile
                title="Поиски"
                subtitle={Integer.to_string(length(@saved_searches))}
                href="#settings-searches"
              />
            </div>
          </div>

          <div id="settings-notifications" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Настройки</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Уведомления</h2>
              </div>
              <span class="text-xs text-secondary">По категориям</span>
            </div>

            <div class="mt-4 space-y-3">
              <div
                :for={{key, title, description} <- notification_preference_options()}
                class="rounded-[28px] border border-border bg-elevated p-4"
              >
                <div class="flex items-center justify-between gap-3">
                  <div class="min-w-0">
                    <p class="text-sm font-medium text-primary"><%= title %></p>
                    <p class="mt-1 text-xs text-secondary"><%= description %></p>
                  </div>
                  <button
                    type="button"
                    phx-click="toggle_notification_preference"
                    phx-value-key={key}
                    class={[
                      "shrink-0 rounded-[20px] px-3 py-2 text-xs font-medium transition",
                      notification_preference_enabled?(@current_user, key) &&
                        "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
                      !notification_preference_enabled?(@current_user, key) &&
                        "border border-border bg-surface text-secondary"
                    ]}
                  >
                    <%= if notification_preference_enabled?(@current_user, key),
                      do: "Включены",
                      else: "Выключены" %>
                  </button>
                </div>
              </div>
            </div>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Аккаунт</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Аккаунт и тема</h2>
              </div>
              <span class="text-xs text-secondary">
                <%= if @current_user.vk_id, do: "VK привязан", else: "VK не привязан" %>
              </span>
            </div>

            <div class="mt-4 grid gap-3 sm:grid-cols-2">
              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Аккаунт</p>
                <p class="mt-2 text-sm font-medium text-primary">
                  <%= @current_user.email || "Email не привязан" %>
                </p>
                <p class="mt-1 text-xs text-secondary">
                  <%= [@current_user.city, @current_user.district]
                  |> Enum.reject(&is_nil_or_empty?/1)
                  |> Enum.join(", ")
                  |> case do
                    "" -> "Город можно изменить в профиле."
                    place -> place
                  end %>
                </p>
              </div>

              <div class="rounded-[24px] border border-border bg-elevated p-4">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">VK ID</p>
                <p class="mt-2 text-sm font-medium text-primary">
                  <%= if @current_user.vk_id, do: "Подключён", else: "Пока не подключён" %>
                </p>
                <p class="mt-1 text-xs text-secondary">
                  <%= if @current_user.vk_id,
                    do: "Можно использовать как быстрый вход.",
                    else: "Подключите позже в следующем этапе интеграции." %>
                </p>
              </div>
            </div>

            <div class="mt-5">
              <p class="text-sm font-medium text-primary">Тема интерфейса</p>
              <div class="mt-3 grid grid-cols-2 gap-3">
                <.form for={%{}} action={~p"/auth/theme"} method="post">
                  <input type="hidden" name="_method" value="put" />
                  <input type="hidden" name="theme" value="dark" />
                  <button
                    type="submit"
                    class={[
                      "w-full rounded-[20px] border px-4 py-3 text-sm font-medium",
                      @theme == "dark" &&
                        "border-transparent bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
                      @theme != "dark" && "border-border bg-elevated text-secondary"
                    ]}
                  >
                    Тёмная
                  </button>
                </.form>
                <.form for={%{}} action={~p"/auth/theme"} method="post">
                  <input type="hidden" name="_method" value="put" />
                  <input type="hidden" name="theme" value="light" />
                  <button
                    type="submit"
                    class={[
                      "w-full rounded-[20px] border px-4 py-3 text-sm font-medium",
                      @theme == "light" &&
                        "border-transparent bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
                      @theme != "light" && "border-border bg-elevated text-secondary"
                    ]}
                  >
                    Светлая
                  </button>
                </.form>
              </div>
            </div>

            <.form for={%{}} action={~p"/auth/logout"} method="post" class="mt-5">
              <button
                type="submit"
                class="w-full rounded-[24px] bg-red-500 px-4 py-4 text-sm font-semibold text-white shadow-[0_12px_30px_rgba(239,68,68,0.22)]"
              >
                Выйти из профиля
              </button>
            </.form>
          </div>

          <div id="settings-follows" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Связи</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Подписки</h2>
              </div>
              <span class="text-xs text-muted"><%= length(@followed_sellers) %></span>
            </div>

            <%= if @followed_sellers == [] do %>
              <p class="mt-3 text-sm text-secondary">
                Пока нет подписок. Подпишитесь на продавца из его публичного профиля.
              </p>
            <% else %>
              <div class="mt-4 space-y-3">
                <div
                  :for={follow <- @followed_sellers}
                  class="flex items-center justify-between gap-3 rounded-[24px] border border-border bg-elevated p-4"
                >
                  <div class="min-w-0">
                    <.link
                      navigate={~p"/users/#{follow.seller_id}"}
                      class="text-sm font-medium text-primary"
                    >
                      <%= follow.seller.display_name %>
                    </.link>
                    <p class="mt-1 text-xs text-secondary"><%= follow.seller.city %></p>
                  </div>
                  <button
                    type="button"
                    phx-click="unfollow_followed_seller"
                    phx-value-seller_id={follow.seller_id}
                    class="rounded-[20px] border border-border px-3 py-2 text-xs font-medium text-secondary"
                  >
                    Отписаться
                  </button>
                </div>
              </div>
            <% end %>
          </div>

          <div id="settings-searches" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.22em] text-muted">Поиск</p>
                <h2 class="mt-2 text-lg font-semibold text-primary">Сохранённые поиски</h2>
              </div>
              <span class="text-xs text-muted"><%= length(@saved_searches) %></span>
            </div>

            <%= if @saved_searches == [] do %>
              <p class="mt-3 text-sm text-secondary">
                Сохраняйте запросы на экране поиска, чтобы быстро возвращаться к ним.
              </p>
            <% else %>
              <div class="mt-4 space-y-3">
                <div
                  :for={saved_search <- @saved_searches}
                  class="flex items-center justify-between gap-3 rounded-[24px] border border-border bg-elevated p-4"
                >
                  <div class="min-w-0">
                    <.link
                      navigate={~p"/search?q=#{saved_search.query}"}
                      class="text-sm font-medium text-primary"
                    >
                      <%= saved_search.query %>
                    </.link>
                    <p class="mt-1 text-xs text-secondary">Город: <%= saved_search.city %></p>
                  </div>
                  <button
                    type="button"
                    phx-click="delete_saved_search"
                    phx-value-saved_search_id={saved_search.id}
                    class="rounded-[20px] border border-border px-3 py-2 text-xs font-medium text-secondary"
                  >
                    Удалить
                  </button>
                </div>
              </div>
            <% end %>
          </div>
        </section>

        <section :if={@live_action == :user and @public_user} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5">
            <.profile_identity_badge user={@public_user} count={@public_user_follower_count} />

            <p class="mt-3 text-center text-sm text-secondary">
              Подписчики: <%= @public_user_follower_count %>
            </p>

            <div class="mt-6 grid grid-cols-[1.4fr_1fr_1fr] gap-3">
              <%= if @current_user && @current_user.id != @public_user.id && !@follows_public_user do %>
                <button
                  type="button"
                  phx-click="follow_seller"
                  class="sunrise-button px-4 py-4 text-left"
                >
                  <span class="block text-sm font-semibold">Подписаться</span>
                  <span class="mt-1 block text-xs text-orange-50">Следить за новыми лотами</span>
                </button>
              <% end %>

              <%= if @current_user && @current_user.id != @public_user.id && @follows_public_user do %>
                <button
                  type="button"
                  phx-click="unfollow_seller"
                  class="rounded-[24px] border border-border bg-gradient-to-r from-sunriseFrom to-sunriseTo px-4 py-4 text-left text-white"
                >
                  <span class="block text-sm font-semibold">Вы подписаны</span>
                  <span class="mt-1 block text-xs text-orange-50">Отключить уведомления</span>
                </button>
              <% end %>

              <%= if is_nil(@current_user) do %>
                <.link
                  navigate={~p"/login"}
                  class="rounded-[24px] bg-gradient-to-r from-sunriseFrom to-sunriseTo px-4 py-4 text-left text-white"
                >
                  <span class="block text-sm font-semibold">Войти</span>
                  <span class="mt-1 block text-xs text-orange-50">Чтобы подписаться</span>
                </.link>
              <% end %>

              <.profile_action_tile
                title="Лоты"
                subtitle="Активные"
                href="#public-listings"
              />
              <.profile_action_tile
                title="Отзывы"
                subtitle="Покупатели"
                href="#public-reviews"
              />
            </div>
          </div>

          <.reputation_snapshot user={@public_user} review_count={length(@public_user_reviews)} />

          <div id="public-listings" class="rounded-[32px] border border-border bg-surface p-5">
            <h2 class="text-lg font-semibold text-primary">Активные объявления</h2>
            <%= if @profile_listings == [] do %>
              <p class="mt-3 text-sm text-secondary">У этого пользователя пока нет объявлений.</p>
            <% else %>
              <div class="mt-4 space-y-3">
                <.listing_summary :for={listing <- @profile_listings} listing={listing} />
              </div>
            <% end %>
          </div>

          <div id="public-reviews" class="rounded-[32px] border border-border bg-surface p-5">
            <div class="flex items-center justify-between gap-3">
              <h2 class="text-lg font-semibold text-primary">Отзывы покупателей</h2>
              <span class="text-xs text-muted"><%= length(@public_user_reviews) %></span>
            </div>
            <%= if @public_user_reviews == [] do %>
              <p class="mt-3 text-sm text-secondary">
                У этого продавца пока нет опубликованных отзывов.
              </p>
            <% else %>
              <div class="mt-4 space-y-3">
                <.review_card :for={review <- @public_user_reviews} review={review} />
              </div>
            <% end %>
          </div>
        </section>

        <section :if={@live_action == :user and is_nil(@public_user)} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5 text-sm text-secondary">
            Пользователь не найден.
          </div>
        </section>

        <section
          :if={
            @live_action not in [
              :feed,
              :search,
              :chats,
              :chat_thread,
              :create_listing,
              :listing,
              :listing_pending,
              :profile,
              :settings,
              :user
            ]
          }
          class="space-y-4"
        >
          <div class="rounded-[32px] border border-border bg-elevated p-5">
            <p class="text-sm leading-6 text-secondary"><%= @page_copy.subtitle %></p>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <h2 class="text-lg font-semibold text-primary">Стадия реализации</h2>
            <p class="mt-3 text-sm leading-6 text-secondary">
              Этот экран уже заведён в роутере и layout, чтобы дальнейшие стадии можно было
              наращивать без перестройки навигации.
            </p>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <h2 class="text-lg font-semibold text-primary">Точки расширения</h2>
            <ul class="mt-3 space-y-2 text-sm text-secondary">
              <li :for={tier <- @identity_tiers}>
                <span class="font-medium text-primary"><%= tier.title %>:</span> <%= tier.description %>
              </li>
            </ul>
          </div>
        </section>
      </main>

      <nav class="glass-panel grid grid-cols-4 gap-2 rounded-[28px] px-3 py-3">
        <.nav_link active={@live_action == :feed} label="Лента" navigate={~p"/"} />
        <.nav_link
          active={@live_action == :create_listing}
          label="Создать"
          navigate={if(@current_user, do: ~p"/listings/new", else: ~p"/login")}
        />
        <.nav_link
          active={@live_action in [:chats, :chat_thread, :notifications]}
          label="Чаты"
          navigate={if(@current_user, do: ~p"/chats", else: ~p"/login")}
        />
        <.nav_link
          active={@live_action in [:profile, :settings, :user]}
          label="Профиль"
          navigate={if(@current_user, do: ~p"/profile", else: ~p"/login")}
        />
      </nav>
    </div>
    """
  end

  attr :active, :boolean, required: true
  attr :label, :string, required: true
  attr :navigate, :string, required: true

  defp nav_link(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      class={[
        "rounded-[20px] px-3 py-3 text-center text-xs font-semibold transition",
        @active && "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
        !@active && "bg-elevated text-secondary"
      ]}
    >
      <%= @label %>
    </.link>
    """
  end

  attr :panel, :string, required: true
  attr :label, :string, required: true
  attr :current_panel, :string, required: true

  defp admin_panel_link(assigns) do
    ~H"""
    <.link
      navigate={~p"/admin?panel=#{@panel}"}
      class={[
        "rounded-full px-3 py-2 text-xs font-medium transition",
        @current_panel == @panel && "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
        @current_panel != @panel && "border border-border bg-elevated text-secondary"
      ]}
    >
      <%= @label %>
    </.link>
    """
  end

  attr :queue_filter, :string, required: true
  attr :label, :string, required: true
  attr :current_filter, :string, required: true
  attr :signal_filter, :string, required: true

  defp admin_queue_link(assigns) do
    ~H"""
    <.link
      navigate={~p"/admin?panel=queue&queue=#{@queue_filter}&signal=#{@signal_filter}"}
      class={[
        "rounded-full px-3 py-2 text-xs font-medium transition",
        @current_filter == @queue_filter &&
          "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
        @current_filter != @queue_filter && "border border-border bg-elevated text-secondary"
      ]}
    >
      <%= @label %>
    </.link>
    """
  end

  attr :queue_filter, :string, required: true
  attr :signal_filter, :string, required: true
  attr :label, :string, required: true
  attr :current_filter, :string, required: true

  defp admin_signal_link(assigns) do
    ~H"""
    <.link
      navigate={~p"/admin?panel=queue&queue=#{@queue_filter}&signal=#{@signal_filter}"}
      class={[
        "rounded-full px-3 py-2 text-xs font-medium transition",
        @current_filter == @signal_filter &&
          "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
        @current_filter != @signal_filter && "border border-border bg-elevated text-secondary"
      ]}
    >
      <%= @label %>
    </.link>
    """
  end

  attr :listing, :any, required: true

  defp listing_summary(assigns) do
    ~H"""
    <.link
      navigate={~p"/listings/#{@listing.id}"}
      class="block rounded-[24px] border border-border bg-elevated p-4 transition hover:border-orange-400/30"
    >
      <div class="flex items-start justify-between gap-3">
        <div>
          <p class="text-sm font-semibold text-primary"><%= @listing.title %></p>
          <p class="mt-1 text-xs text-secondary"><%= Catalog.location_label(@listing) %></p>
          <p :if={seller_reputation_copy(@listing.user)} class="mt-2 text-xs text-secondary">
            <%= seller_reputation_copy(@listing.user) %>
          </p>
        </div>
        <p class="text-sm font-semibold text-primary">
          <%= Catalog.format_price(@listing.price, @listing.price_type) %>
        </p>
      </div>
      <div class="mt-3 flex items-center justify-between gap-3 text-xs text-secondary">
        <span><%= Catalog.badge_label(@listing) %></span>
        <span><%= Catalog.countdown_label(@listing) %></span>
      </div>
    </.link>
    """
  end

  attr :row, :map, required: true

  defp chat_summary(assigns) do
    ~H"""
    <.link
      navigate={~p"/chats/#{@row.id}"}
      class="block rounded-[28px] border border-border bg-elevated p-4 transition hover:border-orange-400/30"
    >
      <div class="flex items-start gap-3">
        <div class="flex size-12 shrink-0 items-center justify-center rounded-full border border-border bg-surface text-sm font-semibold text-primary">
          <%= chat_label_initials(@row.counterpart) %>
        </div>

        <div class="min-w-0 flex-1">
          <div class="flex items-start justify-between gap-3">
            <div class="min-w-0">
              <p class="truncate text-sm font-semibold text-primary"><%= @row.listing_title %></p>
              <p class="mt-1 text-xs text-secondary"><%= @row.counterpart %></p>
            </div>
            <span
              :if={@row.unread_count > 0}
              class="rounded-full bg-urgency px-2 py-1 text-[11px] font-semibold text-white"
            >
              <%= @row.unread_count %>
            </span>
          </div>

          <p class="mt-3 line-clamp-2 text-sm leading-6 text-secondary"><%= @row.preview %></p>

          <div :if={@row.deal} class="mt-3 flex flex-wrap items-center gap-2">
            <span class={deal_badge_classes(@row.deal.status)}>
              <%= @row.deal_status_label %>
            </span>
            <span :if={@row.deal_meta_copy} class="text-[11px] text-muted">
              <%= @row.deal_meta_copy %>
            </span>
          </div>

          <div class="mt-3 flex items-center justify-between gap-3 text-xs text-secondary">
            <span><%= @row.listing_status %></span>
            <span><%= @row.timestamp %></span>
          </div>
        </div>
      </div>
    </.link>
    """
  end

  attr :listing, :any, required: true

  defp admin_listing_row(assigns) do
    ~H"""
    <div class="rounded-[24px] border border-border bg-elevated p-4">
      <% moderation_notes = admin_listing_moderation_notes(@listing) %>
      <% moderation_labels = admin_listing_signal_labels(@listing) %>

      <div class="flex items-start justify-between gap-3">
        <div class="min-w-0">
          <div class="flex flex-wrap items-center gap-2">
            <p class="truncate text-sm font-semibold text-primary"><%= @listing.title %></p>
            <span class="rounded-full border border-border px-2 py-1 text-[11px] text-secondary">
              <%= admin_listing_priority_copy(@listing) %>
            </span>
            <span class={deal_badge_classes(@listing.status)}>
              <%= listing_status_copy(@listing.status) %>
            </span>
            <span
              :if={(@listing.open_report_count || 0) > 0}
              class="rounded-full border border-border px-2 py-1 text-[11px] text-secondary"
            >
              Жалобы: <%= @listing.open_report_count %>
            </span>
            <span
              :if={(@listing.open_appeal_count || 0) > 0}
              class="rounded-full border border-border px-2 py-1 text-[11px] text-secondary"
            >
              Апелляции: <%= @listing.open_appeal_count %>
            </span>
            <span
              :for={label <- moderation_labels}
              class="rounded-full border border-border px-2 py-1 text-[11px] text-secondary"
            >
              <%= label %>
            </span>
          </div>
          <p class="mt-1 text-xs text-secondary">
            <%= @listing.user.display_name || @listing.user.email || "Пользователь" %> · <%= @listing.category.name %>
          </p>
          <p class="mt-2 text-xs text-muted">
            <%= Catalog.format_price(@listing.price, @listing.price_type) %> · <%= Catalog.countdown_label(
              @listing
            ) %>
          </p>
        </div>

        <.link
          navigate={~p"/listings/#{@listing.id}/pending"}
          class="rounded-full border border-border px-3 py-2 text-xs text-secondary"
        >
          Открыть
        </.link>
      </div>

      <div
        :if={moderation_notes != []}
        class="mt-4 rounded-[20px] border border-border bg-surface px-4 py-3"
      >
        <div class="flex flex-wrap items-center justify-between gap-2">
          <p class="text-xs font-semibold uppercase tracking-[0.24em] text-secondary">
            Автосигналы
          </p>
          <span class="rounded-full border border-border px-2 py-1 text-[11px] text-secondary">
            <%= admin_listing_risk_copy(@listing) %>
          </span>
        </div>
        <p class="mt-2 text-xs leading-5 text-secondary">
          <%= admin_listing_reason_copy(@listing) %>
        </p>
        <div class="mt-3 flex flex-wrap gap-2">
          <span
            :for={note <- moderation_notes}
            class="rounded-full border border-border px-3 py-1 text-[11px] text-secondary"
          >
            <%= note %>
          </span>
        </div>
      </div>

      <%= if admin_listing_appeal_only?(@listing) do %>
        <div class="mt-4 flex flex-wrap gap-2">
          <.link
            navigate={~p"/admin?panel=appeals"}
            class="rounded-full border border-border bg-surface px-4 py-3 text-xs font-medium text-secondary"
          >
            Открыть апелляции
          </.link>
        </div>
      <% else %>
        <div class="mt-4 flex flex-wrap gap-2">
          <button
            type="button"
            phx-click="admin_approve_listing"
            phx-value-listing_id={@listing.id}
            class="sunrise-button px-4 py-3 text-xs"
          >
            Одобрить
          </button>
          <button
            type="button"
            phx-click="admin_flag_listing"
            phx-value-listing_id={@listing.id}
            class="rounded-full border border-border bg-surface px-4 py-3 text-xs font-medium text-secondary"
          >
            Флаг
          </button>
          <button
            type="button"
            phx-click="admin_remove_listing"
            phx-value-listing_id={@listing.id}
            class="rounded-full border border-border bg-surface px-4 py-3 text-xs font-medium text-secondary"
          >
            Снять
          </button>
        </div>
      <% end %>
    </div>
    """
  end

  attr :report, :any, required: true

  defp admin_report_row(assigns) do
    ~H"""
    <div class="rounded-[24px] border border-border bg-elevated p-4">
      <div class="flex items-start justify-between gap-3">
        <div class="min-w-0">
          <div class="flex flex-wrap items-center gap-2">
            <p class="truncate text-sm font-semibold text-primary"><%= @report.listing.title %></p>
            <span class="rounded-full border border-border bg-surface px-2 py-1 text-[11px] font-semibold text-secondary">
              <%= report_reason_label(@report.reason) %>
            </span>
          </div>
          <p class="mt-1 text-xs text-secondary">
            От: <%= @report.reporter.display_name || @report.reporter.email || "Пользователь" %>
          </p>
          <p class="mt-2 text-sm leading-6 text-secondary">
            <%= @report.details || "Комментарий не добавлен." %>
          </p>
        </div>
        <.link
          navigate={~p"/listings/#{@report.listing_id}/pending"}
          class="rounded-full border border-border px-3 py-2 text-xs text-secondary"
        >
          Лот
        </.link>
      </div>

      <div class="mt-4 flex flex-wrap gap-2">
        <button
          type="button"
          phx-click="admin_resolve_report"
          phx-value-report_id={@report.id}
          class="rounded-full border border-border bg-surface px-4 py-3 text-xs font-medium text-secondary"
        >
          Закрыть
        </button>
        <button
          type="button"
          phx-click="admin_dismiss_report"
          phx-value-report_id={@report.id}
          class="rounded-full border border-border bg-surface px-4 py-3 text-xs font-medium text-secondary"
        >
          Отклонить
        </button>
      </div>
    </div>
    """
  end

  attr :appeal, :any, required: true

  defp admin_appeal_row(assigns) do
    ~H"""
    <div class="rounded-[24px] border border-border bg-elevated p-4">
      <div class="flex items-start justify-between gap-3">
        <div class="min-w-0">
          <div class="flex flex-wrap items-center gap-2">
            <p class="truncate text-sm font-semibold text-primary"><%= @appeal.listing.title %></p>
            <span class={deal_badge_classes(@appeal.listing.status)}>
              <%= listing_status_copy(@appeal.listing.status) %>
            </span>
          </div>
          <p class="mt-1 text-xs text-secondary">
            От: <%= @appeal.user.display_name || @appeal.user.email || "Пользователь" %>
          </p>
          <p class="mt-2 text-sm leading-6 text-secondary"><%= @appeal.reason %></p>
        </div>
        <.link
          navigate={~p"/listings/#{@appeal.listing_id}/pending"}
          class="rounded-full border border-border px-3 py-2 text-xs text-secondary"
        >
          Лот
        </.link>
      </div>

      <div class="mt-4 flex flex-wrap gap-2">
        <button
          type="button"
          phx-click="admin_approve_appeal"
          phx-value-appeal_id={@appeal.id}
          class="sunrise-button px-4 py-3 text-xs"
        >
          Вернуть
        </button>
        <button
          type="button"
          phx-click="admin_reject_appeal"
          phx-value-appeal_id={@appeal.id}
          class="rounded-full border border-border bg-surface px-4 py-3 text-xs font-medium text-secondary"
        >
          Отклонить
        </button>
      </div>
    </div>
    """
  end

  attr :event, :any, required: true

  defp admin_audit_row(assigns) do
    ~H"""
    <div class="rounded-[24px] border border-border bg-elevated p-4">
      <div class="flex items-center justify-between gap-3">
        <div>
          <p class="text-sm font-semibold text-primary">
            <%= admin_audit_label(@event.event_type) %>
          </p>
          <p class="mt-1 text-xs text-secondary">
            <%= (@event.user && (@event.user.display_name || @event.user.email)) || "Система" %>
          </p>
        </div>
        <span class="text-[11px] text-muted"><%= chat_timestamp(@event.inserted_at) %></span>
      </div>
      <p class="mt-3 text-sm leading-6 text-secondary"><%= admin_audit_details(@event) %></p>
    </div>
    """
  end

  attr :user, :any, required: true
  attr :current_user, :any, required: true

  defp admin_user_row(assigns) do
    ~H"""
    <div class="rounded-[24px] border border-border bg-elevated p-4">
      <div class="flex items-start justify-between gap-3">
        <div>
          <div class="flex flex-wrap items-center gap-2">
            <p class="text-sm font-semibold text-primary">
              <%= @user.display_name || @user.email || "Пользователь" %>
            </p>
            <span
              :if={@user.role == :admin}
              class="rounded-full border border-border px-2 py-1 text-[11px] text-secondary"
            >
              Админ
            </span>
            <span
              :if={@user.banned}
              class="rounded-full bg-urgency px-2 py-1 text-[11px] font-semibold text-white"
            >
              Заблокирован
            </span>
          </div>
          <p class="mt-1 text-xs text-secondary"><%= @user.email || "Без email" %></p>
          <p class="mt-2 text-xs text-muted">
            Сделок: <%= @user.deal_count || 0 %> · Лотов: <%= @user.listing_count || 0 %>
          </p>
        </div>

        <button
          :if={!@user.banned && @current_user && @current_user.id != @user.id}
          type="button"
          phx-click="admin_ban_user"
          phx-value-user_id={@user.id}
          class="rounded-full border border-border bg-surface px-3 py-2 text-xs font-medium text-secondary"
        >
          Заблокировать
        </button>
      </div>
    </div>
    """
  end

  attr :message, :any, required: true
  attr :current_user, :any, required: true

  defp message_bubble(assigns) do
    ~H"""
    <div class={["flex", @message.sender_id == @current_user.id && "justify-end"]}>
      <div class="max-w-[88%]">
        <p
          :if={@message.sender_id != @current_user.id}
          class="mb-1 px-2 text-[11px] font-semibold uppercase tracking-[0.18em] text-muted"
        >
          <%= @message.sender.display_name || @message.sender.email || "Пользователь" %>
        </p>

        <div class={[
          "rounded-[28px] px-4 py-3 shadow-[0_10px_30px_rgba(15,23,42,0.06)]",
          @message.sender_id == @current_user.id &&
            "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
          @message.sender_id != @current_user.id && "border border-border bg-elevated text-primary"
        ]}>
          <p class="text-sm leading-6 whitespace-pre-line"><%= @message.body %></p>
        </div>

        <p class={[
          "mt-2 px-2 text-[11px]",
          @message.sender_id == @current_user.id && "text-orange-100",
          @message.sender_id != @current_user.id && "text-secondary"
        ]}>
          <%= message_meta_copy(@message, @current_user) %>
        </p>
      </div>
    </div>
    """
  end

  attr :notification, :any, required: true
  attr :current_user, :any, required: true

  defp notification_card(assigns) do
    path = notification_path(assigns.notification)
    assigns = assign(assigns, :path, path)

    ~H"""
    <%= if @path do %>
      <.link
        navigate={@path}
        class="block rounded-[24px] border border-border bg-surface p-4 transition hover:border-orange-400/30"
      >
        <div class="flex items-start justify-between gap-3">
          <div>
            <p class="text-sm font-semibold text-primary"><%= @notification.title %></p>
            <p class="mt-1 text-xs text-secondary"><%= notification_state_copy(@notification) %></p>
          </div>
          <p class="text-[11px] text-muted">
            <%= notification_timestamp(@notification.inserted_at) %>
          </p>
        </div>
        <p class="mt-3 text-sm leading-6 text-secondary"><%= @notification.body %></p>
        <p
          :if={notification_action_copy(@notification, @current_user)}
          class="mt-2 text-xs font-medium text-primary"
        >
          Следующий шаг: <%= notification_action_copy(@notification, @current_user) %>
        </p>
      </.link>
    <% else %>
      <div class="rounded-[24px] border border-border bg-surface p-4">
        <div class="flex items-start justify-between gap-3">
          <div>
            <p class="text-sm font-semibold text-primary"><%= @notification.title %></p>
            <p class="mt-1 text-xs text-secondary"><%= notification_state_copy(@notification) %></p>
          </div>
          <p class="text-[11px] text-muted">
            <%= notification_timestamp(@notification.inserted_at) %>
          </p>
        </div>
        <p class="mt-3 text-sm leading-6 text-secondary"><%= @notification.body %></p>
        <p
          :if={notification_action_copy(@notification, @current_user)}
          class="mt-2 text-xs font-medium text-primary"
        >
          Следующий шаг: <%= notification_action_copy(@notification, @current_user) %>
        </p>
      </div>
    <% end %>
    """
  end

  attr :user, :any, required: true
  attr :count, :integer, required: true

  defp profile_identity_badge(assigns) do
    ~H"""
    <div class="flex flex-col items-center text-center">
      <div class="relative">
        <div class="flex size-28 items-center justify-center rounded-full border-2 border-orange-300 bg-gradient-to-br from-sunriseFrom/20 to-sunriseTo/20 text-4xl font-semibold text-primary">
          <%= profile_initials(@user) %>
        </div>
        <div class="absolute -bottom-3 left-1/2 -translate-x-1/2 rounded-full border border-border bg-surface px-4 py-2 text-sm font-semibold text-primary shadow-[0_10px_35px_rgba(131,131,131,0.12)]">
          <%= @count %>
        </div>
      </div>

      <h2 class="mt-6 text-3xl font-semibold text-primary">
        <%= @user.display_name || @user.email || "Профиль" %>
      </h2>

      <p class="mt-2 text-sm text-secondary">
        <%= profile_identity_meta(@user) %>
      </p>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :href, :string, default: nil
  attr :navigate, :string, default: nil
  attr :emphasized, :boolean, default: false

  defp profile_action_tile(assigns) do
    ~H"""
    <%= if @navigate do %>
      <.link
        navigate={@navigate}
        class={[
          "rounded-[24px] px-4 py-4 text-left transition",
          @emphasized && "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
          !@emphasized && "border border-border bg-elevated text-primary"
        ]}
      >
        <span class="block text-sm font-semibold"><%= @title %></span>
        <span
          :if={@subtitle}
          class={[
            "mt-1 block text-xs",
            @emphasized && "text-orange-50",
            !@emphasized && "text-secondary"
          ]}
        >
          <%= @subtitle %>
        </span>
      </.link>
    <% else %>
      <a
        href={@href || "#"}
        class={[
          "block rounded-[24px] px-4 py-4 text-left transition",
          @emphasized && "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
          !@emphasized && "border border-border bg-elevated text-primary"
        ]}
      >
        <span class="block text-sm font-semibold"><%= @title %></span>
        <span
          :if={@subtitle}
          class={[
            "mt-1 block text-xs",
            @emphasized && "text-orange-50",
            !@emphasized && "text-secondary"
          ]}
        >
          <%= @subtitle %>
        </span>
      </a>
    <% end %>
    """
  end

  attr :deal, :any, required: true
  attr :current_user, :any, required: true

  defp profile_deal_row(assigns) do
    counterpart = deal_counterparty(assigns.deal, assigns.current_user)

    assigns =
      assign(assigns,
        counterpart: counterpart,
        counterpart_meta: profile_avatar_badge_copy(counterpart)
      )

    ~H"""
    <div class="rounded-[28px] border border-border bg-elevated p-4">
      <div class="flex items-start gap-4">
        <div class="relative shrink-0">
          <div class="flex size-16 items-center justify-center rounded-full border border-orange-300 bg-gradient-to-br from-sunriseFrom/15 to-sunriseTo/15 text-lg font-semibold text-primary">
            <%= profile_initials(@counterpart) %>
          </div>
          <span
            :if={@counterpart_meta}
            class="absolute -bottom-2 right-0 rounded-full bg-[var(--color-text-secondary)] px-2 py-1 text-[11px] font-medium text-white"
          >
            <%= @counterpart_meta %>
          </span>
        </div>

        <div class="min-w-0 flex-1">
          <div class="flex items-start justify-between gap-3">
            <p class="text-sm font-semibold leading-6 text-primary"><%= @deal.listing.title %></p>
            <span class={deal_badge_classes(@deal.status)}>
              <%= deal_status_for_user_copy(@deal, @current_user) %>
            </span>
          </div>
          <p class="mt-2 text-xs text-secondary">
            <%= @counterpart.display_name || @counterpart.email || "Пользователь" %>
          </p>
          <p class="mt-1 text-xs text-secondary"><%= Catalog.location_label(@deal.listing) %></p>
          <p class="mt-1 text-xs text-muted"><%= deal_timing_copy(@deal) %></p>
          <p :if={profile_deal_follow_up_copy(@deal, @current_user)} class="mt-1 text-xs text-muted">
            <%= profile_deal_follow_up_copy(@deal, @current_user) %>
          </p>
          <p :if={deal_rating_copy(@deal)} class="mt-2 text-xs text-secondary">
            <%= deal_rating_copy(@deal) %>
          </p>
        </div>
      </div>
    </div>
    """
  end

  attr :review, :any, required: true

  defp review_card(assigns) do
    ~H"""
    <div class="rounded-[24px] border border-border bg-elevated p-4">
      <div class="flex items-center justify-between gap-3">
        <p class="text-sm font-medium text-primary"><%= @review.listing.title %></p>
        <span class="text-xs text-secondary"><%= deal_rating_copy(@review) %></span>
      </div>
      <p class="mt-2 text-xs text-secondary"><%= review_author_copy(@review) %></p>
      <p class="mt-3 text-sm leading-6 text-primary"><%= deal_review_body(@review) %></p>
      <p class="mt-2 text-xs text-muted"><%= review_timestamp_copy(@review) %></p>
    </div>
    """
  end

  attr :user, :any, required: true
  attr :review_count, :integer, required: true

  defp reputation_snapshot(assigns) do
    ~H"""
    <div class="rounded-[32px] border border-border bg-surface p-5">
      <h2 class="text-lg font-semibold text-primary">Репутация</h2>
      <div class="mt-4 grid grid-cols-1 gap-3 sm:grid-cols-2">
        <p class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-primary">
          <%= rating_summary_copy(@user) %>
        </p>
        <p class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-primary">
          <%= review_count_copy(@review_count) %>
        </p>
        <p class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-primary">
          <%= verified_deal_count_copy(@user) %>
        </p>
        <p class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-primary">
          <%= unverified_deal_count_copy(@user) %>
        </p>
      </div>
    </div>
    """
  end

  attr :listing, :any, required: true
  attr :share_targets, :list, required: true

  defp share_actions(assigns) do
    ~H"""
    <div class="rounded-[32px] border border-border bg-surface p-6">
      <p class="text-sm font-semibold text-primary">Поделиться объявлением</p>
      <p class="mt-2 text-sm leading-6 text-secondary">
        Ссылка уже активна и ведёт на карточку объявления.
      </p>

      <div class="mt-4 grid grid-cols-1 gap-3 sm:grid-cols-3">
        <button
          :for={{label, target} <- @share_targets}
          type="button"
          phx-click="share_listing"
          phx-value-target={target}
          class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm font-medium text-primary"
        >
          <%= label %>
        </button>
      </div>

      <p class="mt-4 break-all text-xs text-muted"><%= url(~p"/listings/#{@listing.id}") %></p>
    </div>
    """
  end

  defp listing_page_copy(base_copy, nil), do: base_copy

  defp listing_page_copy(base_copy, listing) do
    %{base_copy | title: listing.title}
  end

  defp pending_page_copy(base_copy, nil), do: base_copy

  defp pending_page_copy(base_copy, listing) do
    case listing.status do
      :active ->
        %{base_copy | subtitle: "Объявление прошло модерацию и уже попало в ленту."}

      :flagged ->
        %{base_copy | subtitle: "Объявление скрыто и ожидает ручной проверки."}

      _ ->
        base_copy
    end
  end

  defp pending_status_copy(%Listing{status: :pending_moderation}) do
    "Это объявление проверяется модерацией. Скоро будет доступно."
  end

  defp pending_status_copy(%Listing{status: :active}) do
    "Объявление одобрено. Листинг уже активен и доступен для просмотра."
  end

  defp pending_status_copy(%Listing{status: :flagged}) do
    "Объявление было отмечено как рискованное и временно скрыто."
  end

  defp pending_status_copy(%Listing{} = listing) do
    "Текущий статус: #{listing.status}."
  end

  defp build_revision_form(nil, _current_user), do: nil

  defp build_revision_form(%Listing{} = listing, current_user) do
    if owner_listing?(current_user, listing) do
      listing
      |> Catalog.change_listing_revision(%{})
      |> to_form(as: :revision)
    else
      nil
    end
  end

  defp build_report_form(nil, _current_user), do: nil

  defp build_report_form(%Listing{} = listing, current_user) do
    if current_user && !owner_listing?(current_user, listing) do
      %Moderation.Report{}
      |> Moderation.change_report(%{})
      |> to_form(as: :report)
    else
      nil
    end
  end

  defp build_appeal_form(nil, _current_user), do: nil

  defp build_appeal_form(%Listing{} = listing, current_user) do
    if owner_listing?(current_user, listing) and listing.status in [:flagged, :removed] do
      %Moderation.Appeal{}
      |> Moderation.change_appeal(%{})
      |> to_form(as: :appeal)
    else
      nil
    end
  end

  defp build_listing_payments(%Listing{} = listing, current_user) do
    if owner_listing?(current_user, listing) do
      Billing.list_listing_payments(listing)
    else
      []
    end
  end

  defp build_listing_payments(_listing, _current_user), do: []

  attr :anchor_id, :string, default: "listing-boost"
  attr :listing, :map, required: true
  attr :payments, :list, default: []
  attr :boost_options, :list, default: []

  defp boost_management_panel(assigns) do
    ~H"""
    <div id={@anchor_id} class="mt-5 rounded-[24px] border border-border bg-elevated p-4">
      <div class="flex items-start justify-between gap-3">
        <div>
          <p class="text-xs uppercase tracking-[0.18em] text-muted">Продвижение</p>
          <h3 class="mt-2 text-sm font-semibold text-primary">Поднять карточку в ленте</h3>
        </div>
        <span class="text-right text-xs text-secondary">
          <%= Billing.boost_status_copy(@listing) %>
        </span>
      </div>

      <div class="mt-4 space-y-3">
        <button
          :for={option <- @boost_options}
          type="button"
          phx-click="start_boost_checkout"
          phx-value-tier={option.code}
          class="w-full rounded-[20px] border border-border bg-surface px-4 py-3 text-left"
        >
          <div class="flex items-center justify-between gap-3">
            <span class="text-sm font-medium text-primary"><%= option.label %></span>
            <span class="text-sm text-primary">
              <%= Catalog.format_price(option.amount, :fixed) %>
            </span>
          </div>
          <p class="mt-2 text-xs text-secondary"><%= option.subtitle %></p>
        </button>
      </div>

      <div class="mt-4 rounded-[20px] border border-border bg-surface px-4 py-3">
        <div class="flex items-center justify-between gap-3">
          <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Последние платежи</p>
          <span class="text-xs text-secondary"><%= length(@payments) %></span>
        </div>

        <div :if={Enum.empty?(@payments)} class="mt-3 text-sm text-secondary">
          Платежей пока не было.
        </div>

        <div
          :for={payment <- @payments}
          class="mt-3 rounded-[18px] border border-border bg-elevated px-4 py-3"
        >
          <div class="flex items-center justify-between gap-3">
            <span class="text-sm font-medium text-primary"><%= payment_kind_copy(payment) %></span>
            <span class="text-xs text-secondary">
              <%= Catalog.format_price(payment.amount, :fixed) %>
            </span>
          </div>
          <p class="mt-2 text-xs text-secondary"><%= Billing.payment_status_copy(payment) %></p>
          <.link
            :if={payment.status == :pending && payment.checkout_url}
            href={payment.checkout_url}
            target="_blank"
            rel="noreferrer"
            class="mt-3 inline-flex text-xs font-medium text-primary"
          >
            Открыть оплату
          </.link>
        </div>
      </div>
    </div>
    """
  end

  defp refresh_pending_listing(socket, listing_id) do
    listing = Catalog.get_listing(listing_id)

    socket
    |> assign(:listing, listing)
    |> assign(:listing_payments, build_listing_payments(listing, socket.assigns.current_user))
    |> assign(:appeal_form, build_appeal_form(listing, socket.assigns.current_user))
    |> assign(:latest_revision, Catalog.get_latest_listing_revision(listing))
    |> assign(:revision_form, build_revision_form(listing, socket.assigns.current_user))
  end

  defp refresh_listing_payments(socket, listing_id) do
    listing = Catalog.get_listing(listing_id)

    socket
    |> assign(:listing, listing)
    |> assign(:listing_payments, build_listing_payments(listing, socket.assigns.current_user))
  end

  defp payment_kind_copy(%{kind: :boost_6h}), do: "Буст на 6 часов"
  defp payment_kind_copy(%{kind: :boost_lifetime}), do: "Буст до конца лота"
  defp payment_kind_copy(_payment), do: "Продвижение"

  defp refresh_public_user_profile(%{assigns: %{public_user: nil}} = socket), do: socket

  defp refresh_public_user_profile(socket) do
    public_user = Accounts.get_user(socket.assigns.public_user.id)
    profile_listings = Catalog.list_user_listings(public_user, status: :active)

    socket
    |> assign(:public_user, public_user)
    |> assign(:profile_listings, profile_listings)
    |> assign(
      :follows_public_user,
      Notifications.following?(socket.assigns.current_user, public_user)
    )
    |> assign(:public_user_follower_count, Notifications.follower_count(public_user))
  end

  defp refresh_admin_dashboard(socket) do
    dashboard = Admin.dashboard()

    assign(socket,
      admin_appeals: Moderation.open_appeals(),
      admin_audit_events: dashboard.audit_events,
      admin_stats: dashboard.stats,
      admin_moderation_queue: dashboard.moderation_queue,
      admin_recent_users: dashboard.recent_users,
      admin_reports: Moderation.open_reports()
    )
  end

  defp owner_listing(socket) do
    if owner_listing?(socket.assigns.current_user, socket.assigns[:listing]) do
      socket.assigns.listing
    else
      nil
    end
  end

  defp owner_listing?(nil, _listing), do: false
  defp owner_listing?(_user, nil), do: false
  defp owner_listing?(user, listing), do: user.id == listing.user_id

  defp maybe_track_listing_view(nil, _viewer), do: nil

  defp maybe_track_listing_view(listing, viewer) do
    case Catalog.track_listing_view(listing, viewer: viewer) do
      {:ok, tracked_listing} -> tracked_listing
    end
  end

  defp maybe_subscribe_to_conversation(socket, %{
         conversation: %{id: conversation_id} = conversation
       }) do
    if connected?(socket) and socket.assigns.subscribed_conversation_id != conversation_id do
      Messaging.subscribe_conversation(conversation)
      assign(socket, :subscribed_conversation_id, conversation_id)
    else
      socket
    end
  end

  defp maybe_subscribe_to_conversation(socket, _assigns), do: socket

  defp chat_assigns(nil), do: {[], []}

  defp chat_assigns(user) do
    conversations = Messaging.list_conversations(user)
    {conversations, build_chat_rows(conversations, user)}
  end

  defp build_chat_rows(conversations, user) do
    deals_by_conversation_id =
      conversations
      |> Enum.map(& &1.id)
      |> Trust.deals_by_conversation_ids()

    conversations
    |> Enum.map(fn conversation ->
      counterpart = Messaging.counterpart(conversation, user)
      deal = Map.get(deals_by_conversation_id, conversation.id)
      row_timestamp = conversation.last_message_at || conversation.inserted_at

      %{
        id: conversation.id,
        counterpart: counterpart.display_name || counterpart.email || "Пользователь",
        listing_title: conversation.listing.title,
        listing_status: listing_status_copy(conversation.listing.status),
        preview:
          conversation.last_message_preview || "Покупатель отметил интерес. Диалог открыт.",
        timestamp: chat_timestamp(row_timestamp),
        sort_timestamp_value: chat_row_sort_timestamp_value(row_timestamp),
        unread_count: Messaging.unread_count(conversation, user),
        deal: deal,
        deal_meta_copy: chat_row_deal_meta_copy(deal, user),
        deal_status_label: deal_status_for_user_copy(deal, user)
      }
    end)
    |> prioritize_chat_rows(user)
  end

  defp load_chat_thread_assigns(socket, conversation_id) do
    user = socket.assigns.current_user

    case user && Messaging.get_conversation_for_user(conversation_id, user) do
      nil ->
        %{
          chat_rows: [],
          conversation: nil,
          conversation_deal: nil,
          conversation_counterpart: nil,
          conversation_listing_status: nil,
          conversation_title: nil,
          conversations: [],
          deal_review_form: empty_deal_review_form(),
          message_form: empty_message_form(),
          messages: []
        }

      conversation ->
        {:ok, conversation} = Messaging.mark_conversation_read(conversation, user)
        {conversations, chat_rows} = chat_assigns(user)

        %{
          chat_rows: chat_rows,
          conversation: conversation,
          conversation_deal: Trust.get_deal_by_conversation(conversation),
          conversation_counterpart: chat_counterpart_label(conversation, user),
          conversation_listing_status: listing_status_copy(conversation.listing.status),
          conversation_title: conversation.listing.title,
          conversations: conversations,
          deal_review_form: empty_deal_review_form(),
          message_form: empty_message_form(),
          messages: Messaging.list_messages(conversation)
        }
    end
  end

  defp refresh_chat_thread(socket, conversation_id) do
    assigns = load_chat_thread_assigns(socket, conversation_id)

    socket
    |> assign(assigns)
    |> maybe_subscribe_to_conversation(assigns)
  end

  defp chat_participant(socket) do
    case socket.assigns do
      %{current_user: user, conversation: conversation}
      when not is_nil(user) and not is_nil(conversation) ->
        conversation

      _ ->
        nil
    end
  end

  defp empty_message_form do
    %Message{}
    |> Messaging.change_message(%{})
    |> to_form(as: :message)
  end

  defp empty_deal_review_form do
    deal_review_form(%{"buyer_rating" => "", "buyer_review" => ""})
  end

  defp deal_review_form(attrs) when is_map(attrs) do
    normalized_attrs =
      Enum.into(attrs, %{}, fn {key, value} ->
        {to_string(key), value}
      end)

    to_form(normalized_attrs, as: :deal_review)
  end

  defp message_form_attrs(socket, attrs) do
    attrs =
      Enum.into(attrs, %{}, fn {key, value} ->
        {to_string(key), value}
      end)

    case socket.assigns do
      %{conversation: %{id: conversation_id}, current_user: %{id: user_id}} ->
        attrs
        |> Map.put("conversation_id", conversation_id)
        |> Map.put("sender_id", user_id)

      _ ->
        attrs
    end
  end

  defp chat_counterpart_label(conversation, user) do
    counterpart = Messaging.counterpart(conversation, user)
    counterpart.display_name || counterpart.email || "Пользователь"
  end

  defp listing_status_copy(:pending_moderation), do: "На модерации"
  defp listing_status_copy(:active), do: "Активно"
  defp listing_status_copy(:flagged), do: "Ручная проверка"
  defp listing_status_copy(:expired), do: "Истекло"
  defp listing_status_copy(:sold), do: "Продано"
  defp listing_status_copy(:removed), do: "Скрыто"
  defp listing_status_copy(_status), do: "Без статуса"

  defp chat_timestamp(nil), do: "Новый интерес"

  defp chat_timestamp(timestamp) do
    Calendar.strftime(timestamp, "%d.%m %H:%M")
  end

  defp message_timestamp(timestamp), do: chat_timestamp(timestamp)

  defp message_meta_copy(message, current_user) do
    sent_at = message_timestamp(message.inserted_at)

    if message.sender_id == current_user.id do
      "#{sent_at} • #{message_delivery_state(message)}"
    else
      sent_at
    end
  end

  defp message_delivery_state(%{read_at: nil}), do: "Отправлено"
  defp message_delivery_state(_message), do: "Прочитано"

  defp deal_status_copy(:pending_buyer_confirmation), do: "Ожидает покупателя"
  defp deal_status_copy(:confirmed), do: "Подтверждена"
  defp deal_status_copy(:unverified), do: "Без подтверждения"
  defp deal_status_copy(_status), do: "Сделка"

  defp deal_status_for_user_copy(
         %{status: :pending_buyer_confirmation, buyer_id: buyer_id},
         current_user
       )
       when not is_nil(current_user) and buyer_id == current_user.id,
       do: "Нужно подтвердить"

  defp deal_status_for_user_copy(%{status: status}, _current_user), do: deal_status_copy(status)
  defp deal_status_for_user_copy(_deal, _current_user), do: nil

  defp deal_badge_classes(:pending_buyer_confirmation),
    do: "rounded-full bg-urgency px-2 py-1 text-[11px] font-semibold text-white"

  defp deal_badge_classes(:confirmed),
    do:
      "rounded-full border border-border bg-surface px-2 py-1 text-[11px] font-semibold text-secondary"

  defp deal_badge_classes(:unverified),
    do:
      "rounded-full border border-border bg-surface px-2 py-1 text-[11px] font-semibold text-secondary"

  defp deal_badge_classes(_status),
    do:
      "rounded-full border border-border bg-surface px-2 py-1 text-[11px] font-semibold text-secondary"

  defp deal_status_banner(nil, current_user) when not is_nil(current_user) do
    "Продавец может отметить лот как проданный прямо в этом диалоге."
  end

  defp deal_status_banner(nil, _current_user), do: "Сделка ещё не начата."

  defp deal_status_banner(
         %{status: :pending_buyer_confirmation, buyer_id: buyer_id},
         current_user
       )
       when not is_nil(current_user) and buyer_id == current_user.id,
       do:
         "Продавец отметил лот как проданный. Подтвердите сделку, если товар передан, иначе через 24 часа она закроется автоматически."

  defp deal_status_banner(
         %{status: :pending_buyer_confirmation, seller_id: seller_id},
         current_user
       )
       when not is_nil(current_user) and seller_id == current_user.id,
       do:
         "Сделка ждёт покупателя. Если он не отвечает, Flashi отправит напоминание автоматически, а продавец может закрыть сделку без подтверждения."

  defp deal_status_banner(%{status: :pending_buyer_confirmation}, _current_user),
    do: "Сделка создана и ожидает подтверждение покупателя."

  defp deal_status_banner(%{status: :confirmed}, _current_user),
    do: "Сделка подтверждена обеими сторонами."

  defp deal_status_banner(%{status: :unverified}, _current_user),
    do: "Сделка завершена без подтверждения."

  defp deal_party_label(%{seller_id: seller_id, buyer: buyer}, current_user)
       when not is_nil(current_user) and seller_id == current_user.id,
       do: "Покупатель: #{buyer.display_name || buyer.email || "Покупатель"}"

  defp deal_party_label(%{seller: seller}, _current_user),
    do: "Продавец: #{seller.display_name || seller.email || "Продавец"}"

  defp deal_timing_copy(%{confirmed_at: %DateTime{} = confirmed_at}),
    do: "Подтверждена #{chat_timestamp(confirmed_at)}"

  defp deal_timing_copy(%{seller_marked_sold_at: %DateTime{} = marked_at}),
    do: "Отмечена продавцом #{chat_timestamp(marked_at)}"

  defp deal_timing_copy(_deal), do: "Статус сделки обновится после следующего шага."

  defp deal_deadline_copy(%{
         status: :pending_buyer_confirmation,
         seller_marked_sold_at: %DateTime{} = marked_at
       }),
       do: "Автозакрытие #{chat_timestamp(DateTime.add(marked_at, 24 * 60 * 60, :second))}"

  defp deal_deadline_copy(_deal), do: nil

  defp deal_rating_copy(%{buyer_rating: rating}) when is_integer(rating),
    do: "Оценка продавцу: #{rating} ★"

  defp deal_rating_copy(_deal), do: nil

  defp deal_reminder_copy(%{buyer_reminded_at: %DateTime{} = reminded_at}),
    do: "Напоминание отправлено #{chat_timestamp(reminded_at)}"

  defp deal_reminder_copy(_deal), do: nil

  defp chat_row_deal_meta_copy(
         %{status: :pending_buyer_confirmation, buyer_id: buyer_id} = deal,
         current_user
       )
       when not is_nil(current_user) and buyer_id == current_user.id,
       do: buyer_pending_deal_prompt_copy(deal)

  defp chat_row_deal_meta_copy(%{status: :pending_buyer_confirmation} = deal, _current_user) do
    [deal_reminder_copy(deal), pending_deal_window_copy(deal)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" • ")
  end

  defp chat_row_deal_meta_copy(_deal, _current_user), do: nil

  defp profile_deal_follow_up_copy(%{status: :pending_buyer_confirmation} = deal, current_user),
    do: chat_row_deal_meta_copy(deal, current_user)

  defp profile_deal_follow_up_copy(_deal, _current_user), do: nil

  defp pending_deal_badge_copy(deals, current_user)
       when is_list(deals) and not is_nil(current_user) do
    buyer_pending_count =
      Enum.count(deals, fn deal ->
        deal.status == :pending_buyer_confirmation and deal.buyer_id == current_user.id
      end)

    seller_pending_count =
      Enum.count(deals, fn deal ->
        deal.status == :pending_buyer_confirmation and deal.seller_id == current_user.id
      end)

    []
    |> maybe_append_pending_badge(buyer_pending_count, "Нужно подтвердить")
    |> maybe_append_pending_badge(seller_pending_count, "В ожидании")
    |> case do
      [] -> nil
      badges -> Enum.join(badges, " • ")
    end
  end

  defp pending_deal_badge_copy(_deals, _current_user), do: nil

  defp action_required_summary_copy(deals, current_user) do
    case profile_action_required_count(deals, current_user) do
      0 -> nil
      count -> "Нужен ваш шаг: #{count}"
    end
  end

  defp pending_deal_window_copy(%{status: :pending_buyer_confirmation} = deal) do
    if pending_deal_overdue?(deal) do
      "Автозакрытие задержалось"
    else
      case deal_deadline_copy(deal) do
        nil -> "Ожидается автозакрытие"
        deadline_copy -> String.replace_prefix(deadline_copy, "Автозакрытие ", "До автозакрытия ")
      end
    end
  end

  defp pending_deal_window_copy(_deal), do: nil

  defp buyer_pending_deal_prompt_copy(%{status: :pending_buyer_confirmation} = deal) do
    if pending_deal_overdue?(deal) do
      "Подтвердите в чате как можно скорее."
    else
      deal
      |> pending_deal_window_copy()
      |> String.replace_prefix("До автозакрытия ", "Подтвердите до ")
    end
  end

  defp buyer_pending_deal_prompt_copy(_deal), do: nil

  defp pending_deal_overdue?(%{
         status: :pending_buyer_confirmation,
         seller_marked_sold_at: %DateTime{} = marked_at
       }) do
    marked_at
    |> DateTime.add(24 * 60 * 60, :second)
    |> DateTime.compare(DateTime.utc_now())
    |> Kernel.!=(:gt)
  end

  defp pending_deal_overdue?(_deal), do: false

  defp maybe_append_pending_badge(badges, 0, _label), do: badges

  defp maybe_append_pending_badge(badges, count, label),
    do: badges ++ ["#{label}: #{count}"]

  defp prioritize_profile_deals(deals, current_user)
       when is_list(deals) and not is_nil(current_user) do
    Enum.sort_by(deals, fn deal ->
      {deal_priority_for_user(deal, current_user), -deal_sort_timestamp_value(deal)}
    end)
  end

  defp prioritize_profile_deals(deals, _current_user), do: deals

  defp split_profile_deals(deals, current_user)
       when is_list(deals) and not is_nil(current_user) do
    Enum.split_with(deals, &deal_requires_action?(&1, current_user))
  end

  defp split_profile_deals(deals, _current_user), do: {deals, []}

  defp profile_action_required_count(deals, current_user)
       when is_list(deals) and not is_nil(current_user) do
    Enum.count(deals, &deal_requires_action?(&1, current_user))
  end

  defp profile_action_required_count(_deals, _current_user), do: 0

  defp profile_immediate_action_count(deals, current_user)
       when is_list(deals) and not is_nil(current_user) do
    Enum.count(deals, fn deal ->
      deal_priority_for_user(deal, current_user) in [0, 2]
    end)
  end

  defp profile_immediate_action_count(_deals, _current_user), do: 0

  defp profile_waiting_on_other_side_count(deals, current_user)
       when is_list(deals) and not is_nil(current_user) do
    Enum.count(deals, fn deal ->
      deal_priority_for_user(deal, current_user) == 1
    end)
  end

  defp profile_waiting_on_other_side_count(_deals, _current_user), do: 0

  defp profile_settled_count(deals, current_user)
       when is_list(deals) and not is_nil(current_user) do
    Enum.count(deals, fn deal ->
      deal_priority_for_user(deal, current_user) >= 3
    end)
  end

  defp profile_settled_count(_deals, _current_user), do: 0

  defp deal_requires_action?(deal, current_user),
    do: deal_priority_for_user(deal, current_user) < 3

  defp deal_priority_for_user(
         %{status: :pending_buyer_confirmation, buyer_id: buyer_id},
         current_user
       )
       when buyer_id == current_user.id,
       do: 0

  defp deal_priority_for_user(
         %{status: :pending_buyer_confirmation, seller_id: seller_id},
         current_user
       )
       when seller_id == current_user.id,
       do: 1

  defp deal_priority_for_user(
         %{status: status, buyer_id: buyer_id, buyer_rating: nil},
         current_user
       )
       when status in [:confirmed, :unverified] and buyer_id == current_user.id,
       do: 2

  defp deal_priority_for_user(_deal, _current_user), do: 3

  defp deal_sort_timestamp_value(%{updated_at: %DateTime{} = updated_at}),
    do: DateTime.to_unix(updated_at, :microsecond)

  defp deal_sort_timestamp_value(%{inserted_at: %DateTime{} = inserted_at}),
    do: DateTime.to_unix(inserted_at, :microsecond)

  defp deal_sort_timestamp_value(_deal), do: 0

  defp prioritize_chat_rows(rows, current_user) when is_list(rows) and not is_nil(current_user) do
    Enum.sort_by(rows, fn row ->
      {chat_row_priority(row, current_user), -Map.get(row, :sort_timestamp_value, 0)}
    end)
  end

  defp prioritize_chat_rows(rows, _current_user), do: rows

  defp chat_action_required_summary_copy(rows, current_user) do
    case chat_action_required_count(rows, current_user) do
      0 -> nil
      count -> "Нужен ваш шаг: #{count}"
    end
  end

  defp chat_action_required_count(rows, current_user)
       when is_list(rows) and not is_nil(current_user) do
    Enum.count(rows, &(chat_row_priority(&1, current_user) < 3))
  end

  defp chat_action_required_count(_rows, _current_user), do: 0

  defp total_chat_unread_count(rows) when is_list(rows) do
    Enum.reduce(rows, 0, fn row, total ->
      total + Map.get(row, :unread_count, 0)
    end)
  end

  defp total_chat_unread_count(_rows), do: 0

  defp chat_action_rows(rows, current_user) when is_list(rows) and not is_nil(current_user) do
    Enum.filter(rows, &(chat_row_priority(&1, current_user) < 3))
  end

  defp chat_action_rows(_rows, _current_user), do: []

  defp chat_backlog_rows(rows, current_user) when is_list(rows) and not is_nil(current_user) do
    Enum.reject(rows, &(chat_row_priority(&1, current_user) < 3))
  end

  defp chat_backlog_rows(_rows, _current_user), do: []

  defp chat_row_priority(%{deal: deal}, current_user) when not is_nil(deal),
    do: deal_priority_for_user(deal, current_user)

  defp chat_row_priority(_row, _current_user), do: 4

  defp chat_row_sort_timestamp_value(%DateTime{} = timestamp),
    do: DateTime.to_unix(timestamp, :microsecond)

  defp chat_row_sort_timestamp_value(_timestamp), do: 0

  defp deal_review_body(%{buyer_review: review}) when is_binary(review), do: review
  defp deal_review_body(_deal), do: "Без текстового комментария."

  defp can_mark_deal_sold?(conversation, nil, current_user)
       when not is_nil(conversation) and not is_nil(current_user),
       do: conversation.seller_id == current_user.id and conversation.listing.status == :active

  defp can_mark_deal_sold?(_conversation, _deal, _current_user), do: false

  defp can_confirm_deal?(%{status: :pending_buyer_confirmation, buyer_id: buyer_id}, current_user)
       when not is_nil(current_user),
       do: buyer_id == current_user.id

  defp can_confirm_deal?(_deal, _current_user), do: false

  defp can_finalize_unverified_deal?(
         %{status: :pending_buyer_confirmation, seller_id: seller_id},
         current_user
       )
       when not is_nil(current_user),
       do: seller_id == current_user.id

  defp can_finalize_unverified_deal?(_deal, _current_user), do: false

  defp can_send_deal_reminder?(
         %{status: :pending_buyer_confirmation, seller_id: seller_id, buyer_reminded_at: nil},
         current_user
       )
       when not is_nil(current_user),
       do: seller_id == current_user.id

  defp can_send_deal_reminder?(
         %{
           status: :pending_buyer_confirmation,
           seller_id: seller_id,
           buyer_reminded_at: reminded_at
         },
         current_user
       )
       when not is_nil(current_user) and not is_nil(reminded_at),
       do:
         seller_id == current_user.id and
           DateTime.diff(DateTime.utc_now(), reminded_at, :second) >= 30 * 60

  defp can_send_deal_reminder?(_deal, _current_user), do: false

  defp can_rate_seller?(%{status: status, buyer_id: buyer_id, buyer_rating: nil}, current_user)
       when not is_nil(current_user),
       do: status in [:confirmed, :unverified] and buyer_id == current_user.id

  defp can_rate_seller?(_deal, _current_user), do: false

  defp seller_reputation_copy(nil), do: nil
  defp seller_reputation_copy(%{average_rating: nil}), do: nil

  defp seller_reputation_copy(%{average_rating: average_rating, verified_deal_count: deal_count}),
    do: "#{average_rating} ★ · #{deal_count} сделок"

  defp seller_identity_copy(nil), do: "Flashi"

  defp seller_identity_copy(%{display_name: display_name}) when is_binary(display_name),
    do: display_name

  defp seller_identity_copy(%{email: email}) when is_binary(email), do: email
  defp seller_identity_copy(_user), do: "Flashi"

  defp profile_avatar_badge_copy(nil), do: nil
  defp profile_avatar_badge_copy(%{average_rating: nil}), do: nil

  defp profile_avatar_badge_copy(%{average_rating: average_rating}),
    do: "#{average_rating}"

  defp profile_initials(nil), do: "F"

  defp profile_initials(%{display_name: display_name}) when is_binary(display_name) do
    display_name
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(2)
    |> Enum.map(&String.first/1)
    |> Enum.join()
    |> case do
      "" -> "F"
      initials -> initials
    end
  end

  defp profile_initials(%{email: email}) when is_binary(email),
    do: email |> String.first() |> String.upcase()

  defp profile_initials(_user), do: "F"

  defp chat_label_initials(label) when is_binary(label) do
    label
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(2)
    |> Enum.map(&String.first/1)
    |> Enum.join()
    |> case do
      "" -> "F"
      initials -> initials
    end
  end

  defp chat_label_initials(_label), do: "F"

  defp profile_identity_meta(%{city: city, average_rating: average_rating})
       when is_binary(city) and not is_nil(average_rating),
       do: "#{city} • #{average_rating} ★"

  defp profile_identity_meta(%{city: city}) when is_binary(city), do: city
  defp profile_identity_meta(%{email: email}) when is_binary(email), do: email
  defp profile_identity_meta(_user), do: "Flashi"

  defp deal_counterparty(%{buyer_id: buyer_id, buyer: buyer}, current_user)
       when not is_nil(current_user) and buyer_id != current_user.id,
       do: buyer

  defp deal_counterparty(%{seller: seller}, _current_user), do: seller

  defp review_author_copy(%{buyer: buyer}) when not is_nil(buyer),
    do: "Покупатель: #{buyer.display_name || buyer.email || "Покупатель"}"

  defp review_author_copy(_deal), do: "Покупатель"

  defp review_timestamp_copy(%{buyer_rated_at: %DateTime{} = rated_at}),
    do: "Отзыв оставлен #{chat_timestamp(rated_at)}"

  defp review_timestamp_copy(_deal), do: "Отзыв сохранён после завершения сделки."

  defp rating_summary_copy(nil), do: "Средняя оценка: пока нет"
  defp rating_summary_copy(%{average_rating: nil}), do: "Средняя оценка: пока нет"

  defp rating_summary_copy(%{average_rating: average_rating}),
    do: "Средняя оценка: #{average_rating} ★"

  defp review_count_copy(review_count), do: "Отзывов: #{review_count}"

  defp verified_deal_count_copy(%{verified_deal_count: count}),
    do: "Подтверждено: #{count || 0}"

  defp verified_deal_count_copy(_user), do: "Подтверждено: 0"

  defp unverified_deal_count_copy(%{deal_count: deal_count, verified_deal_count: verified_count}) do
    unverified_count = max((deal_count || 0) - (verified_count || 0), 0)
    "Без подтверждения: #{unverified_count}"
  end

  defp unverified_deal_count_copy(_user), do: "Без подтверждения: 0"

  defp deal_rating_options do
    Enum.map(5..1//-1, &{"#{&1} ★", &1})
  end

  defp report_reason_options do
    [
      {"Спам", :spam},
      {"Мошенничество", :scam},
      {"Запрещённый товар", :prohibited},
      {"Оскорбительный контент", :offensive},
      {"Другое", :other}
    ]
  end

  defp report_reason_label(:spam), do: "Спам"
  defp report_reason_label(:scam), do: "Мошенничество"
  defp report_reason_label(:prohibited), do: "Запрещённый товар"
  defp report_reason_label(:offensive), do: "Оскорбительный контент"
  defp report_reason_label(:other), do: "Другое"
  defp report_reason_label("spam"), do: "Спам"
  defp report_reason_label("scam"), do: "Мошенничество"
  defp report_reason_label("prohibited"), do: "Запрещённый товар"
  defp report_reason_label("offensive"), do: "Оскорбительный контент"
  defp report_reason_label("other"), do: "Другое"
  defp report_reason_label(_reason), do: "Жалоба"

  defp admin_panel_options do
    [
      {"queue", "Очередь"},
      {"reports", "Жалобы"},
      {"appeals", "Апелляции"},
      {"audit", "Аудит"},
      {"users", "Пользователи"}
    ]
  end

  defp admin_panel_label(panel) do
    case Enum.find(admin_panel_options(), fn {value, _label} -> value == panel end) do
      {_value, label} -> label
      nil -> "Очередь"
    end
  end

  defp normalize_admin_panel(panel)
       when panel in ["queue", "reports", "appeals", "audit", "users"],
       do: panel

  defp normalize_admin_panel(_panel), do: "queue"

  defp admin_queue_filter_options do
    [
      {"all", "Все"},
      {"urgent", "Срочные"},
      {"review", "Скоро"},
      {"normal", "Обычные"},
      {"pending", "На модерации"},
      {"flagged", "Флаги"}
    ]
  end

  defp normalize_admin_queue_filter("urgent"), do: "urgent"
  defp normalize_admin_queue_filter("review"), do: "review"
  defp normalize_admin_queue_filter("normal"), do: "normal"
  defp normalize_admin_queue_filter("pending"), do: "pending"
  defp normalize_admin_queue_filter("flagged"), do: "flagged"
  defp normalize_admin_queue_filter(_filter), do: "all"

  defp admin_signal_filter_options do
    [
      {"all", "Все сигналы"},
      {"blocked_keyword", "Запрещённое"},
      {"direct_contact", "Вне платформы"},
      {"external_link", "Ссылки"},
      {"spam_formatting", "Спам"},
      {"shouting", "Капс"}
    ]
  end

  defp normalize_admin_signal_filter(signal)
       when signal in [
              "blocked_keyword",
              "direct_contact",
              "external_link",
              "spam_formatting",
              "shouting"
            ],
       do: signal

  defp normalize_admin_signal_filter(_signal), do: "all"

  defp filtered_admin_moderation_queue(queue, "urgent"),
    do: Enum.filter(queue, &(Admin.moderation_priority(&1) == :urgent))

  defp filtered_admin_moderation_queue(queue, "review"),
    do: Enum.filter(queue, &(Admin.moderation_priority(&1) == :review))

  defp filtered_admin_moderation_queue(queue, "normal"),
    do: Enum.filter(queue, &(Admin.moderation_priority(&1) == :normal))

  defp filtered_admin_moderation_queue(queue, "pending"),
    do: Enum.filter(queue, &(&1.status == :pending_moderation))

  defp filtered_admin_moderation_queue(queue, "flagged"),
    do: Enum.filter(queue, &(&1.status == :flagged))

  defp filtered_admin_moderation_queue(queue, _filter), do: queue

  defp filtered_admin_moderation_queue(queue, queue_filter, "all") do
    filtered_admin_moderation_queue(queue, queue_filter)
  end

  defp filtered_admin_moderation_queue(queue, queue_filter, signal_filter) do
    queue
    |> filtered_admin_moderation_queue(queue_filter)
    |> filtered_admin_moderation_queue_by_signal(signal_filter)
  end

  defp admin_queue_count(queue, queue_filter, signal_filter),
    do: queue |> filtered_admin_moderation_queue(queue_filter, signal_filter) |> length()

  defp admin_priority_count(queue, signal_filter, priority) do
    queue
    |> filtered_admin_moderation_queue_by_signal(signal_filter)
    |> Enum.count(&(Admin.moderation_priority(&1) == priority))
  end

  defp filtered_admin_moderation_queue_by_signal(queue, "all"), do: queue

  defp filtered_admin_moderation_queue_by_signal(queue, signal_filter) do
    Enum.filter(queue, &listing_matches_admin_signal?(&1, signal_filter))
  end

  defp listing_matches_admin_signal?(listing, signal_filter) do
    signal_filter in admin_listing_signal_codes(listing)
  end

  defp admin_priority_card_classes(current_filter, target_filter) do
    [
      "rounded-[20px] border px-4 py-3 transition",
      current_filter == target_filter &&
        "border-transparent bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
      current_filter != target_filter && "border-border bg-elevated"
    ]
  end

  defp admin_listing_appeal_only?(listing) do
    listing.status == :removed and (listing.open_appeal_count || 0) > 0
  end

  defp admin_listing_priority_copy(listing) do
    case Admin.moderation_priority(listing) do
      :urgent -> "Срочный разбор"
      :review -> "Проверить скоро"
      :normal -> "Обычный поток"
    end
  end

  defp admin_listing_moderation_notes(%{moderation_result: moderation_result})
       when is_map(moderation_result) do
    moderation_result
    |> Map.get("signals", [])
    |> Enum.map(fn
      %{"label" => label, "detail" => detail} when is_binary(label) and is_binary(detail) ->
        "#{label}: #{detail}"

      %{label: label, detail: detail} when is_binary(label) and is_binary(detail) ->
        "#{label}: #{detail}"

      %{"label" => label} when is_binary(label) ->
        label

      %{label: label} when is_binary(label) ->
        label

      _ ->
        nil
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp admin_listing_moderation_notes(_listing), do: []

  defp admin_listing_signal_labels(listing) do
    listing
    |> admin_listing_signals()
    |> Enum.map(fn
      %{"label" => label} when is_binary(label) -> label
      %{label: label} when is_binary(label) -> label
      _ -> nil
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(2)
  end

  defp admin_listing_signal_codes(listing) do
    listing
    |> admin_listing_signals()
    |> Enum.map(fn
      %{"code" => code} when is_binary(code) -> code
      %{code: code} when is_atom(code) -> Atom.to_string(code)
      %{code: code} when is_binary(code) -> code
      _ -> nil
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp admin_listing_signals(%{moderation_result: moderation_result})
       when is_map(moderation_result) do
    Map.get(moderation_result, "signals", [])
  end

  defp admin_listing_signals(_listing), do: []

  defp admin_listing_risk_copy(%{moderation_result: moderation_result})
       when is_map(moderation_result) do
    case Map.get(moderation_result, "risk_level") do
      "high" -> "Высокий риск"
      "medium" -> "Средний риск"
      "low" -> "Низкий риск"
      _ -> "Без оценки"
    end
  end

  defp admin_listing_risk_copy(_listing), do: "Без оценки"

  defp admin_listing_reason_copy(%{moderation_result: moderation_result})
       when is_map(moderation_result) do
    case Map.get(moderation_result, "reasons", []) do
      [first | _rest] when is_binary(first) -> first
      _ -> "Сигналы собраны из автоматической проверки."
    end
  end

  defp admin_listing_reason_copy(_listing), do: "Сигналы собраны из автоматической проверки."

  defp admin_audit_label("admin_listing_approved"), do: "Лот одобрен"
  defp admin_audit_label("admin_listing_flagged"), do: "Лот помечен"
  defp admin_audit_label("admin_listing_removed"), do: "Лот снят"
  defp admin_audit_label("admin_user_banned"), do: "Пользователь заблокирован"
  defp admin_audit_label("admin_report_resolved"), do: "Жалоба закрыта"
  defp admin_audit_label("admin_report_dismissed"), do: "Жалоба отклонена"
  defp admin_audit_label("admin_appeal_approved"), do: "Апелляция одобрена"
  defp admin_audit_label("admin_appeal_rejected"), do: "Апелляция отклонена"
  defp admin_audit_label(_event_type), do: "Админ-действие"

  defp admin_audit_details(%{event_type: event_type, properties: properties})
       when is_map(properties) do
    listing_id = Map.get(properties, "listing_id")
    report_id = Map.get(properties, "report_id")
    appeal_id = Map.get(properties, "appeal_id")
    subject_user_id = Map.get(properties, "subject_user_id")

    details =
      case event_type do
        "admin_listing_approved" -> "Лот #{listing_id} переведён в активные."
        "admin_listing_flagged" -> "Лот #{listing_id} отправлен на ручную проверку."
        "admin_listing_removed" -> "Лот #{listing_id} снят с публикации."
        "admin_user_banned" -> "Аккаунт #{subject_user_id} заблокирован."
        "admin_report_resolved" -> "Жалоба #{report_id} по лоту #{listing_id} закрыта."
        "admin_report_dismissed" -> "Жалоба #{report_id} по лоту #{listing_id} отклонена."
        "admin_appeal_approved" -> "Апелляция #{appeal_id} вернула лот #{listing_id} в ленту."
        "admin_appeal_rejected" -> "Апелляция #{appeal_id} по лоту #{listing_id} отклонена."
        _ -> "Событие зафиксировано в журнале админки."
      end

    String.replace(details, "nil", "—")
  end

  defp admin_audit_details(_event), do: "Событие зафиксировано в журнале админки."

  defp notification_action_copy(%{type: :deal_pending_confirmation}, _current_user),
    do: "Подтвердите сделку в чате."

  defp notification_action_copy(%{type: :deal_reminder}, _current_user),
    do: "Подтвердите сделку до автозакрытия."

  defp notification_action_copy(%{type: :deal_rating_requested}, _current_user),
    do: "Откройте чат и оцените продавца."

  defp notification_action_copy(_notification, _current_user), do: nil

  defp action_required_notification_summary_copy(notifications, current_user) do
    case action_required_notification_count(notifications, current_user) do
      0 -> nil
      count -> "Нужен ваш шаг: #{count}"
    end
  end

  defp action_required_notification_count(notifications, current_user)
       when is_list(notifications) do
    notifications
    |> Enum.count(&(not is_nil(notification_action_copy(&1, current_user))))
  end

  defp action_required_notification_count(_notifications, _current_user), do: 0

  defp action_required_notifications(notifications, current_user) when is_list(notifications) do
    Enum.filter(notifications, &(not is_nil(notification_action_copy(&1, current_user))))
  end

  defp action_required_notifications(_notifications, _current_user), do: []

  defp notification_backlog(notifications, current_user) when is_list(notifications) do
    Enum.reject(notifications, &(not is_nil(notification_action_copy(&1, current_user))))
  end

  defp notification_backlog(_notifications, _current_user), do: []

  defp notification_path(%{data: %{"path" => path}}) when is_binary(path), do: path
  defp notification_path(_notification), do: nil

  defp notification_state_copy(%{read_at: nil}), do: "Непрочитано"
  defp notification_state_copy(_notification), do: "Прочитано"

  defp notification_timestamp(timestamp), do: chat_timestamp(timestamp)

  defp notification_filter_options do
    [
      {"all", "Все"},
      {"activity", "Активность"},
      {"listings", "Лоты"},
      {"deals", "Сделки"},
      {"discovery", "Поиск"}
    ]
  end

  defp notification_filter_label(filter) do
    notification_filter_options()
    |> Enum.find_value("Все", fn {value, label} ->
      if value == filter, do: label, else: nil
    end)
  end

  defp filtered_notifications(notifications, filter) do
    Enum.filter(notifications, &notification_matches_filter?(&1, filter))
  end

  defp unread_notifications(notifications, filter) do
    notifications
    |> filtered_notifications(filter)
    |> Enum.filter(&is_nil(&1.read_at))
  end

  defp notification_matches_filter?(_notification, "all"), do: true

  defp notification_matches_filter?(notification, "activity"),
    do: notification.type in [:new_interest, :new_message]

  defp notification_matches_filter?(notification, "listings"),
    do:
      notification.type in [
        :listing_approved,
        :listing_flagged,
        :listing_expired,
        :listing_revision_approved,
        :listing_revision_rejected,
        :boost_activated,
        :boost_payment_failed
      ]

  defp notification_matches_filter?(notification, "deals"),
    do:
      notification.type in [
        :deal_pending_confirmation,
        :deal_reminder,
        :deal_confirmed,
        :deal_auto_closed,
        :deal_rating_requested,
        :deal_unverified
      ]

  defp notification_matches_filter?(notification, "discovery"),
    do: notification.type in [:followed_seller_posted, :saved_search_match]

  defp notification_matches_filter?(_notification, _filter), do: true

  defp normalize_notification_filter(filter)
       when filter in ["all", "activity", "listings", "deals", "discovery"],
       do: filter

  defp normalize_notification_filter(_filter), do: "all"

  defp notification_preference_options do
    [
      {"messages", "Сообщения и интерес", "Новые диалоги и входящие сообщения."},
      {"listing_updates", "Статус объявлений", "Одобрение, проверки и истечение карточек."},
      {"deal_updates", "Обновления сделок", "Подтверждение продажи и закрытие сделок."},
      {"saved_searches", "Сохранённые поиски", "Новые совпадения по вашим запросам."},
      {"seller_follows", "Подписки на продавцов",
       "Новые лоты у продавцов, на которых вы подписаны."},
      {"marketing", "Новости Flashi", "Редкие продуктовые анонсы и подборки."}
    ]
  end

  defp notification_preference_enabled?(user, key) do
    Accounts.notification_enabled?(user, key)
  end

  defp enabled_notification_preference_count(user) do
    notification_preference_options()
    |> Enum.count(fn {key, _, _} -> notification_preference_enabled?(user, key) end)
  end

  defp is_nil_or_empty?(value) when value in [nil, ""], do: true
  defp is_nil_or_empty?(value) when is_binary(value), do: String.trim(value) == ""
  defp is_nil_or_empty?(_value), do: false

  defp shareable_listing?(nil), do: false

  defp shareable_listing?(%Listing{status: status}),
    do: status in [:pending_moderation, :active, :expired]

  defp price_input_value(%Listing{price: price}) when is_integer(price), do: div(price, 100)
  defp price_input_value(_listing), do: ""

  defp revision_status_copy(%{status: :pending_moderation}), do: "Ждёт проверки"
  defp revision_status_copy(%{status: :approved}), do: "Одобрено"
  defp revision_status_copy(%{status: :rejected}), do: "Отклонено"
  defp revision_status_copy(_revision), do: "Без статуса"

  defp revision_flash(%{status: :approved}),
    do: {:info, "Изменения прошли автопроверку и уже применены."}

  defp revision_flash(%{status: :rejected}),
    do: {:error, "Ревизия сохранена, но отклонена модерацией."}

  defp revision_flash(_revision),
    do: {:info, "Ревизия отправлена на повторную модерацию."}

  defp share_flash_message("copy_link"), do: "Ссылка готова. Событие шаринга записано."
  defp share_flash_message("telegram"), do: "Подготовили переход для Telegram и записали событие."
  defp share_flash_message("system"), do: "Системный шаринг отмечен в аналитике."
  defp share_flash_message(_target), do: "Шаринг отмечен в аналитике."
end
