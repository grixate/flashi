defmodule FlashiWeb.ShellLive do
  @moduledoc false

  use FlashiWeb, :live_view

  alias Flashi.{Accounts, Catalog}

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
      subtitle: "Форма публикации, загрузка медиа и апселл на буст уже заложены в каркас."
    },
    feed: %{
      title: "Лента",
      subtitle: "Мобильный TikTok-style shell с приоритетом на вертикальный feed."
    },
    listing: %{
      title: "Карточка объявления",
      subtitle:
        "Детальная страница объявления, seller controls и таймер будут развиваться поверх этого экрана."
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
      subtitle: "Личный кабинет продавца, сделки и репутация."
    },
    search: %{
      title: "Поиск",
      subtitle: "Отдельный экран поиска с моментальной выдачей и фильтрами."
    },
    settings: %{
      title: "Настройки",
      subtitle: "Тема, linked accounts и уведомления будут собраны здесь."
    },
    user: %{
      title: "Публичный профиль",
      subtitle: "Профиль продавца, подписки и отзывы."
    }
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       feed_cards: Catalog.preview_feed_cards(),
       identity_tiers: Accounts.identity_tiers(),
       notification_count: 3,
       page_copy: Map.fetch!(@sections, :feed),
       current_user: socket.assigns[:current_user],
       theme: socket.assigns[:theme] || "dark"
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    action = socket.assigns.live_action
    base_copy = Map.fetch!(@sections, action)

    page_copy =
      case action do
        :listing ->
          Map.put(base_copy, :subtitle, "Просмотр объявления #{params["id"]} в серверном shell.")

        :listing_pending ->
          Map.put(
            base_copy,
            :subtitle,
            "Ссылка на объявление #{params["id"]} пока показывает экран модерации."
          )

        :chat_thread ->
          Map.put(
            base_copy,
            :subtitle,
            "Диалог #{params["id"]} ждёт подключение Phoenix Channels."
          )

        :user ->
          Map.put(
            base_copy,
            :subtitle,
            "Профиль пользователя #{params["id"]} будет собран из рейтинга, объявлений и отзывов."
          )

        _ ->
          base_copy
      end

    {:noreply, socket |> assign(:page_copy, page_copy) |> assign(:page_title, page_copy.title)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flashi-shell">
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

      <main class="flex-1 py-4">
        <section :if={@live_action == :feed} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-elevated p-4">
            <p class="text-sm leading-6 text-secondary"><%= @page_copy.subtitle %></p>
          </div>

          <div id="feed-preview" phx-hook="FeedSwipe" class="space-y-4">
            <article
              :for={card <- @feed_cards}
              class="card-shadow rounded-[40px] border border-border bg-gradient-to-br from-zinc-900 to-zinc-800 p-5"
            >
              <div class="flex items-start justify-between gap-3">
                <div>
                  <p class="text-xs uppercase tracking-[0.2em] text-secondary"><%= card.badge %></p>
                  <h2 class="mt-2 text-xl font-semibold text-white"><%= card.title %></h2>
                  <p class="mt-1 text-sm italic text-zinc-300"><%= card.condition %></p>
                </div>
                <span class="rounded-full border border-white/15 px-3 py-1 text-xs text-zinc-200">
                  ⚡
                </span>
              </div>

              <div class="mt-16 flex items-end justify-between gap-3">
                <div>
                  <p class="text-2xl font-bold text-white"><%= card.price %></p>
                  <p class="mt-1 text-sm text-zinc-300"><%= card.location %></p>
                  <p class="mt-3 inline-flex rounded-full bg-white/10 px-3 py-1 text-xs font-medium text-orange-200">
                    <%= card.timer %>
                  </p>
                </div>
                <button type="button" class="sunrise-button px-4 py-3">Заинтересован</button>
              </div>
            </article>
          </div>
        </section>

        <section :if={@live_action == :create_listing} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-elevated p-4">
            <p class="text-sm leading-6 text-secondary"><%= @page_copy.subtitle %></p>
          </div>

          <div class="rounded-[32px] border border-dashed border-border bg-surface p-6 text-center">
            <p class="text-sm font-medium text-primary">1 видео или фото (9:16)</p>
            <p class="mt-2 text-xs text-secondary">Видео получает 3× больше просмотров</p>
          </div>

          <div class="space-y-3 rounded-[32px] border border-border bg-surface p-4">
            <div class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-secondary">
              Заголовок (до 250 символов)
            </div>
            <div class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-secondary">
              Описание (до 2500 символов)
            </div>
            <div class="grid grid-cols-2 gap-3">
              <div class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-secondary">
                Цена
              </div>
              <div class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-secondary">
                Адрес
              </div>
            </div>
            <div class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-secondary">
              🔥 Больше показов в ленте — 99 ₽
            </div>
            <div class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-muted">
              ⏳ Автопродление на 72 часа — скоро
            </div>
            <button type="button" class="sunrise-button w-full px-4 py-3">Опубликовать</button>
          </div>
        </section>

        <section :if={@live_action == :profile} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-elevated p-5">
            <p class="text-sm leading-6 text-secondary"><%= @page_copy.subtitle %></p>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <p class="text-xs uppercase tracking-[0.22em] text-muted">Профиль</p>
            <h2 class="mt-2 text-xl font-semibold text-primary"><%= @current_user.display_name %></h2>
            <p class="mt-2 text-sm text-secondary">
              <%= @current_user.email || "Email не привязан" %>
            </p>
            <p class="mt-1 text-sm text-secondary">
              <%= if @current_user.vk_id,
                do: "VK ID: #{@current_user.vk_id}",
                else: "VK ID не привязан" %>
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
        </section>

        <section :if={@live_action == :settings} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-elevated p-5">
            <p class="text-sm leading-6 text-secondary"><%= @page_copy.subtitle %></p>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <h2 class="text-lg font-semibold text-primary">Тема</h2>
            <div class="mt-4 grid grid-cols-2 gap-3">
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

            <div class="mt-5 rounded-[20px] border border-border bg-elevated p-4">
              <p class="text-sm text-secondary">
                <%= if @current_user.vk_id do
                  "VK ID подключён"
                else
                  "VK ID пока не подключён"
                end %>
              </p>
            </div>

            <.form for={%{}} action={~p"/auth/logout"} method="post" class="mt-5">
              <button
                type="submit"
                class="w-full rounded-[20px] border border-red-400/40 bg-red-500/10 px-4 py-3 text-sm font-medium text-red-200"
              >
                Выйти из профиля
              </button>
            </.form>
          </div>
        </section>

        <section
          :if={@live_action not in [:feed, :create_listing, :profile, :settings]}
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
          navigate={~p"/listings/new"}
        />
        <.nav_link
          active={@live_action in [:chats, :chat_thread, :notifications]}
          label="Чаты"
          navigate={~p"/chats"}
        />
        <.nav_link
          active={@live_action in [:profile, :settings, :user]}
          label="Профиль"
          navigate={~p"/profile"}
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
end
