defmodule FlashiWeb.UserAuth do
  @moduledoc """
  Browser and LiveView helpers for session-backed authentication.
  """

  import Plug.Conn
  import Phoenix.Controller

  use FlashiWeb, :verified_routes

  alias Flashi.Accounts

  def init(action), do: action

  def call(conn, action) do
    apply(__MODULE__, action, [conn, []])
  end

  def on_mount(:mount_current_user, _params, session, socket) do
    current_user = session["user_id"] && Accounts.get_user(session["user_id"])
    theme = resolve_theme(current_user, session["theme"])

    {:cont, Phoenix.Component.assign(socket, current_user: current_user, theme: theme)}
  end

  def on_mount(:ensure_authenticated, _params, session, socket) do
    current_user = session["user_id"] && Accounts.get_user(session["user_id"])
    theme = resolve_theme(current_user, session["theme"])

    if current_user do
      {:cont, Phoenix.Component.assign(socket, current_user: current_user, theme: theme)}
    else
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:error, "Войдите, чтобы продолжить.")
       |> Phoenix.LiveView.redirect(to: ~p"/login")}
    end
  end

  def on_mount(:ensure_admin, _params, session, socket) do
    current_user = session["user_id"] && Accounts.get_user(session["user_id"])
    theme = resolve_theme(current_user, session["theme"])

    cond do
      current_user == nil ->
        {:halt,
         socket
         |> Phoenix.LiveView.put_flash(:error, "Войдите, чтобы продолжить.")
         |> Phoenix.LiveView.redirect(to: ~p"/login")}

      current_user.role != :admin ->
        {:halt,
         socket
         |> Phoenix.LiveView.put_flash(:error, "Доступ только для администраторов.")
         |> Phoenix.LiveView.redirect(to: ~p"/")}

      true ->
        {:cont, Phoenix.Component.assign(socket, current_user: current_user, theme: theme)}
    end
  end

  def fetch_current_user(conn, _opts) do
    current_user =
      conn
      |> get_session(:user_id)
      |> Accounts.get_user()

    conn
    |> assign(:current_user, current_user)
    |> assign(:theme, resolve_theme(current_user, get_session(conn, :theme)))
  end

  def require_authenticated_user(conn, _opts) do
    if conn.assigns[:current_user] do
      conn
    else
      conn
      |> put_flash(:error, "Войдите, чтобы продолжить.")
      |> redirect(to: ~p"/login")
      |> halt()
    end
  end

  def require_admin_user(conn, _opts) do
    current_user = conn.assigns[:current_user]

    cond do
      current_user == nil ->
        conn
        |> put_flash(:error, "Войдите, чтобы продолжить.")
        |> redirect(to: ~p"/login")
        |> halt()

      current_user.role != :admin ->
        conn
        |> put_flash(:error, "Доступ только для администраторов.")
        |> redirect(to: ~p"/")
        |> halt()

      true ->
        conn
    end
  end

  def redirect_if_user_is_authenticated(conn, _opts) do
    if conn.assigns[:current_user] do
      conn
      |> redirect(to: ~p"/")
      |> halt()
    else
      conn
    end
  end

  def log_in_user(conn, user) do
    theme = resolve_theme(user, nil)

    conn
    |> configure_session(renew: true)
    |> put_session(:user_id, user.id)
    |> put_session(:theme, theme)
  end

  def log_out_user(conn) do
    theme = get_session(conn, :theme) || resolve_theme(conn.assigns[:current_user], nil)

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> put_session(:theme, theme)
  end

  defp resolve_theme(user, session_theme) do
    cond do
      user && not is_nil(user.theme) -> Atom.to_string(user.theme)
      is_binary(session_theme) and session_theme != "" -> session_theme
      true -> "light"
    end
  end
end
