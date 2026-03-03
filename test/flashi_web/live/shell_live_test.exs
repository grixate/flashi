defmodule FlashiWeb.ShellLiveTest do
  use FlashiWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Flashi.Accounts
  alias Flashi.Accounts.User
  alias Flashi.Billing
  alias Flashi.Catalog
  alias Flashi.Catalog.Category
  alias Flashi.Messaging
  alias Flashi.Moderation
  alias Flashi.Notifications
  alias Flashi.Repo
  alias Flashi.Trust
  alias FlashiWeb.UserAuth

  test "authenticated user can submit the listing form", %{conn: conn} do
    user = user_fixture()
    category = category_fixture()
    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

    {:ok, view, _html} = live(conn, ~p"/listings/new")

    listing_html = render(view)

    assert listing_html =~ "Создать объявление"
    assert listing_html =~ "Основная информация"
    assert listing_html =~ "Дополнительный охват"

    form_data = %{
      "category_id" => category.id,
      "title" => "Sony WH-1000XM5",
      "description" => "Полный комплект и отличное состояние",
      "price" => "24900",
      "price_type" => "fixed",
      "condition" => "like_new",
      "city" => "moscow",
      "district" => "Хамовники"
    }

    render_submit(view, "save_listing", %{"listing" => form_data})
    {redirected_path, flash} = assert_redirect(view)
    assert redirected_path =~ ~r|^/listings/.+/pending$|
    assert flash["info"] == "Объявление отправлено на модерацию."
  end

  test "feed page renders persisted active listings", %{conn: conn} do
    user = user_fixture(%{email: "feed@example.com"})
    category = category_fixture()

    {:ok, _listing} =
      Flashi.Catalog.create_listing(user, %{
        "category_id" => category.id,
        "title" => "DJI Osmo Pocket 3",
        "description" => "Камера для контента и поездок",
        "price" => "47500",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    conn = get(conn, ~p"/")

    html = html_response(conn, 200)

    assert html =~ "Категории"
    assert html =~ "Сейчас в ленте"
    assert html =~ "DJI Osmo Pocket 3"
  end

  test "admin can review the moderation queue and block users", %{conn: conn} do
    admin =
      user_fixture(%{email: "admin-live@example.com", display_name: "Admin Live", role: :admin})

    seller = user_fixture(%{email: "admin-seller@example.com", display_name: "Admin Seller"})

    reporter =
      user_fixture(%{email: "admin-reporter@example.com", display_name: "Admin Reporter"})

    category = category_fixture()

    pending_listing =
      pending_listing_fixture(seller, category, %{
        title: "Admin Queue Item",
        status: :pending_moderation
      })

    {:ok, flagged_listing_seed} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Flagged Appeal Item",
        "description" => "Пишите в Telegram @unsafeoffer и смотрите https://t.me/unsafeoffer",
        "price" => "1500",
        "price_type" => "fixed",
        "condition" => "used",
        "city" => "moscow"
      })

    flagged_listing = Catalog.get_listing!(flagged_listing_seed.id)

    assert flagged_listing.status == :flagged

    {:ok, blocked_listing_seed} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Пистолет",
        "description" => "Старинный коллекционный предмет",
        "price" => "2500",
        "price_type" => "fixed",
        "condition" => "used",
        "city" => "moscow"
      })

    blocked_listing = Catalog.get_listing!(blocked_listing_seed.id)

    assert blocked_listing.status == :flagged

    removed_listing =
      pending_listing_fixture(seller, category, %{
        title: "Appeal Queue Item",
        status: :removed
      })

    assert {:ok, _report} =
             Moderation.submit_report(reporter, pending_listing, %{
               "reason" => "spam",
               "details" => "Похоже на сомнительный лот"
             })

    assert {:ok, _appeal} =
             Moderation.submit_appeal(seller, flagged_listing, %{
               "reason" => "Это безопасное объявление, прошу вернуть его в ленту."
             })

    assert {:ok, _appeal} =
             Moderation.submit_appeal(seller, removed_listing, %{
               "reason" => "Это безопасное объявление, прошу пересмотреть удаление."
             })

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(admin)

    {:ok, view, html} = live(conn, ~p"/admin")

    assert html =~ "Панели админки"
    assert html =~ "Ручная модерация"
    assert html =~ "Admin Queue Item"
    assert html =~ "На модерации"
    assert html =~ "Флаги"
    assert html =~ "Срочный разбор"
    assert html =~ "Проверить скоро"
    assert html =~ "Жалобы: 1"
    assert html =~ "Срочные"
    assert html =~ "Обычные"
    assert html_counter_value(html, ~s(id="admin-priority-urgent")) >= 1
    assert html_counter_value(html, ~s(id="admin-priority-review")) >= 1
    assert html_counter_value(html, ~s(id="admin-priority-normal")) >= 0
    assert html_position(html, "Flagged Appeal Item") < html_position(html, "Admin Queue Item")
    refute html =~ "Последние аккаунты"

    {:ok, _flagged_view, flagged_html} = live(conn, ~p"/admin?panel=queue&queue=flagged")
    assert flagged_html =~ "Flagged Appeal Item"
    assert flagged_html =~ "Автосигналы"
    assert flagged_html =~ "Высокий риск"
    assert flagged_html =~ "Вне платформы"
    assert flagged_html =~ blocked_listing.title
    refute flagged_html =~ "Admin Queue Item"

    {:ok, _urgent_view, urgent_html} = live(conn, ~p"/admin?panel=queue&queue=urgent")
    assert urgent_html =~ "Flagged Appeal Item"
    assert urgent_html =~ blocked_listing.title
    assert urgent_html =~ "Appeal Queue Item"
    assert urgent_html =~ "Апелляции: 1"
    assert urgent_html =~ "Открыть апелляции"
    refute urgent_html =~ "Admin Queue Item"

    {:ok, _review_view, review_html} = live(conn, ~p"/admin?panel=queue&queue=review")
    assert review_html =~ "Admin Queue Item"
    refute review_html =~ "Flagged Appeal Item"

    {:ok, _signal_view, signal_html} =
      live(conn, ~p"/admin?panel=queue&queue=flagged&signal=direct_contact")

    assert signal_html =~ "Flagged Appeal Item"
    assert signal_html =~ "Вне платформы"
    refute signal_html =~ blocked_listing.title

    {:ok, _reports_view, reports_html} = live(conn, ~p"/admin?panel=reports")
    assert reports_html =~ "Открытые репорты"

    {:ok, _users_view, users_html} = live(conn, ~p"/admin?panel=users")
    assert users_html =~ "Последние аккаунты"

    render_click(view, "admin_approve_listing", %{"listing_id" => pending_listing.id})
    assert Catalog.get_listing!(pending_listing.id).status == :active

    [report] = Moderation.open_reports()
    render_click(view, "admin_resolve_report", %{"report_id" => report.id})
    assert Moderation.open_reports() == []

    appeal =
      Moderation.open_appeals()
      |> Enum.find(&(&1.listing_id == flagged_listing.id))

    assert appeal
    render_click(view, "admin_approve_appeal", %{"appeal_id" => appeal.id})
    assert Catalog.get_listing!(flagged_listing.id).status == :active

    render_click(view, "admin_ban_user", %{"user_id" => seller.id})
    assert Accounts.get_user(seller.id).banned

    {:ok, _audit_view, audit_html} = live(conn, ~p"/admin?panel=audit")
    assert audit_html =~ "Последние действия"
    assert audit_html =~ "Пользователь заблокирован"
  end

  test "user can report a listing and seller can submit an appeal", %{conn: conn} do
    seller = user_fixture(%{email: "report-seller@example.com", display_name: "Report Seller"})
    buyer = user_fixture(%{email: "report-buyer@example.com", display_name: "Report Buyer"})
    category = category_fixture()

    active_listing =
      pending_listing_fixture(seller, category, %{
        title: "Reported Listing",
        status: :active
      })

    flagged_listing =
      pending_listing_fixture(seller, category, %{
        title: "Appealed Listing",
        status: :flagged
      })

    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)
    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)

    {:ok, report_view, report_html} = live(buyer_conn, ~p"/listings/#{active_listing.id}")
    assert report_html =~ "Пожаловаться на лот"

    render_submit(report_view, "submit_report", %{
      "report" => %{
        "reason" => "spam",
        "details" => "Похоже на спам"
      }
    })

    assert length(Moderation.open_reports()) == 1

    {:ok, appeal_view, appeal_html} =
      live(seller_conn, ~p"/listings/#{flagged_listing.id}/pending")

    assert appeal_html =~ "Апелляция"

    render_submit(appeal_view, "submit_appeal", %{
      "appeal" => %{
        "reason" => "Это обычная карточка товара, её нужно вернуть в ленту."
      }
    })

    assert length(Moderation.open_appeals()) == 1
  end

  test "buyer can open a chat from an active listing", %{conn: conn} do
    seller = user_fixture(%{email: "seller-live-chat@example.com", display_name: "Seller Live"})
    buyer = user_fixture(%{email: "buyer-live-chat@example.com", display_name: "Buyer Live"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "PlayStation 5 Slim",
        "description" => "С двумя геймпадами и коробкой",
        "price" => "45000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, view, html} = live(conn, ~p"/listings/#{listing.id}")

    assert html =~ "Активность лота"
    assert html =~ "О продавце"

    render_click(view, "flash_interest", %{"listing_id" => listing.id})

    redirected_path =
      case assert_redirect(view) do
        {path, _flash} -> path
        path -> path
      end

    assert redirected_path =~ ~r|^/chats/.+$|

    {:ok, _chat_view, html} = live(conn, redirected_path)

    assert html =~ "PlayStation 5 Slim"
    assert html =~ "Seller Live"
  end

  test "notifications page renders real notification data", %{conn: conn} do
    seller =
      user_fixture(%{email: "seller-notifications-live@example.com", display_name: "Seller Bell"})

    buyer =
      user_fixture(%{email: "buyer-notifications-live@example.com", display_name: "Buyer Bell"})

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "GoPro Hero 12",
        "description" => "С коробкой и дополнительным аккумулятором",
        "price" => "29000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, _conversation} =
             Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)

    {:ok, _view, html} = live(conn, ~p"/notifications")

    assert html =~ "Новый интерес"
    assert html =~ "Buyer Bell"
  end

  test "seller sees pending listing management sections", %{conn: conn} do
    seller =
      user_fixture(%{email: "seller-pending-live@example.com", display_name: "Pending Seller"})

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "DJI Mini 4 Pro",
        "description" => "Дрон в отличном состоянии и с чехлом",
        "price" => "78000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)

    {:ok, view, html} = live(conn, ~p"/listings/#{listing.id}/pending")

    assert html =~ "Публичная ссылка"
    assert html =~ "Быстрое обновление цены"
    assert html =~ "Редактирование через ревизию"
    assert html =~ "Поднять карточку в ленте"
    assert html =~ "Буст не активирован"

    render_click(view, "start_boost_checkout", %{"tier" => "boost_6h"})

    updated_html = render(view)

    assert updated_html =~ "Ожидаем подтверждение YooKassa"
    assert updated_html =~ "Буст на 6 часов"

    [payment] = Billing.list_listing_payments(Catalog.get_listing!(listing.id))
    assert payment.status == :pending
  end

  test "profile shows boost payment summary", %{conn: conn} do
    seller =
      user_fixture(%{email: "profile-boost-seller@example.com", display_name: "Boost Seller"})

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Fujifilm X100VI",
        "description" => "Свежая камера с коробкой",
        "price" => "185000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, payment} = Billing.create_boost_payment(listing, seller, %{"tier" => "boost_6h"})

    assert {:ok, _processed_payment} =
             Billing.process_yookassa_webhook(
               payment.provider_payment_id,
               "succeeded",
               %{"status" => "succeeded"}
             )

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)

    {:ok, _view, html} = live(conn, ~p"/profile")

    assert html =~ "Бусты и платежи"
    assert html =~ "Активные бусты"
    assert html =~ "Успешных оплат"
    assert html =~ "Буст на 6 часов"
    assert html =~ "99 ₽"
  end

  test "notifications page filters listing and activity notifications", %{conn: conn} do
    seller =
      user_fixture(%{
        email: "seller-notifications-filter@example.com",
        display_name: "Seller Filter"
      })

    buyer =
      user_fixture(%{
        email: "buyer-notifications-filter@example.com",
        display_name: "Buyer Filter"
      })

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Canon EOS R8",
        "description" => "Свежая камера с комплектом",
        "price" => "120000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    listing = Catalog.get_listing!(listing.id)

    assert {:ok, payment} = Billing.create_boost_payment(listing, seller, %{"tier" => "boost_6h"})

    assert {:ok, _processed_payment} =
             Billing.process_yookassa_webhook(
               payment.provider_payment_id,
               "succeeded",
               %{"status" => "succeeded"}
             )

    assert {:ok, _conversation} =
             Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)

    {:ok, view, html} = live(conn, ~p"/notifications")

    assert html =~ "Объявление одобрено"
    assert html =~ "Продвижение включено"
    assert html =~ "Новый интерес"

    render_click(view, "set_notification_filter", %{"filter" => "activity"})

    activity_html = render(view)
    assert activity_html =~ "Новый интерес"
    refute activity_html =~ "Объявление одобрено"

    render_click(view, "set_notification_filter", %{"filter" => "listings"})

    listing_html = render(view)
    assert listing_html =~ "Объявление одобрено"
    assert listing_html =~ "Продвижение включено"
    refute listing_html =~ "Новый интерес"
  end

  test "chat thread shows sent state after posting a message", %{conn: conn} do
    seller = user_fixture(%{email: "seller-read-live@example.com", display_name: "Seller Read"})
    buyer = user_fixture(%{email: "buyer-read-live@example.com", display_name: "Buyer Read"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Steam Deck OLED",
        "description" => "Отличное состояние, полный комплект",
        "price" => "52000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, buyer_listing_view, _html} = live(buyer_conn, ~p"/listings/#{listing.id}")
    render_click(buyer_listing_view, "flash_interest", %{"listing_id" => listing.id})

    chat_path =
      case assert_redirect(buyer_listing_view) do
        {path, _flash} -> path
        path -> path
      end

    {:ok, buyer_chat_view, buyer_chat_html} = live(buyer_conn, chat_path)
    assert buyer_chat_html =~ "Диалог открыт"

    render_submit(buyer_chat_view, "send_message", %{
      "message" => %{"body" => "Могу забрать сегодня"}
    })

    assert render(buyer_chat_view) =~ "Отправлено"
  end

  test "public profile allows following and unfollowing a seller", %{conn: conn} do
    seller =
      user_fixture(%{email: "seller-profile-follow@example.com", display_name: "Seller Profile"})

    follower =
      user_fixture(%{email: "follower-profile@example.com", display_name: "Follower Profile"})

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(follower)

    {:ok, view, html} = live(conn, ~p"/users/#{seller.id}")

    assert html =~ "Подписаться"
    assert html =~ "Подписчики: 0"
    assert html =~ "Лоты"
    assert html =~ "Отзывы"

    render_click(view, "follow_seller")

    assert render(view) =~ "Вы подписаны"
    assert render(view) =~ "Подписчики: 1"

    render_click(view, "unfollow_seller")

    assert render(view) =~ "Подписаться"
    assert render(view) =~ "Подписчики: 0"
  end

  test "search page lets an authenticated user save a query", %{conn: conn} do
    user =
      user_fixture(%{email: "saved-search-live@example.com", display_name: "Saved Search User"})

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

    {:ok, view, html} = live(conn, ~p"/search?q=iPhone")

    assert html =~ "Категории"
    assert html =~ "Что нашлось"
    assert html =~ "Сохранить поиск"

    render_click(view, "save_search", %{"query" => "iPhone"})

    rendered = render(view)
    assert rendered =~ "Мои сохранённые поиски"
    assert rendered =~ "iPhone"
  end

  test "search page lets an authenticated user delete a saved query", %{conn: conn} do
    user =
      user_fixture(%{
        email: "saved-search-delete-live@example.com",
        display_name: "Saved Search Delete"
      })

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

    {:ok, view, _html} = live(conn, ~p"/search?q=Steam Deck")

    render_click(view, "save_search", %{"query" => "Steam Deck"})

    [saved_search] = Notifications.list_saved_searches(user)
    assert render(view) =~ "Мои сохранённые поиски"

    render_click(view, "delete_saved_search", %{"saved_search_id" => saved_search.id})

    refute render(view) =~ "Мои сохранённые поиски"
    assert Notifications.list_saved_searches(user) == []
  end

  test "settings page shows and manages follows and saved searches", %{conn: conn} do
    user =
      user_fixture(%{email: "settings-dashboard@example.com", display_name: "Settings User"})

    seller =
      user_fixture(%{email: "settings-seller@example.com", display_name: "Settings Seller"})

    assert {:ok, _follow} = Notifications.follow_seller(user, seller)

    assert {:ok, _saved_search} =
             Notifications.save_search(user, %{query: "Canon", city: "moscow"})

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

    {:ok, view, html} = live(conn, ~p"/settings")

    assert html =~ "Активны:"
    assert html =~ "Аккаунт и тема"
    assert html =~ "Подписки"
    assert html =~ "Settings Seller"
    assert html =~ "Сохранённые поиски"
    assert html =~ "Canon"
    assert html =~ "Поиски"

    render_click(view, "unfollow_followed_seller", %{"seller_id" => seller.id})

    after_unfollow = render(view)
    refute after_unfollow =~ "Settings Seller"

    [saved_search] = Notifications.list_saved_searches(user)
    render_click(view, "delete_saved_search", %{"saved_search_id" => saved_search.id})

    after_delete = render(view)
    refute after_delete =~ "Canon"
    assert Notifications.list_followed_sellers(user) == []
    assert Notifications.list_saved_searches(user) == []
  end

  test "settings page toggles notification preferences", %{conn: conn} do
    user =
      user_fixture(%{
        email: "settings-notifications@example.com",
        display_name: "Notify Settings"
      })

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

    {:ok, view, html} = live(conn, ~p"/settings")

    assert html =~ "Активны:"
    assert html =~ "Сообщения и интерес"
    assert Accounts.notification_enabled?(Accounts.get_user(user.id), "messages")

    render_click(view, "toggle_notification_preference", %{"key" => "messages"})

    refute Accounts.notification_enabled?(Accounts.get_user(user.id), "messages")
    assert render(view) =~ "Выключены"

    render_click(view, "toggle_notification_preference", %{"key" => "messages"})

    assert Accounts.notification_enabled?(Accounts.get_user(user.id), "messages")
  end

  test "chat thread lets seller mark sold and buyer confirm a deal", %{conn: conn} do
    seller = user_fixture(%{email: "deal-seller-live@example.com", display_name: "Deal Seller"})
    buyer = user_fixture(%{email: "deal-buyer-live@example.com", display_name: "Deal Buyer"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Nintendo Switch OLED",
        "description" => "В чехле и с чеком",
        "price" => "26000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, conversation} = Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)
    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, seller_view, seller_html} = live(seller_conn, ~p"/chats/#{conversation.id}")

    assert seller_html =~ "Сообщения"
    assert seller_html =~ "Написать сообщение"
    assert seller_html =~ "Отметить как продано"

    render_click(seller_view, "mark_listing_sold")

    seller_after_mark = render(seller_view)
    assert seller_after_mark =~ "Ожидает покупателя"
    assert Catalog.get_listing!(listing.id).status == :sold

    {:ok, buyer_view, buyer_html} = live(buyer_conn, ~p"/chats/#{conversation.id}")

    assert buyer_html =~ "Подтвердить сделку"

    render_click(buyer_view, "confirm_deal")

    buyer_after_confirm = render(buyer_view)
    assert buyer_after_confirm =~ "Подтверждена"

    [deal] = Trust.list_user_deals(seller)
    assert deal.status == :confirmed

    {:ok, _profile_view, profile_html} = live(seller_conn, ~p"/profile")
    assert profile_html =~ "Редактировать"
    assert profile_html =~ "Настройки"
    assert profile_html =~ "Репутация"
    assert profile_html =~ "Подтверждено: 1"
    assert profile_html =~ "Без подтверждения: 0"
    assert profile_html =~ "Мои сделки"
    assert profile_html =~ "Nintendo Switch OLED"
  end

  test "chat thread lets seller close a deal without buyer confirmation", %{conn: conn} do
    seller =
      user_fixture(%{
        email: "deal-unverified-seller@example.com",
        display_name: "Fallback Seller"
      })

    buyer =
      user_fixture(%{email: "deal-unverified-buyer@example.com", display_name: "Fallback Buyer"})

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Apple Watch Ultra 2",
        "description" => "Полный комплект и гарантия",
        "price" => "47000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, conversation} = Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)

    {:ok, seller_view, _seller_html} = live(seller_conn, ~p"/chats/#{conversation.id}")

    render_click(seller_view, "mark_listing_sold")
    assert render(seller_view) =~ "Закрыть без подтверждения"

    render_click(seller_view, "finalize_unverified_deal")

    updated = render(seller_view)
    assert updated =~ "Без подтверждения"
    refute updated =~ "Закрыть без подтверждения"

    [deal] = Trust.list_user_deals(seller)
    assert deal.status == :unverified
  end

  test "chat thread lets seller send a reminder while waiting for buyer", %{conn: conn} do
    seller =
      user_fixture(%{email: "deal-reminder-seller@example.com", display_name: "Reminder Seller"})

    buyer =
      user_fixture(%{email: "deal-reminder-buyer@example.com", display_name: "Reminder Buyer"})

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Garmin Fenix 7",
        "description" => "Часы с полным комплектом",
        "price" => "33000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, conversation} = Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)

    {:ok, seller_view, _html} = live(seller_conn, ~p"/chats/#{conversation.id}")

    render_click(seller_view, "mark_listing_sold")
    assert render(seller_view) =~ "Напомнить покупателю"
    assert render(seller_view) =~ "Автозакрытие"

    render_click(seller_view, "send_deal_reminder")

    reminded_html = render(seller_view)
    assert reminded_html =~ "Напоминание отправлено"
    refute reminded_html =~ "Напомнить покупателю"
  end

  test "chats list and profile highlight pending deal follow-up", %{conn: conn} do
    seller =
      user_fixture(%{
        email: "deal-pending-summary-seller@example.com",
        display_name: "Pending Summary Seller"
      })

    buyer =
      user_fixture(%{
        email: "deal-pending-summary-buyer@example.com",
        display_name: "Pending Summary Buyer"
      })

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Logitech G Pro X 2",
        "description" => "Гарнитура с полным комплектом",
        "price" => "18000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, conversation} = Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)

    {:ok, seller_view, _html} = live(seller_conn, ~p"/chats/#{conversation.id}")
    render_click(seller_view, "mark_listing_sold")

    {:ok, _chats_view, chats_html} = live(seller_conn, ~p"/chats")
    assert chats_html =~ "Ожидает покупателя"
    assert chats_html =~ "До автозакрытия"

    {:ok, _profile_view, profile_html} = live(seller_conn, ~p"/profile")
    assert profile_html =~ "В ожидании: 1"
    assert profile_html =~ "Ждут другую сторону"
    assert profile_html =~ "Ожидает покупателя"
    assert profile_html =~ "До автозакрытия"
  end

  test "buyer sees confirmation-needed state in chats and profile", %{conn: conn} do
    seller =
      user_fixture(%{
        email: "deal-pending-buyer-seller@example.com",
        display_name: "Buyer Pending Seller"
      })

    buyer =
      user_fixture(%{
        email: "deal-pending-buyer@example.com",
        display_name: "Buyer Pending User"
      })

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Anker Prime Power Bank",
        "description" => "Ёмкий аккумулятор в отличном состоянии",
        "price" => "9000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, conversation} = Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)
    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, seller_view, _html} = live(seller_conn, ~p"/chats/#{conversation.id}")
    render_click(seller_view, "mark_listing_sold")

    {:ok, _chats_view, chats_html} = live(buyer_conn, ~p"/chats")
    assert chats_html =~ "Нужно подтвердить"
    assert chats_html =~ "Подтвердите до"

    {:ok, _profile_view, profile_html} = live(buyer_conn, ~p"/profile")
    assert profile_html =~ "Нужно подтвердить: 1"
    assert profile_html =~ "Нужно подтвердить"
    assert profile_html =~ "Подтвердите до"
  end

  test "profile prioritizes deals that need user action", %{conn: conn} do
    seller =
      user_fixture(%{
        email: "deal-priority-seller@example.com",
        display_name: "Priority Seller"
      })

    buyer =
      user_fixture(%{
        email: "deal-priority-buyer@example.com",
        display_name: "Priority Buyer"
      })

    category = category_fixture()

    {:ok, pending_listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Pending Deal Item",
        "description" => "Ожидает подтверждения",
        "price" => "15000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, pending_conversation} =
             Messaging.flash_interest(Catalog.get_listing!(pending_listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)
    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, pending_seller_view, _html} = live(seller_conn, ~p"/chats/#{pending_conversation.id}")
    render_click(pending_seller_view, "mark_listing_sold")

    {:ok, confirmed_listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Confirmed Deal Item",
        "description" => "Уже подтверждена",
        "price" => "22000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, confirmed_conversation} =
             Messaging.flash_interest(Catalog.get_listing!(confirmed_listing.id), buyer)

    {:ok, confirmed_seller_view, _html} =
      live(seller_conn, ~p"/chats/#{confirmed_conversation.id}")

    render_click(confirmed_seller_view, "mark_listing_sold")

    {:ok, confirmed_buyer_view, _html} = live(buyer_conn, ~p"/chats/#{confirmed_conversation.id}")
    render_click(confirmed_buyer_view, "confirm_deal")

    render_submit(confirmed_buyer_view, "submit_deal_review", %{
      "deal_review" => %{
        "buyer_rating" => "5",
        "buyer_review" => "Подтвердил и оценил"
      }
    })

    {:ok, _profile_view, profile_html} = live(buyer_conn, ~p"/profile")

    assert profile_html =~ "Нужен ваш шаг: 1"
    assert profile_html =~ "Нужно подтвердить: 1"
    assert profile_html =~ "Сразу от вас"
    assert profile_html =~ "Без срочных"
    assert profile_html =~ "Нужен ваш шаг"
    assert profile_html =~ "Завершены и без срочных действий"

    {pending_index, _} = :binary.match(profile_html, "Pending Deal Item")
    {confirmed_index, _} = :binary.match(profile_html, "Confirmed Deal Item")

    assert pending_index < confirmed_index
  end

  test "chats list prioritizes threads that need user action", %{conn: conn} do
    seller =
      user_fixture(%{
        email: "chat-priority-seller@example.com",
        display_name: "Chat Priority Seller"
      })

    buyer =
      user_fixture(%{
        email: "chat-priority-buyer@example.com",
        display_name: "Chat Priority Buyer"
      })

    category = category_fixture()

    {:ok, pending_listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Pending Chat Item",
        "description" => "Требует подтверждения",
        "price" => "17000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, pending_conversation} =
             Messaging.flash_interest(Catalog.get_listing!(pending_listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)
    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, pending_seller_view, _html} = live(seller_conn, ~p"/chats/#{pending_conversation.id}")
    render_click(pending_seller_view, "mark_listing_sold")

    {:ok, confirmed_listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Confirmed Chat Item",
        "description" => "Уже подтверждена",
        "price" => "26000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, confirmed_conversation} =
             Messaging.flash_interest(Catalog.get_listing!(confirmed_listing.id), buyer)

    {:ok, confirmed_seller_view, _html} =
      live(seller_conn, ~p"/chats/#{confirmed_conversation.id}")

    render_click(confirmed_seller_view, "mark_listing_sold")

    {:ok, confirmed_buyer_view, _html} = live(buyer_conn, ~p"/chats/#{confirmed_conversation.id}")
    render_click(confirmed_buyer_view, "confirm_deal")

    {:ok, _chats_view, chats_html} = live(buyer_conn, ~p"/chats")

    assert chats_html =~ "Нужен ваш шаг: 2"
    assert chats_html =~ "Сначала показаны чаты, где нужно завершить текущий шаг по сделке."
    assert chats_html =~ "Остальные диалоги"

    {pending_index, _} = :binary.match(chats_html, "Pending Chat Item")
    {confirmed_index, _} = :binary.match(chats_html, "Confirmed Chat Item")

    assert pending_index < confirmed_index
  end

  test "buyer can rate the seller after confirming a deal", %{conn: conn} do
    seller = user_fixture(%{email: "deal-rated-seller@example.com", display_name: "Rated Seller"})
    buyer = user_fixture(%{email: "deal-rated-buyer@example.com", display_name: "Rated Buyer"})
    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "PlayStation Portal",
        "description" => "Как новый, полный комплект",
        "price" => "18000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, conversation} = Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)
    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, seller_view, _html} = live(seller_conn, ~p"/chats/#{conversation.id}")
    render_click(seller_view, "mark_listing_sold")

    {:ok, buyer_view, _html} = live(buyer_conn, ~p"/chats/#{conversation.id}")
    render_click(buyer_view, "confirm_deal")

    confirmed_html = render(buyer_view)
    assert confirmed_html =~ "Оценка продавца"

    render_submit(buyer_view, "submit_deal_review", %{
      "deal_review" => %{
        "buyer_rating" => "5",
        "buyer_review" => "Отличный продавец"
      }
    })

    rated_html = render(buyer_view)
    assert rated_html =~ "Оценка продавцу: 5 ★"
    refute rated_html =~ "Сохранить оценку"
  end

  test "public seller profile renders received reviews", %{conn: conn} do
    seller =
      user_fixture(%{
        email: "deal-public-review-seller@example.com",
        display_name: "Public Review Seller"
      })

    buyer =
      user_fixture(%{
        email: "deal-public-review-buyer@example.com",
        display_name: "Public Review Buyer"
      })

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Kindle Paperwhite",
        "description" => "Читалка с чехлом",
        "price" => "12000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, conversation} = Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)
    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, seller_view, _html} = live(seller_conn, ~p"/chats/#{conversation.id}")
    render_click(seller_view, "mark_listing_sold")

    {:ok, buyer_view, _html} = live(buyer_conn, ~p"/chats/#{conversation.id}")
    render_click(buyer_view, "confirm_deal")

    render_submit(buyer_view, "submit_deal_review", %{
      "deal_review" => %{
        "buyer_rating" => "5",
        "buyer_review" => "Вежливый продавец и быстрая встреча"
      }
    })

    {:ok, _profile_view, profile_html} = live(conn, ~p"/users/#{seller.id}")

    assert profile_html =~ "Отзывы покупателей"
    assert profile_html =~ "Public Review Buyer"
    assert profile_html =~ "Kindle Paperwhite"
    assert profile_html =~ "Вежливый продавец и быстрая встреча"
    assert profile_html =~ "Средняя оценка: 5"
    assert profile_html =~ "Отзывов: 1"
    assert profile_html =~ "Подтверждено: 1"
    assert profile_html =~ "Без подтверждения: 0"
  end

  test "notifications page filters deal notifications", %{conn: conn} do
    seller =
      user_fixture(%{
        email: "notifications-deal-seller@example.com",
        display_name: "Notifications Deal Seller"
      })

    buyer =
      user_fixture(%{
        email: "notifications-deal-buyer@example.com",
        display_name: "Notifications Deal Buyer"
      })

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Nintendo Switch Lite",
        "description" => "Зарядка и чехол в комплекте",
        "price" => "14000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, conversation} = Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)
    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, seller_view, _html} = live(seller_conn, ~p"/chats/#{conversation.id}")
    render_click(seller_view, "mark_listing_sold")

    {:ok, buyer_view, _html} = live(buyer_conn, ~p"/chats/#{conversation.id}")
    render_click(buyer_view, "confirm_deal")

    {:ok, view, html} = live(seller_conn, ~p"/notifications")

    assert html =~ "Сделка подтверждена"
    assert html =~ "Объявление одобрено"

    render_click(view, "set_notification_filter", %{"filter" => "deals"})

    filtered_html = render(view)
    assert filtered_html =~ "Сделка подтверждена"
    refute filtered_html =~ "Объявление одобрено"
  end

  test "buyer sees confirmation next step in deal notifications", %{conn: conn} do
    seller =
      user_fixture(%{
        email: "notifications-pending-seller@example.com",
        display_name: "Notifications Pending Seller"
      })

    buyer =
      user_fixture(%{
        email: "notifications-pending-buyer@example.com",
        display_name: "Notifications Pending Buyer"
      })

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Samsung Galaxy Watch 7",
        "description" => "Почти новые часы с коробкой",
        "price" => "24000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, conversation} = Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)
    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, seller_view, _html} = live(seller_conn, ~p"/chats/#{conversation.id}")
    render_click(seller_view, "mark_listing_sold")

    {:ok, _view, html} = live(buyer_conn, ~p"/notifications")

    assert html =~ "Фильтры уведомлений"
    assert html =~ "Срочные"
    assert html =~ "Нужен ваш шаг: 1"
    assert html =~ "Следующий шаг: Подтвердите сделку в чате."
  end

  test "buyer sees automatic rating prompt in notifications", %{conn: conn} do
    seller =
      user_fixture(%{
        email: "notifications-rating-seller@example.com",
        display_name: "Notifications Rating Seller"
      })

    buyer =
      user_fixture(%{
        email: "notifications-rating-buyer@example.com",
        display_name: "Notifications Rating Buyer"
      })

    category = category_fixture()

    {:ok, listing} =
      Catalog.create_listing(seller, %{
        "category_id" => category.id,
        "title" => "Bose QuietComfort Ultra",
        "description" => "Наушники в идеальном состоянии",
        "price" => "28000",
        "price_type" => "fixed",
        "condition" => "like_new",
        "city" => "moscow"
      })

    assert {:ok, conversation} = Messaging.flash_interest(Catalog.get_listing!(listing.id), buyer)

    seller_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(seller)
    buyer_conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(buyer)

    {:ok, seller_view, _html} = live(seller_conn, ~p"/chats/#{conversation.id}")
    render_click(seller_view, "mark_listing_sold")

    {:ok, buyer_view, _html} = live(buyer_conn, ~p"/chats/#{conversation.id}")
    render_click(buyer_view, "confirm_deal")

    [deal] = Trust.list_user_deals(buyer)
    assert :ok = Flashi.Workers.PromptDealRating.perform(%Oban.Job{args: %{"deal_id" => deal.id}})

    {:ok, view, html} = live(buyer_conn, ~p"/notifications")

    assert html =~ "Фильтры уведомлений"
    assert html =~ "Срочные"
    assert html =~ "Оцените продавца"
    assert html =~ "Нужен ваш шаг: 2"
    assert html =~ "Следующий шаг: Откройте чат и оцените продавца."

    render_click(view, "set_notification_filter", %{"filter" => "deals"})

    filtered_html = render(view)
    assert filtered_html =~ "Оцените продавца"
    assert filtered_html =~ "Следующий шаг: Откройте чат и оцените продавца."
    refute filtered_html =~ "Объявление одобрено"
  end

  defp user_fixture(attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      email: "live-user-#{unique}@example.com",
      display_name: "Live User #{unique}",
      city: "moscow",
      notification_preferences: Flashi.Accounts.default_notification_preferences()
    }

    %User{}
    |> User.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end

  defp category_fixture do
    unique = System.unique_integer([:positive])

    %Category{}
    |> Category.changeset(%{
      name: "Live Category #{unique}",
      slug: "live-category-#{unique}",
      icon: "📦",
      sort_order: unique
    })
    |> Repo.insert!()
  end

  defp pending_listing_fixture(user, category, attrs) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      user_id: user.id,
      category_id: category.id,
      title: "Pending Listing #{unique}",
      description: "Листинг ждёт ручной проверки",
      price: 12_000,
      price_type: :fixed,
      condition: :like_new,
      city: "moscow",
      status: :pending_moderation
    }

    %Catalog.Listing{}
    |> Catalog.Listing.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end

  defp html_position(html, needle) do
    case :binary.match(html, needle) do
      {position, _length} -> position
      :nomatch -> flunk("Expected #{inspect(needle)} to appear in HTML output")
    end
  end

  defp html_counter_value(html, marker) do
    pattern =
      ~r/#{Regex.escape(marker)}[\s\S]*?<p class="mt-2 text-lg font-semibold text-primary">\s*(\d+)\s*<\/p>/

    case Regex.run(pattern, html, capture: :all_but_first) do
      [value] -> String.to_integer(value)
      _ -> flunk("Expected a numeric counter after #{inspect(marker)}")
    end
  end
end
