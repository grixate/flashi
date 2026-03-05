defmodule FlashiWeb.LoginLive do
  @moduledoc false

  use FlashiWeb, :live_view

  alias Flashi.Accounts

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Вход",
       admin_login_enabled?: Accounts.admin_login_enabled?()
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flashi-shell justify-center">
      <div class="glass-panel rounded-[36px] px-5 py-6">
        <div class="flex items-start justify-between gap-4">
          <div>
            <p class="text-xs uppercase tracking-[0.22em] text-muted">Flashi</p>
            <h1 class="mt-2 text-2xl font-semibold text-primary">Вход в аккаунт</h1>
            <p class="mt-2 text-sm leading-6 text-secondary">
              VK ID остаётся основным методом, а magic link работает как резервный passwordless-вход.
            </p>
          </div>
          <.link
            navigate={~p"/"}
            class="rounded-full border border-border px-3 py-2 text-xs text-secondary"
          >
            Закрыть
          </.link>
        </div>

        <.flash_group flash={@flash} />

        <div :if={@current_user} class="mt-6 rounded-[28px] border border-border bg-elevated p-4">
          <p class="text-sm text-secondary">Вы уже вошли как</p>
          <p class="mt-2 text-lg font-semibold text-primary"><%= @current_user.display_name %></p>
          <div class="mt-4 flex gap-3">
            <.link navigate={~p"/"} class="sunrise-button px-4 py-3">Перейти в ленту</.link>
            <.form for={%{}} action={~p"/auth/logout"} method="post">
              <button
                type="submit"
                class="rounded-[25px] border border-border px-4 py-3 text-sm text-secondary"
              >
                Выйти
              </button>
            </.form>
          </div>
        </div>

        <div :if={!@current_user} class="mt-6 space-y-4">
          <a
            href={~p"/auth/vk/start"}
            class="block rounded-[28px] bg-gradient-to-r from-sunriseFrom to-sunriseTo px-5 py-4 text-center text-sm font-semibold text-white"
          >
            Войти через VK ID
          </a>

          <div class="rounded-[28px] border border-border bg-surface p-4">
            <p class="text-sm font-medium text-primary">Войти по email</p>
            <.form for={%{}} action={~p"/auth/email/request"} method="post" class="mt-3 space-y-3">
              <input
                type="email"
                name="email"
                required
                placeholder="name@example.com"
                class="w-full rounded-[20px] border border-border bg-elevated px-4 py-3 text-sm text-primary placeholder:text-muted"
              />
              <button type="submit" class="sunrise-button w-full px-4 py-3">
                Получить magic link
              </button>
            </.form>
          </div>

          <div
            :if={@admin_login_enabled?}
            class="rounded-[28px] border border-dashed border-border bg-surface p-4"
          >
            <p class="text-sm font-medium text-primary">Dev login</p>
            <p class="mt-2 text-xs leading-5 text-secondary">
              Доступно в non-prod или при `ADMIN_LOGIN_ENABLED=true`.
            </p>
            <div class="mt-3 flex flex-wrap gap-2">
              <.form for={%{}} action={~p"/auth/dev/greg"} method="post">
                <button
                  type="submit"
                  class="rounded-[20px] border border-border px-4 py-3 text-sm text-secondary"
                >
                  Greg Mikkelsen
                </button>
              </.form>
              <.form for={%{}} action={~p"/auth/dev/elza"} method="post">
                <button
                  type="submit"
                  class="rounded-[20px] border border-border px-4 py-3 text-sm text-secondary"
                >
                  Elza Chicory
                </button>
              </.form>
              <.form for={%{}} action={~p"/auth/dev/admin"} method="post">
                <button
                  type="submit"
                  class="rounded-[20px] border border-border px-4 py-3 text-sm text-muted"
                >
                  Admin
                </button>
              </.form>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end
end
