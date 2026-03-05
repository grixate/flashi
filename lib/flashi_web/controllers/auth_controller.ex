defmodule FlashiWeb.AuthController do
  use FlashiWeb, :controller

  alias Flashi.{Accounts, RateLimiter}
  alias Flashi.Accounts.VKID
  alias FlashiWeb.UserAuth

  @email_limit 3
  @email_window 60 * 60
  @login_limit 10
  @login_window 15 * 60

  def vk_start(conn, _params) do
    with :ok <- allow_login_attempt(conn),
         {state, code_verifier, code_challenge} <- generate_pkce_triplet(),
         {:ok, authorize_url} <-
           VKID.build_authorize_url(
             state: state,
             code_challenge: code_challenge,
             redirect_uri: callback_url(conn)
           ) do
      conn
      |> put_session(:vk_oauth_state, state)
      |> put_session(:vk_code_verifier, code_verifier)
      |> redirect(external: authorize_url)
    else
      {:error, :not_configured} ->
        conn
        |> put_flash(:error, "VK ID пока не настроен для этого окружения.")
        |> redirect(to: ~p"/login")

      {:error, %{retry_after: retry_after}} ->
        conn
        |> put_flash(:error, "Слишком много попыток входа. Повторите через #{retry_after} сек.")
        |> redirect(to: ~p"/login")
    end
  end

  def vk_callback(conn, %{"code" => code, "state" => state}) do
    with :ok <- validate_vk_state(conn, state),
         :ok <- allow_login_attempt(conn),
         {:ok, profile} <-
           VKID.exchange_code(code, get_session(conn, :vk_code_verifier), callback_url(conn)),
         {:ok, user, lifecycle} <- Accounts.upsert_vk_user(profile) do
      conn
      |> delete_session(:vk_oauth_state)
      |> delete_session(:vk_code_verifier)
      |> UserAuth.log_in_user(user)
      |> put_flash(:info, vk_login_message(lifecycle))
      |> redirect(to: vk_redirect_path(lifecycle))
    else
      {:error, :invalid_state} ->
        conn
        |> put_flash(:error, "Не удалось подтвердить VK ID сессию.")
        |> redirect(to: ~p"/login")

      {:error, :not_configured} ->
        conn
        |> put_flash(:error, "VK ID пока не настроен для этого окружения.")
        |> redirect(to: ~p"/login")

      {:error, {:request_failed, _reason}} ->
        conn
        |> put_flash(:error, "VK ID временно недоступен. Используйте вход по email.")
        |> redirect(to: ~p"/login")

      {:error, :invalid_payload} ->
        conn
        |> put_flash(:error, "VK ID вернул неполные данные. Попробуйте ещё раз.")
        |> redirect(to: ~p"/login")

      {:error, %{retry_after: retry_after}} ->
        conn
        |> put_flash(:error, "Слишком много попыток входа. Повторите через #{retry_after} сек.")
        |> redirect(to: ~p"/login")

      {:error, %Ecto.Changeset{}} ->
        conn
        |> put_flash(:error, "Не удалось создать профиль VK ID.")
        |> redirect(to: ~p"/login")
    end
  end

  def vk_callback(conn, _params) do
    conn
    |> put_flash(:error, "VK ID не вернул код авторизации.")
    |> redirect(to: ~p"/login")
  end

  def email_request(conn, %{"email" => email}) do
    normalized_email = String.trim(email)

    with :ok <- allow_magic_link(normalized_email),
         {:ok, raw_token} <- Accounts.create_email_login_token(normalized_email),
         :ok <-
           Accounts.deliver_magic_link_email(normalized_email, verification_url(conn, raw_token)) do
      conn
      |> put_flash(:info, "Ссылка для входа отправлена на #{normalized_email}.")
      |> redirect(to: ~p"/login")
    else
      {:error, :invalid_email} ->
        conn
        |> put_flash(:error, "Введите корректный email.")
        |> redirect(to: ~p"/login")

      {:error, %{retry_after: retry_after}} ->
        conn
        |> put_flash(:error, "Слишком много запросов. Повторите через #{retry_after} сек.")
        |> redirect(to: ~p"/login")

      {:error, %Ecto.Changeset{}} ->
        conn
        |> put_flash(:error, "Не удалось создать magic link.")
        |> redirect(to: ~p"/login")

      {:error, _reason} ->
        conn
        |> put_flash(:error, "Не удалось отправить письмо. Попробуйте ещё раз.")
        |> redirect(to: ~p"/login")
    end
  end

  def email_request(conn, _params) do
    conn
    |> put_flash(:error, "Укажите email.")
    |> redirect(to: ~p"/login")
  end

  def email_verify(conn, %{"token" => token}) do
    case Accounts.consume_email_login_token(token) do
      {:ok, user, lifecycle} ->
        conn
        |> UserAuth.log_in_user(user)
        |> put_flash(:info, email_verify_message(lifecycle))
        |> redirect(to: email_redirect_path(lifecycle))

      {:error, :invalid_or_expired} ->
        conn
        |> put_flash(:error, "Ссылка недействительна или уже использована.")
        |> redirect(to: ~p"/login")

      {:error, %Ecto.Changeset{}} ->
        conn
        |> put_flash(:error, "Не удалось завершить вход. Обновите профиль вручную.")
        |> redirect(to: ~p"/login")
    end
  end

  def email_verify(conn, _params) do
    conn
    |> put_flash(:error, "Ссылка недействительна.")
    |> redirect(to: ~p"/login")
  end

  def dev_admin(conn, _params) do
    if Accounts.admin_login_enabled?() do
      case Accounts.get_or_create_admin_user() do
        {:ok, user} ->
          conn
          |> UserAuth.log_in_user(user)
          |> put_flash(:info, "Вы вошли как администратор.")
          |> redirect(to: ~p"/admin")

        {:error, _changeset} ->
          conn
          |> put_flash(:error, "Не удалось войти как администратор.")
          |> redirect(to: ~p"/login")
      end
    else
      conn
      |> send_resp(:not_found, "Not found")
    end
  end

  def dev_greg(conn, _params) do
    if Accounts.admin_login_enabled?() do
      case Accounts.get_or_create_dev_user("greg@flashi.local", %{
             display_name: "Greg Mikkelsen",
             first_name: "Greg",
             last_name: "Mikkelsen",
             district: "Хамовники"
           }) do
        {:ok, user} ->
          conn
          |> UserAuth.log_in_user(user)
          |> put_flash(:info, "Вы вошли как Greg Mikkelsen.")
          |> redirect(to: ~p"/")

        {:error, _changeset} ->
          conn
          |> put_flash(:error, "Не удалось войти как Greg.")
          |> redirect(to: ~p"/login")
      end
    else
      conn |> send_resp(:not_found, "Not found")
    end
  end

  def dev_elza(conn, _params) do
    if Accounts.admin_login_enabled?() do
      case Accounts.get_or_create_dev_user("elza@flashi.local", %{
             display_name: "Elza Chicory",
             first_name: "Elza",
             last_name: "Chicory",
             district: "Арбат"
           }) do
        {:ok, user} ->
          conn
          |> UserAuth.log_in_user(user)
          |> put_flash(:info, "Вы вошли как Elza Chicory.")
          |> redirect(to: ~p"/")

        {:error, _changeset} ->
          conn
          |> put_flash(:error, "Не удалось войти как Elza.")
          |> redirect(to: ~p"/login")
      end
    else
      conn |> send_resp(:not_found, "Not found")
    end
  end

  def theme_update(conn, %{"theme" => theme}) do
    case Accounts.update_user_theme(conn.assigns.current_user, theme) do
      {:ok, user} ->
        conn
        |> UserAuth.log_in_user(user)
        |> put_flash(:info, "Тема обновлена.")
        |> redirect(to: ~p"/settings")

      {:error, :invalid_theme} ->
        conn
        |> put_flash(:error, "Неизвестная тема.")
        |> redirect(to: ~p"/settings")

      {:error, _changeset} ->
        conn
        |> put_flash(:error, "Не удалось сохранить тему.")
        |> redirect(to: ~p"/settings")
    end
  end

  def profile_update(conn, %{"user" => attrs}) do
    case Accounts.update_user_profile(conn.assigns.current_user, attrs) do
      {:ok, user} ->
        conn
        |> UserAuth.log_in_user(user)
        |> put_flash(:info, "Профиль обновлён.")
        |> redirect(to: ~p"/profile")

      {:error, _changeset} ->
        conn
        |> put_flash(:error, "Не удалось обновить профиль.")
        |> redirect(to: ~p"/profile")
    end
  end

  def logout(conn, _params) do
    conn
    |> UserAuth.log_out_user()
    |> put_flash(:info, "Вы вышли из аккаунта.")
    |> redirect(to: ~p"/login")
  end

  defp allow_magic_link(email) do
    RateLimiter.allow(:magic_link_request, String.downcase(email), @email_limit, @email_window)
  end

  defp allow_login_attempt(conn) do
    RateLimiter.allow(:login_attempt, client_identifier(conn), @login_limit, @login_window)
  end

  defp validate_vk_state(conn, state) do
    if get_session(conn, :vk_oauth_state) == state do
      :ok
    else
      {:error, :invalid_state}
    end
  end

  defp generate_pkce_triplet do
    code_verifier =
      32
      |> :crypto.strong_rand_bytes()
      |> Base.url_encode64(padding: false)

    code_challenge =
      :sha256
      |> :crypto.hash(code_verifier)
      |> Base.url_encode64(padding: false)

    state =
      16
      |> :crypto.strong_rand_bytes()
      |> Base.url_encode64(padding: false)

    {state, code_verifier, code_challenge}
  end

  defp verification_url(conn, raw_token) do
    url(conn, ~p"/auth/email/verify?token=#{raw_token}")
  end

  defp callback_url(conn) do
    url(conn, ~p"/auth/vk/callback")
  end

  defp client_identifier(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [value | _] -> value
      [] -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end

  defp email_verify_message(:created), do: "Аккаунт создан. Проверьте имя профиля."
  defp email_verify_message(:existing), do: "Вход выполнен."
  defp email_redirect_path(:created), do: ~p"/profile"
  defp email_redirect_path(:existing), do: ~p"/"

  defp vk_login_message(:created), do: "VK ID подключён. Аккаунт создан."
  defp vk_login_message(:existing), do: "Вход через VK ID выполнен."
  defp vk_redirect_path(:created), do: ~p"/profile"
  defp vk_redirect_path(:existing), do: ~p"/"
end
