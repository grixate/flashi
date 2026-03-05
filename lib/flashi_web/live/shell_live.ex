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
       theme: socket.assigns[:theme] || "light"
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

  def handle_event("send_quick_reply", %{"body" => body}, socket) do
    handle_event("send_message", %{"message" => %{"body" => body}}, socket)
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
        <header id="feed-menu-bar" class="mb-2 flex items-center gap-3">
          <.link
            navigate={~p"/search"}
            class="flex size-[50px] shrink-0 items-center justify-center rounded-full border border-[#dadadc] bg-[#f8f8f8]"
          >
            <svg viewBox="0 0 24 24" fill="currentColor" class="h-6 w-6 text-[#66666a]" aria-hidden="true">
              <path fill-rule="evenodd" d="M11.54 22.351l.07.04.028.016a.76.76 0 00.723 0l.028-.015.071-.041a16.975 16.975 0 001.144-.742 19.58 19.58 0 002.683-2.282c1.944-2.003 3.5-4.697 3.5-8.124a8.25 8.25 0 10-16.5 0c0 3.427 1.556 6.121 3.5 8.124a19.58 19.58 0 002.683 2.282 16.975 16.975 0 001.145.742zM12 13.5a3 3 0 100-6 3 3 0 000 6z" clip-rule="evenodd" />
            </svg>
          </.link>
          <.link
            navigate={~p"/search"}
            class="flex flex-1 items-center gap-3 rounded-[50px] border border-[#dadadc] bg-[#f8f8f8] px-4 py-3"
          >
            <span class="flex-1 text-[16px] text-[#191b1e]">Стул деревянный</span>
            <span class="rounded-full bg-[#fe5145]/25 px-3 py-1.5 text-[16px] font-semibold text-[#fe5145]">
              <%= length(@feed_cards) %>
            </span>
          </.link>
        </header>
      <% end %>

      <main class="flex-1 py-2">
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
            <div id="feed-preview" phx-hook="FeedSwipe" class="relative">
              <article
                :for={card <- @feed_cards}
                class="relative mb-4 overflow-hidden rounded-[50px] card-shadow"
                style={"min-height: 65vh"}
              >
                <%!-- Background image --%>
                <img
                  src={card.image_url}
                  alt={card.title}
                  class="absolute inset-0 h-full w-full object-cover"
                  loading="lazy"
                />
                <%!-- Top scrim overlay: title + condition --%>
                <div class="scrim-top absolute inset-x-0 top-0 z-10 p-6 pb-16">
                  <div class="flex items-start justify-between gap-3">
                    <div class="max-w-[80%]">
                      <h2 class="text-2xl font-semibold text-white drop-shadow-lg">
                        <%= card.title %>
                      </h2>
                      <p class="mt-1 text-[17px] italic text-white/80">
                        <%= card.condition %>
                      </p>
                    </div>
                    <button
                      type="button"
                      class="flex size-10 items-center justify-center rounded-full bg-black/30 text-white backdrop-blur-sm"
                    >
                      ⋯
                    </button>
                  </div>
                </div>
                <%!-- Bottom scrim overlay: price + location + timer + seller + flash button --%>
                <div class="scrim-bottom absolute inset-x-0 bottom-0 z-10 p-6 pt-20">
                  <div class="flex items-end justify-between gap-3">
                    <div>
                      <p class="text-[28px] font-bold text-white drop-shadow-lg">
                        <%= card.price %>
                      </p>
                      <div class="mt-1 flex items-center gap-1.5">
                        <svg viewBox="0 0 24 24" fill="currentColor" class="h-5 w-5 shrink-0 text-white/70" aria-hidden="true">
                          <path fill-rule="evenodd" d="M11.54 22.351l.07.04.028.016a.76.76 0 00.723 0l.028-.015.071-.041a16.975 16.975 0 001.144-.742 19.58 19.58 0 002.683-2.282c1.944-2.003 3.5-4.697 3.5-8.124a8.25 8.25 0 10-16.5 0c0 3.427 1.556 6.121 3.5 8.124a19.58 19.58 0 002.683 2.282 16.975 16.975 0 001.145.742zM12 13.5a3 3 0 100-6 3 3 0 000 6z" clip-rule="evenodd" />
                        </svg>
                        <p class="text-[20px] text-white/90"><%= card.location %></p>
                      </div>
                      <div class="mt-3 inline-flex items-center gap-1.5 rounded-full bg-white/12 px-3 py-1.5">
                        <svg viewBox="0 0 24 24" fill="currentColor" class="h-4 w-4 shrink-0 text-[#CB2D3E]" aria-hidden="true">
                          <path fill-rule="evenodd" d="M12 2.25c-5.385 0-9.75 4.365-9.75 9.75s4.365 9.75 9.75 9.75 9.75-4.365 9.75-9.75S17.385 2.25 12 2.25zM12.75 6a.75.75 0 00-1.5 0v6c0 .414.336.75.75.75h4.5a.75.75 0 000-1.5h-3.75V6z" clip-rule="evenodd" />
                        </svg>
                        <span class="firewatch-text text-[16px] font-medium"><%= card.timer %></span>
                      </div>
                    </div>
                    <div class="flex flex-col items-center gap-3">
                      <%!-- Seller avatar 65px with rating badge --%>
                      <div class="relative">
                        <div class="flex size-[65px] items-center justify-center rounded-full border-2 border-accentWarm bg-black/40 text-base font-semibold text-white backdrop-blur-sm">
                          <%= card.seller_initials %>
                        </div>
                        <div
                          :if={card.seller_rating}
                          class="absolute -bottom-2 left-1/2 -translate-x-1/2 whitespace-nowrap rounded-full bg-[#f8f8f8]/75 px-2 py-0.5 text-[12px] font-semibold text-[#2e3237] shadow"
                        >
                          <%= :erlang.float_to_binary(card.seller_rating / 1, decimals: 1) %>
                        </div>
                      </div>
                      <%!-- Flash interest button --%>
                      <button
                        type="button"
                        class="flash-glow flex size-[65px] items-center justify-center rounded-full bg-gradient-to-br from-sunriseFrom to-sunriseTo"
                        phx-click="flash_interest"
                        phx-value-listing_id={card.id}
                        disabled={!@current_user}
                      >
                        <svg viewBox="0 0 24 24" fill="currentColor" class="h-8 w-8 text-white" aria-hidden="true">
                          <path fill-rule="evenodd" d="M14.615 1.595a.75.75 0 01.359.852L12.982 9.75h7.268a.75.75 0 01.548 1.262l-10.5 11.25a.75.75 0 01-1.272-.71l1.992-7.302H3.818a.75.75 0 01-.548-1.262l10.5-11.25a.75.75 0 01.845-.143z" clip-rule="evenodd" />
                        </svg>
                      </button>
                    </div>
                  </div>
                </div>
                <%!-- Card tap target (navigates to detail) --%>
                <.link
                  navigate={~p"/listings/#{card.id}"}
                  class="absolute inset-0 z-[5]"
                  aria-label={"Открыть #{card.title}"}
                ><span class="sr-only">Открыть</span></.link>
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

          <%= if @chat_rows == [] do %>
            <div class="rounded-[24px] border border-border bg-surface p-5 text-center text-sm text-secondary">
              Пока нет диалогов. Откройте объявление и нажмите ⚡
            </div>
          <% else %>
            <div id="chat-list" class="space-y-2">
              <.chat_summary :for={row <- @chat_rows} row={row} />
            </div>
          <% end %>
        </section>

        <section :if={@live_action == :chat_thread and @conversation} class="flex flex-col">
          <%!-- Minimal header: back button + name + status --%>
          <div id="chat-thread-bar" class="flex items-center gap-3 py-2">
            <.link
              navigate={~p"/chats"}
              class="flex size-[50px] shrink-0 items-center justify-center rounded-[50px] bg-[#f8f8f8]"
            >
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" class="h-5 w-5 text-[#191b1e]" aria-hidden="true">
                <path stroke-linecap="round" stroke-linejoin="round" d="M10.5 19.5L3 12m0 0l7.5-7.5M3 12h18" />
              </svg>
            </.link>

            <div class="min-w-0 flex-1">
              <p class="truncate text-[16px] font-semibold text-black">
                <%= @conversation_counterpart %>
              </p>
              <p class="text-[16px] italic text-[#66666a]">
                <%= @conversation_title %>
              </p>
            </div>
          </div>

          <%!-- Deal actions (collapsed, only shown when relevant) --%>
          <div
            :if={@conversation_deal || can_mark_deal_sold?(@conversation, @conversation_deal, @current_user)}
            class="mb-3 flex flex-wrap gap-2"
          >
            <button
              :if={can_mark_deal_sold?(@conversation, @conversation_deal, @current_user)}
              type="button"
              phx-click="mark_listing_sold"
              class="sunrise-button px-4 py-2 text-xs"
            >
              Отметить как продано
            </button>
            <button
              :if={can_confirm_deal?(@conversation_deal, @current_user)}
              type="button"
              phx-click="confirm_deal"
              class="sunrise-button px-4 py-2 text-xs"
            >
              Подтвердить сделку
            </button>
            <button
              :if={can_finalize_unverified_deal?(@conversation_deal, @current_user)}
              type="button"
              phx-click="finalize_unverified_deal"
              class="rounded-full border border-border px-4 py-2 text-xs text-secondary"
            >
              Закрыть без подтверждения
            </button>
            <button
              :if={can_send_deal_reminder?(@conversation_deal, @current_user)}
              type="button"
              phx-click="send_deal_reminder"
              class="rounded-full border border-border px-4 py-2 text-xs text-secondary"
            >
              Напомнить
            </button>
            <span
              :if={@conversation_deal}
              class="rounded-full border border-border px-3 py-2 text-xs text-muted"
            >
              <%= deal_status_copy(@conversation_deal.status) %>
            </span>
          </div>

          <%!-- Rating form (only when applicable) --%>
          <div
            :if={can_rate_seller?(@conversation_deal, @current_user)}
            class="mb-3 rounded-[20px] border border-border bg-surface p-4"
          >
            <.form
              for={@deal_review_form}
              phx-submit="submit_deal_review"
              class="space-y-3"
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
              <button type="submit" class="sunrise-button w-full px-4 py-2 text-sm">
                Сохранить оценку
              </button>
            </.form>
          </div>

          <%!-- Messages --%>
          <div id="chat-messages" class="flex-1 space-y-3 py-3">
            <%= if @messages == [] do %>
              <p class="py-8 text-center text-sm text-muted">
                Напишите первое сообщение ✨
              </p>
            <% else %>
              <.message_bubble
                :for={message <- @messages}
                message={message}
                current_user={@current_user}
              />
            <% end %>
          </div>

          <%!-- Quick reply chips --%>
          <div :if={@messages == []} class="flex gap-3 pb-3">
            <button
              type="button"
              phx-click="send_quick_reply"
              phx-value-body="Здравствуйте!"
              class="rounded-[25px] bg-[#d9d9d9] px-4 py-2 text-[16px] text-black"
            >
              Здравствуйте!
            </button>
            <button
              type="button"
              phx-click="send_quick_reply"
              phx-value-body="Договорились"
              class="rounded-[25px] bg-[#d9d9d9] px-4 py-2 text-[16px] text-black"
            >
              Договорились
            </button>
          </div>

          <%!-- Input bar --%>
          <.form
            for={@message_form}
            phx-change="validate_message"
            phx-submit="send_message"
            class="flex items-end gap-2"
          >
            <div class="flex-1">
              <textarea
                id={@message_form[:body].id}
                name={@message_form[:body].name}
                placeholder="Сообщение..."
                rows="1"
                class="w-full resize-none rounded-full border border-[#dadadc] bg-[#f8f8f8] px-4 py-3 text-[16px] text-[#191b1e] placeholder:text-[#66666a] focus:border-sunriseFrom focus:ring-0"
                phx-debounce="300"
              ><%= Phoenix.HTML.Form.normalize_value("textarea", @message_form[:body].value) %></textarea>
            </div>
            <button
              type="submit"
              class="flex size-[49px] shrink-0 items-center justify-center rounded-full bg-[#191b1e] transition hover:opacity-85"
            >
              <svg viewBox="0 0 24 24" fill="none" stroke="white" stroke-width="2" class="h-5 w-5 -rotate-45" aria-hidden="true">
                <path stroke-linecap="round" stroke-linejoin="round" d="M6 12L3.269 3.126A59.768 59.768 0 0121.485 12 59.77 59.77 0 013.27 20.876L5.999 12zm0 0h7.5" />
              </svg>
            </button>
          </.form>
        </section>

        <section :if={@live_action == :chat_thread and is_nil(@conversation)} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5 text-sm text-secondary">
            Диалог не найден или недоступен.
          </div>
        </section>

        <section :if={@live_action == :profile} class="space-y-5">
          <%!-- Avatar + name --%>
          <div class="pt-4">
            <.profile_identity_badge user={@current_user} count={@current_user.deal_count || 0} />
          </div>

          <%!-- Action cards row --%>
          <div class="grid grid-cols-[1.4fr_1fr_1fr] gap-3">
            <.profile_action_tile
              title="QR Сделка"
              subtitle="Быстрый доступ"
              href="#profile-deals"
              icon="hero-qr-code-solid"
              emphasized
            />
            <.profile_action_tile
              title="Профиль"
              subtitle="Изменить"
              navigate={~p"/settings"}
              icon="hero-pencil-solid"
            />
            <.profile_action_tile
              title="Настройки"
              subtitle="Уведомления"
              navigate={~p"/settings"}
              icon="hero-cog-6-tooth-solid"
            />
          </div>

          <%!-- Separator --%>
          <div class="border-t border-[#dadadc]" />

          <%!-- Deals section --%>
          <div id="profile-deals">
            <div class="flex items-center justify-between px-1 pb-3">
              <h2 class="text-[24px] font-bold text-black">Сделки</h2>
              <span class="text-[18px] font-bold text-[#66666a]"><%= length(@profile_deals) %></span>
            </div>
            <%= if @profile_deals == [] do %>
              <div class="rounded-[24px] border border-border bg-surface p-5 text-center text-sm text-secondary">
                Сделки появятся после продажи
              </div>
            <% else %>
              <div class="space-y-2">
                <.profile_deal_row
                  :for={deal <- @profile_action_deals ++ @profile_completed_deals}
                  deal={deal}
                  current_user={@current_user}
                />
              </div>
            <% end %>
          </div>

          <%!-- Listings section --%>
          <div>
            <div class="flex items-center justify-between px-1 pb-3">
              <h2 class="text-lg font-semibold text-primary">Объявления</h2>
              <.link
                navigate={~p"/listings/new"}
                class="rounded-full border border-border px-3 py-1.5 text-xs text-secondary"
              >
                + Новое
              </.link>
            </div>
            <%= if @profile_listings == [] do %>
              <div class="rounded-[24px] border border-border bg-surface p-5 text-center text-sm text-secondary">
                Нет объявлений
              </div>
            <% else %>
              <div class="space-y-2">
                <.listing_summary :for={listing <- @profile_listings} listing={listing} />
              </div>
            <% end %>
          </div>

          <%!-- Reviews section --%>
          <div :if={@profile_reviews != []}>
            <div class="flex items-center justify-between px-1 pb-3">
              <h2 class="text-lg font-semibold text-primary">Отзывы</h2>
              <span class="text-xs text-muted"><%= length(@profile_reviews) %></span>
            </div>
            <div class="space-y-2">
              <.review_card :for={review <- @profile_reviews} review={review} />
            </div>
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

      <nav class="sticky bottom-4 z-40 mx-auto w-full max-w-[375px]">
        <div class="grid grid-cols-4 rounded-[25px] border border-[#dadadc] bg-[#f8f8f8] px-4 py-3 shadow-[0px_10px_35px_0px_rgba(131,131,131,0.25)]">
          <.nav_icon active={@live_action == :feed} navigate={~p"/"} icon={:feed} />
          <.nav_icon
            active={@live_action in [:chats, :chat_thread, :notifications]}
            navigate={if(@current_user, do: ~p"/chats", else: ~p"/login")}
            icon={:chats}
          />
          <.nav_icon
            active={@live_action in [:profile, :settings, :user]}
            navigate={if(@current_user, do: ~p"/profile", else: ~p"/login")}
            icon={:profile}
          />
          <.nav_icon
            active={@live_action == :create_listing}
            navigate={if(@current_user, do: ~p"/listings/new", else: ~p"/login")}
            icon={:create}
          />
        </div>
      </nav>
    </div>
    """
  end

  attr :active, :boolean, required: true
  attr :icon, :atom, required: true
  attr :navigate, :string, required: true

  defp nav_icon(assigns) do
    ~H"""
    <.link navigate={@navigate} class="flex items-center justify-center py-2 transition">
      <svg
        viewBox="0 0 24 24"
        fill="currentColor"
        class={"h-6 w-6 #{if @active, do: "text-sunriseFrom", else: "text-[#66666a]"}"}
        aria-hidden="true"
      >
        <%= if @icon == :feed do %>
          <path fill-rule="evenodd" d="M9 4.5a.75.75 0 01.721.544l.813 2.846a3.75 3.75 0 002.576 2.576l2.846.813a.75.75 0 010 1.442l-2.846.813a3.75 3.75 0 00-2.576 2.576l-.813 2.846a.75.75 0 01-1.442 0l-.813-2.846a3.75 3.75 0 00-2.576-2.576l-2.846-.813a.75.75 0 010-1.442l2.846-.813A3.75 3.75 0 007.466 7.89l.813-2.846A.75.75 0 019 4.5zM18 1.5a.75.75 0 01.728.568l.258 1.036c.236.94.97 1.674 1.91 1.91l1.036.258a.75.75 0 010 1.456l-1.036.258c-.94.236-1.674.97-1.91 1.91l-.258 1.036a.75.75 0 01-1.456 0l-.258-1.036a2.625 2.625 0 00-1.91-1.91l-1.036-.258a.75.75 0 010-1.456l1.036-.258a2.625 2.625 0 001.91-1.91l.258-1.036A.75.75 0 0118 1.5zM16.5 15a.75.75 0 01.712.513l.394 1.183c.15.447.5.799.948.948l1.183.395a.75.75 0 010 1.422l-1.183.395c-.447.15-.799.5-.948.948l-.395 1.183a.75.75 0 01-1.422 0l-.395-1.183a1.5 1.5 0 00-.948-.948l-1.183-.395a.75.75 0 010-1.422l1.183-.395c.447-.15.799-.5.948-.948l.395-1.183A.75.75 0 0116.5 15z" clip-rule="evenodd" />
        <% end %>
        <%= if @icon == :chats do %>
          <path fill-rule="evenodd" d="M14.615 1.595a.75.75 0 01.359.852L12.982 9.75h7.268a.75.75 0 01.548 1.262l-10.5 11.25a.75.75 0 01-1.272-.71l1.992-7.302H3.818a.75.75 0 01-.548-1.262l10.5-11.25a.75.75 0 01.845-.143z" clip-rule="evenodd" />
        <% end %>
        <%= if @icon == :profile do %>
          <path fill-rule="evenodd" d="M7.5 6a4.5 4.5 0 119 0 4.5 4.5 0 01-9 0zM3.751 20.105a8.25 8.25 0 0116.498 0 .75.75 0 01-.437.695A18.683 18.683 0 0112 22.5c-2.786 0-5.433-.608-7.812-1.7a.75.75 0 01-.437-.695z" clip-rule="evenodd" />
        <% end %>
        <%= if @icon == :create do %>
          <path fill-rule="evenodd" d="M12 2.25c-5.385 0-9.75 4.365-9.75 9.75s4.365 9.75 9.75 9.75 9.75-4.365 9.75-9.75S17.385 2.25 12 2.25zM12.75 9a.75.75 0 00-1.5 0v2.25H9a.75.75 0 000 1.5h2.25V15a.75.75 0 001.5 0v-2.25H15a.75.75 0 000-1.5h-2.25V9z" clip-rule="evenodd" />
        <% end %>
      </svg>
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
      class="flex items-center gap-3 rounded-[25px] border border-[#dadadc] bg-[#f8f8f8] p-3 transition"
    >
      <div class="size-[73px] shrink-0 overflow-hidden rounded-[12px] bg-elevated">
        <img
          src={@row.listing_image_url}
          alt={@row.listing_title}
          class="h-full w-full object-cover"
          loading="lazy"
        />
      </div>

      <div class="min-w-0 flex-1">
        <p class="truncate text-[18px] font-bold text-black"><%= @row.listing_title %></p>
        <p class="mt-0.5 line-clamp-2 text-[16px] leading-snug text-black">
          <%= @row.preview %>
        </p>
        <p class="mt-0.5 text-[16px] italic text-[#66666a]"><%= @row.timestamp %></p>
      </div>

      <div :if={@row.unread_count > 0} class="relative shrink-0">
        <div class="flex size-7 items-center justify-center rounded-full bg-[#fe5145]">
          <span class="text-[12px] font-semibold text-white"><%= @row.unread_count %></span>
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
      <div class="max-w-[80%]">
        <div class={[
          "rounded-[20px] px-4 py-3",
          @message.sender_id == @current_user.id && "bg-chatSent text-primary",
          @message.sender_id != @current_user.id && "bg-elevated text-primary"
        ]}>
          <p class="text-sm leading-relaxed whitespace-pre-line"><%= @message.body %></p>
        </div>
        <p class={[
          "mt-1 px-2 text-[11px]",
          @message.sender_id == @current_user.id && "text-right text-muted",
          @message.sender_id != @current_user.id && "text-muted"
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
      <div class="relative flex flex-col items-center pb-5">
        <div class="flex size-[128px] items-center justify-center rounded-full border-[3px] border-accentWarm bg-gradient-to-br from-sunriseFrom/10 to-sunriseTo/10 text-4xl font-semibold text-[#191b1e]">
          <%= profile_initials(@user) %>
        </div>
        <div class="absolute bottom-0 flex h-[37px] w-[62px] items-center justify-center rounded-full bg-[rgba(248,248,248,0.75)] shadow-[0px_10px_35px_0px_rgba(131,131,131,0.25)]">
          <span class="text-[16px] font-bold text-[#2e3237]"><%= @count %></span>
        </div>
      </div>

      <h2 class="text-[24px] font-bold text-black">
        <%= @user.display_name || @user.email || "Профиль" %>
      </h2>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :href, :string, default: nil
  attr :navigate, :string, default: nil
  attr :icon, :string, default: nil
  attr :emphasized, :boolean, default: false

  defp profile_action_tile(assigns) do
    ~H"""
    <%= if @navigate do %>
      <.link
        navigate={@navigate}
        class={[
          "flex flex-col items-center justify-center rounded-[25px] px-3 py-5 text-center transition shadow-[0px_10px_35px_0px_rgba(131,131,131,0.25)]",
          @emphasized && "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
          !@emphasized && "bg-[#f8f8f8] text-[#191b1e]"
        ]}
      >
        <.profile_tile_icon icon={@icon} emphasized={@emphasized} />
        <span class={["block text-[16px] font-bold", @emphasized && "text-white", !@emphasized && "text-[#191b1e]"]}>
          <%= @title %>
        </span>
      </.link>
    <% else %>
      <a
        href={@href || "#"}
        class={[
          "flex flex-col items-center justify-center rounded-[25px] px-3 py-5 text-center transition shadow-[0px_10px_35px_0px_rgba(131,131,131,0.25)]",
          @emphasized && "bg-gradient-to-r from-sunriseFrom to-sunriseTo text-white",
          !@emphasized && "bg-[#f8f8f8] text-[#191b1e]"
        ]}
      >
        <.profile_tile_icon icon={@icon} emphasized={@emphasized} />
        <span class={["block text-[16px] font-bold", @emphasized && "text-white", !@emphasized && "text-[#191b1e]"]}>
          <%= @title %>
        </span>
      </a>
    <% end %>
    """
  end

  attr :icon, :string, default: nil
  attr :emphasized, :boolean, default: false

  defp profile_tile_icon(%{icon: nil} = assigns), do: ~H""
  defp profile_tile_icon(assigns) do
    ~H"""
    <div class="mb-2">
      <%= if @icon == "hero-qr-code-solid" do %>
        <svg viewBox="0 0 24 24" fill="currentColor" class={"h-[33px] w-[33px] #{if @emphasized, do: "text-white", else: "text-[#66666a]"}"} aria-hidden="true">
          <path fill-rule="evenodd" d="M3 4.875C3 3.839 3.84 3 4.875 3h4.5C10.41 3 11.25 3.84 11.25 4.875v4.5c0 1.036-.84 1.875-1.875 1.875h-4.5A1.875 1.875 0 013 9.375v-4.5zM4.875 4.5a.375.375 0 00-.375.375v4.5c0 .207.168.375.375.375h4.5a.375.375 0 00.375-.375v-4.5a.375.375 0 00-.375-.375h-4.5zm7.5.375C12.375 3.84 13.215 3 14.25 3h4.5C19.785 3 20.625 3.84 20.625 4.875v4.5c0 1.036-.84 1.875-1.875 1.875h-4.5a1.875 1.875 0 01-1.875-1.875v-4.5zm1.875-.375a.375.375 0 00-.375.375v4.5c0 .207.168.375.375.375h4.5a.375.375 0 00.375-.375v-4.5a.375.375 0 00-.375-.375h-4.5zM6 6.75A.75.75 0 016.75 6h.75a.75.75 0 01.75.75v.75a.75.75 0 01-.75.75h-.75A.75.75 0 016 7.5v-.75zm9.75 0A.75.75 0 0116.5 6h.75a.75.75 0 01.75.75v.75a.75.75 0 01-.75.75h-.75a.75.75 0 01-.75-.75v-.75zM3 14.625c0-1.036.84-1.875 1.875-1.875h4.5c1.036 0 1.875.84 1.875 1.875v4.5c0 1.035-.84 1.875-1.875 1.875h-4.5A1.875 1.875 0 013 19.125v-4.5zm1.875-.375a.375.375 0 00-.375.375v4.5c0 .207.168.375.375.375h4.5a.375.375 0 00.375-.375v-4.5a.375.375 0 00-.375-.375h-4.5zm7.5-.375h-.75a.75.75 0 00-.75.75v.75c0 .414.336.75.75.75h.75a.75.75 0 00.75-.75v-.75a.75.75 0 00-.75-.75zm1.5 0h-.75a.75.75 0 00-.75.75v.75c0 .414.336.75.75.75h.75a.75.75 0 00.75-.75v-.75a.75.75 0 00-.75-.75zm-3 3h-.75a.75.75 0 00-.75.75v.75c0 .414.336.75.75.75h.75a.75.75 0 00.75-.75v-.75a.75.75 0 00-.75-.75zm3 0h-.75a.75.75 0 00-.75.75v.75c0 .414.336.75.75.75h.75a.75.75 0 00.75-.75v-.75a.75.75 0 00-.75-.75zm1.5-3h-.75a.75.75 0 00-.75.75v.75c0 .414.336.75.75.75h.75a.75.75 0 00.75-.75v-.75a.75.75 0 00-.75-.75zm1.5 0h-.75a.75.75 0 00-.75.75v.75c0 .414.336.75.75.75h.75a.75.75 0 00.75-.75v-.75a.75.75 0 00-.75-.75zm-3 3h-.75a.75.75 0 00-.75.75v.75c0 .414.336.75.75.75h.75a.75.75 0 00.75-.75v-.75a.75.75 0 00-.75-.75zm3 0h-.75a.75.75 0 00-.75.75v.75c0 .414.336.75.75.75h.75a.75.75 0 00.75-.75v-.75a.75.75 0 00-.75-.75zM6 15.375A.75.75 0 016.75 15h.75a.75.75 0 01.75.75v.75a.75.75 0 01-.75.75h-.75A.75.75 0 016 16.125v-.75z" clip-rule="evenodd" />
        </svg>
      <% end %>
      <%= if @icon == "hero-pencil-solid" do %>
        <svg viewBox="0 0 24 24" fill="currentColor" class={"h-[33px] w-[33px] #{if @emphasized, do: "text-white", else: "text-[#66666a]"}"} aria-hidden="true">
          <path d="M21.731 2.269a2.625 2.625 0 00-3.712 0l-1.157 1.157 3.712 3.712 1.157-1.157a2.625 2.625 0 000-3.712zM19.513 8.199l-3.712-3.712-12.15 12.15a5.25 5.25 0 00-1.32 2.214l-.8 2.685a.75.75 0 00.933.933l2.685-.8a5.25 5.25 0 002.214-1.32L19.513 8.2z" />
        </svg>
      <% end %>
      <%= if @icon == "hero-cog-6-tooth-solid" do %>
        <svg viewBox="0 0 24 24" fill="currentColor" class={"h-[33px] w-[33px] #{if @emphasized, do: "text-white", else: "text-[#66666a]"}"} aria-hidden="true">
          <path fill-rule="evenodd" d="M11.078 2.25c-.917 0-1.699.663-1.85 1.567L9.05 4.889c-.02.12-.115.26-.297.348a7.493 7.493 0 00-.986.57c-.166.115-.334.126-.45.083L6.3 5.508a1.875 1.875 0 00-2.282.819l-.922 1.597a1.875 1.875 0 00.432 2.385l.84.692c.095.078.17.229.154.43a7.598 7.598 0 000 1.139c.015.2-.059.352-.153.43l-.841.692a1.875 1.875 0 00-.432 2.385l.922 1.597a1.875 1.875 0 002.282.818l1.019-.382c.115-.043.283-.031.45.082.312.214.641.405.985.57.182.088.277.228.297.35l.178 1.071c.151.904.933 1.567 1.85 1.567h1.844c.916 0 1.699-.663 1.85-1.567l.178-1.072c.02-.12.114-.26.297-.349.344-.165.673-.356.985-.57.167-.114.335-.125.45-.082l1.02.382a1.875 1.875 0 002.28-.819l.923-1.597a1.875 1.875 0 00-.432-2.385l-.84-.692c-.095-.078-.17-.229-.154-.43a7.614 7.614 0 000-1.139c-.016-.2.059-.352.153-.43l.84-.692c.708-.582.891-1.59.433-2.385l-.922-1.597a1.875 1.875 0 00-2.282-.818l-1.02.382c-.114.043-.282.031-.449-.083a7.49 7.49 0 00-.985-.57c-.183-.087-.277-.227-.297-.348l-.179-1.072a1.875 1.875 0 00-1.85-1.567h-1.843zM12 15.75a3.75 3.75 0 100-7.5 3.75 3.75 0 000 7.5z" clip-rule="evenodd" />
        </svg>
      <% end %>
    </div>
    """
  end

  attr :deal, :any, required: true
  attr :current_user, :any, required: true

  defp profile_deal_row(assigns) do
    counterpart = deal_counterparty(assigns.deal, assigns.current_user)

    assigns =
      assign(assigns,
        counterpart: counterpart,
        counterpart_rating: profile_avatar_badge_copy(counterpart)
      )

    ~H"""
    <div class="rounded-[25px] border border-[#dadadc] bg-[#f8f8f8] p-4 shadow-[0px_10px_35px_0px_rgba(131,131,131,0.25)]">
      <div class="flex items-start gap-[22px]">
        <%!-- Avatar with rating badge --%>
        <div class="relative shrink-0">
          <div class="flex size-[65px] items-center justify-center rounded-full bg-gradient-to-br from-sunriseFrom/15 to-sunriseTo/15 text-lg font-semibold text-[#191b1e]">
            <%= profile_initials(@counterpart) %>
          </div>
          <div
            :if={@counterpart_rating}
            class="absolute -bottom-1 left-1/2 -translate-x-1/2 flex h-[23px] w-[36px] items-center justify-center rounded-full bg-[#66666a]"
          >
            <span class="text-[12px] font-normal text-[#f8f8f8]"><%= @counterpart_rating %></span>
          </div>
        </div>

        <%!-- Content: title + location + date --%>
        <div class="min-w-0 flex-1">
          <p class="text-[16px] font-bold leading-snug text-black"><%= @deal.listing.title %></p>
          <div class="mt-1 flex items-center gap-1">
            <svg viewBox="0 0 24 24" fill="currentColor" class="h-[22px] w-[22px] shrink-0 text-[#191b1e]" aria-hidden="true">
              <path fill-rule="evenodd" d="M11.54 22.351l.07.04.028.016a.76.76 0 00.723 0l.028-.015.071-.041a16.975 16.975 0 001.144-.742 19.58 19.58 0 002.683-2.282c1.944-2.003 3.5-4.697 3.5-8.124a8.25 8.25 0 10-16.5 0c0 3.427 1.556 6.121 3.5 8.124a19.58 19.58 0 002.683 2.282 16.975 16.975 0 001.145.742zM12 13.5a3 3 0 100-6 3 3 0 000 6z" clip-rule="evenodd" />
            </svg>
            <p class="text-[12px] text-black"><%= Catalog.location_label(@deal.listing) %></p>
          </div>
          <p class="mt-1 text-[12px] text-[#66666a]"><%= deal_timing_copy(@deal) %></p>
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

      category_slug =
        if Ecto.assoc_loaded?(conversation.listing.category) && conversation.listing.category,
          do: conversation.listing.category.slug,
          else: "other"

      %{
        id: conversation.id,
        counterpart: counterpart.display_name || counterpart.email || "Пользователь",
        listing_title: conversation.listing.title,
        listing_image_url: Catalog.category_placeholder_url(category_slug),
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
