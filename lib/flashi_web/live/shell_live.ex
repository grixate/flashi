defmodule FlashiWeb.ShellLive do
  @moduledoc false

  use FlashiWeb, :live_view

  alias Flashi.{Accounts, Catalog}
  alias Flashi.Catalog.Listing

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

    {:ok,
     assign(socket,
       categories: Catalog.category_options(),
       conditions: Catalog.condition_options(),
       price_types: Catalog.price_type_options(),
       share_targets: Catalog.share_target_options(),
       feed_cards: [],
       listings: [],
       listing: nil,
       latest_revision: nil,
       public_user: nil,
       profile_listings: [],
       revision_form: nil,
       search_query: "",
       identity_tiers: Accounts.identity_tiers(),
       notification_count: 3,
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
        :feed ->
          listings = Catalog.list_feed_listings()

          {%{listings: listings, feed_cards: Enum.map(listings, &Catalog.listing_card/1)},
           base_copy}

        :search ->
          query = params["q"] || ""
          listings = Catalog.search_listings(query)
          {%{search_query: query, listings: listings}, base_copy}

        :create_listing ->
          changeset = Catalog.change_listing(%Listing{}, %{}, user: socket.assigns.current_user)
          {%{listing_form: to_form(changeset, as: :listing)}, base_copy}

        :listing ->
          listing =
            params["id"]
            |> Catalog.get_listing()
            |> maybe_track_listing_view(socket.assigns.current_user)

          {
            %{listing: listing},
            listing_page_copy(base_copy, listing)
          }

        :listing_pending ->
          listing = Catalog.get_listing(params["id"])
          latest_revision = Catalog.get_latest_listing_revision(listing)

          {
            %{
              listing: listing,
              latest_revision: latest_revision,
              revision_form: build_revision_form(listing, socket.assigns.current_user)
            },
            pending_page_copy(base_copy, listing)
          }

        :profile ->
          user = socket.assigns.current_user

          {%{profile_listings: if(user, do: Catalog.list_user_listings(user), else: [])},
           base_copy}

        :user ->
          public_user = Accounts.get_user(params["id"])

          profile_listings =
            if(public_user,
              do: Catalog.list_user_listings(public_user, status: :active),
              else: []
            )

          {%{public_user: public_user, profile_listings: profile_listings}, base_copy}

        _ ->
          {%{}, base_copy}
      end

    {:noreply,
     socket
     |> assign(assigns)
     |> assign(:page_copy, page_copy)
     |> assign(:page_title, page_copy.title)}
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
                  <button type="button" class="sunrise-button px-4 py-3" disabled={!@current_user}>
                    Заинтересован
                  </button>
                </div>
              </article>
            </div>
          <% end %>
        </section>

        <section :if={@live_action == :search} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-elevated p-5">
            <p class="text-sm leading-6 text-secondary"><%= @page_copy.subtitle %></p>

            <form action={~p"/search"} method="get" class="mt-4 flex gap-3">
              <input
                type="text"
                name="q"
                value={@search_query}
                placeholder="Например, iPhone"
                class="w-full rounded-[20px] border border-border bg-surface px-4 py-3 text-sm text-primary placeholder:text-muted"
              />
              <button type="submit" class="sunrise-button px-4 py-3">Искать</button>
            </form>
          </div>

          <%= if @listings == [] do %>
            <div class="rounded-[32px] border border-border bg-surface p-5 text-sm text-secondary">
              <%= if @search_query == "" do
                "Введите запрос, чтобы искать по текущим активным объявлениям."
              else
                "По запросу «#{@search_query}» пока ничего не найдено."
              end %>
            </div>
          <% else %>
            <div class="space-y-3">
              <.listing_summary :for={listing <- @listings} listing={listing} />
            </div>
          <% end %>
        </section>

        <section :if={@live_action == :create_listing} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-elevated p-4">
            <p class="text-sm leading-6 text-secondary"><%= @page_copy.subtitle %></p>
          </div>

          <div class="rounded-[32px] border border-dashed border-border bg-surface p-6 text-center">
            <p class="text-sm font-medium text-primary">1 видео или фото (9:16)</p>
            <p class="mt-2 text-xs text-secondary">
              На этом этапе медиа ещё не загружается, но жизненный цикл объявления уже рабочий.
            </p>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-4">
            <.form
              id="listing-form"
              for={@listing_form}
              phx-change="validate_listing"
              phx-submit="save_listing"
              class="space-y-3"
            >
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
              <div class="grid grid-cols-2 gap-3">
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
              <.input
                field={@listing_form[:condition]}
                type="select"
                label="Состояние"
                options={@conditions}
              />
              <div class="grid grid-cols-2 gap-3">
                <.input field={@listing_form[:city]} label="Город" placeholder="moscow" />
                <.input
                  field={@listing_form[:district]}
                  label="Район"
                  placeholder="Пресненский"
                />
              </div>
              <div class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-secondary">
                🔥 Больше показов в ленте — 99 ₽
              </div>
              <div class="rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-muted">
                ⏳ Автопродление на 72 часа — скоро
              </div>
              <button type="submit" class="sunrise-button w-full px-4 py-3">Опубликовать</button>
            </.form>
          </div>
        </section>

        <section :if={@live_action == :listing and @listing} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5">
            <p class="text-xs uppercase tracking-[0.22em] text-muted">
              <%= Catalog.badge_label(@listing) %>
            </p>
            <h2 class="mt-2 text-2xl font-semibold text-primary"><%= @listing.title %></h2>
            <p class="mt-2 text-sm italic text-secondary">
              <%= Catalog.condition_label(@listing.condition) %>
            </p>

            <div class="mt-5 space-y-2">
              <p class="text-3xl font-bold text-primary">
                <%= Catalog.format_price(@listing.price, @listing.price_type) %>
              </p>
              <p class="text-sm text-secondary"><%= Catalog.location_label(@listing) %></p>
              <p class="inline-flex rounded-full bg-elevated px-3 py-1 text-xs font-medium text-secondary">
                <%= Catalog.countdown_label(@listing) %>
              </p>
            </div>

            <div class="mt-5 rounded-[24px] border border-border bg-elevated p-4">
              <p class="text-sm leading-6 text-secondary whitespace-pre-line">
                <%= @listing.description %>
              </p>
            </div>

            <div class="mt-5 grid grid-cols-3 gap-3">
              <div class="rounded-[20px] border border-border bg-elevated px-4 py-3">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Просмотры</p>
                <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.view_count %></p>
              </div>
              <div class="rounded-[20px] border border-border bg-elevated px-4 py-3">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Шеринги</p>
                <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.share_count %></p>
              </div>
              <div class="rounded-[20px] border border-border bg-elevated px-4 py-3">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Репосты</p>
                <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.repost_count %></p>
              </div>
            </div>

            <.share_actions
              :if={shareable_listing?(@listing)}
              listing={@listing}
              share_targets={@share_targets}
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
                disabled={!@current_user || @listing.status != :active}
              >
                ⚡ Написать
              </button>
            </div>
          </div>
        </section>

        <section :if={@live_action == :listing and is_nil(@listing)} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5 text-sm text-secondary">
            Объявление не найдено.
          </div>
        </section>

        <section :if={@live_action == :listing_pending and @listing} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-6">
            <p class="text-xs uppercase tracking-[0.22em] text-muted">Статус публикации</p>
            <h2 class="mt-2 text-xl font-semibold text-primary"><%= @listing.title %></h2>
            <p class="mt-3 text-sm leading-6 text-secondary">
              <%= pending_status_copy(@listing) %>
            </p>
            <div class="mt-5 rounded-[24px] border border-border bg-elevated p-4">
              <p class="text-xs uppercase tracking-[0.18em] text-muted">Публичная ссылка</p>
              <p class="mt-2 break-all text-sm text-primary">
                <%= url(~p"/listings/#{@listing.id}") %>
              </p>
            </div>

            <div class="mt-5 grid grid-cols-3 gap-3">
              <div class="rounded-[20px] border border-border bg-elevated px-4 py-3">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Просмотры</p>
                <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.view_count %></p>
              </div>
              <div class="rounded-[20px] border border-border bg-elevated px-4 py-3">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Шеринги</p>
                <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.share_count %></p>
              </div>
              <div class="rounded-[20px] border border-border bg-elevated px-4 py-3">
                <p class="text-[11px] uppercase tracking-[0.18em] text-muted">Репосты</p>
                <p class="mt-2 text-lg font-semibold text-primary"><%= @listing.repost_count %></p>
              </div>
            </div>

            <%= if @listing.status == :active do %>
              <.link
                navigate={~p"/listings/#{@listing.id}"}
                class="sunrise-button mt-5 inline-flex px-4 py-3"
              >
                Открыть объявление
              </.link>
            <% end %>

            <button
              :if={owner_listing?(@current_user, @listing) && @listing.status == :expired}
              type="button"
              phx-click="repost_listing"
              class="mt-5 rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm font-medium text-primary"
            >
              Разместить снова
            </button>
          </div>

          <.share_actions
            :if={shareable_listing?(@listing)}
            listing={@listing}
            share_targets={@share_targets}
          />

          <%= if owner_listing?(@current_user, @listing) do %>
            <div class="rounded-[32px] border border-border bg-surface p-6">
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

            <div class="rounded-[32px] border border-border bg-surface p-6">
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
          <% end %>
        </section>

        <section :if={@live_action == :listing_pending and is_nil(@listing)} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-surface p-5 text-sm text-secondary">
            Объявление не найдено.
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
                <%= if @current_user.vk_id, do: "VK ID подключён", else: "VK ID пока не подключён" %>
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

        <section :if={@live_action == :user and @public_user} class="space-y-4">
          <div class="rounded-[32px] border border-border bg-elevated p-5">
            <p class="text-sm leading-6 text-secondary"><%= @page_copy.subtitle %></p>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <p class="text-xs uppercase tracking-[0.22em] text-muted">Продавец</p>
            <h2 class="mt-2 text-xl font-semibold text-primary"><%= @public_user.display_name %></h2>
            <p class="mt-2 text-sm text-secondary"><%= @public_user.city %></p>
            <p class="mt-1 text-sm text-secondary">
              <%= if @public_user.average_rating,
                do: "#{@public_user.average_rating} ★",
                else: "Новый продавец" %>
            </p>
          </div>

          <div class="rounded-[32px] border border-border bg-surface p-5">
            <h2 class="text-lg font-semibold text-primary">Активные объявления</h2>
            <%= if @profile_listings == [] do %>
              <p class="mt-3 text-sm text-secondary">У этого пользователя пока нет объявлений.</p>
            <% else %>
              <div class="mt-4 space-y-3">
                <.listing_summary :for={listing <- @profile_listings} listing={listing} />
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

  defp refresh_pending_listing(socket, listing_id) do
    listing = Catalog.get_listing(listing_id)

    socket
    |> assign(:listing, listing)
    |> assign(:latest_revision, Catalog.get_latest_listing_revision(listing))
    |> assign(:revision_form, build_revision_form(listing, socket.assigns.current_user))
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
