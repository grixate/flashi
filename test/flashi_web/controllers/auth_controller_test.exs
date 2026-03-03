defmodule FlashiWeb.AuthControllerTest do
  use FlashiWeb.ConnCase, async: false

  alias Flashi.Accounts

  test "GET /login renders the auth screen", %{conn: conn} do
    conn = get(conn, ~p"/login")

    assert html_response(conn, 200) =~ "Вход в аккаунт"
  end

  test "POST /auth/email/request creates a token and redirects to login", %{conn: conn} do
    conn = post(conn, ~p"/auth/email/request", %{email: "person@example.com"})

    assert redirected_to(conn) == ~p"/login"
    assert Accounts.get_user_by_email("person@example.com") == nil
  end

  @tag :edge
  test "POST /auth/email/request rejects invalid email payloads", %{conn: conn} do
    conn = post(conn, ~p"/auth/email/request", %{email: "invalid"})

    assert redirected_to(conn) == ~p"/login"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Введите корректный email."
  end

  test "GET /auth/email/verify logs the user in and redirects to profile on first login", %{
    conn: conn
  } do
    assert {:ok, raw_token} = Accounts.create_email_login_token("first@example.com")

    conn = get(conn, ~p"/auth/email/verify?token=#{raw_token}")

    assert redirected_to(conn) == ~p"/profile"
    assert get_session(conn, :user_id)
  end

  @tag :edge
  test "GET /auth/email/verify rejects invalid or missing tokens", %{conn: conn} do
    invalid_conn = get(conn, ~p"/auth/email/verify?token=invalid")

    assert redirected_to(invalid_conn) == ~p"/login"
    assert Phoenix.Flash.get(invalid_conn.assigns.flash, :error) =~ "Ссылка недействительна"

    missing_conn = get(conn, ~p"/auth/email/verify")

    assert redirected_to(missing_conn) == ~p"/login"
    assert Phoenix.Flash.get(missing_conn.assigns.flash, :error) =~ "Ссылка недействительна"
  end

  @tag :edge
  test "GET /auth/vk/start falls back cleanly when VK is not configured", %{conn: conn} do
    previous_client_id = System.get_env("VK_ID_CLIENT_ID")
    previous_client_secret = System.get_env("VK_ID_CLIENT_SECRET")
    System.delete_env("VK_ID_CLIENT_ID")
    System.delete_env("VK_ID_CLIENT_SECRET")

    on_exit(fn ->
      restore_env("VK_ID_CLIENT_ID", previous_client_id)
      restore_env("VK_ID_CLIENT_SECRET", previous_client_secret)
    end)

    conn = get(conn, ~p"/auth/vk/start")

    assert redirected_to(conn) == ~p"/login"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "VK ID пока не настроен"
  end

  @tag :edge
  test "GET /auth/vk/callback rejects invalid state", %{conn: conn} do
    conn =
      conn
      |> init_test_session(%{vk_oauth_state: "expected", vk_code_verifier: "verifier"})
      |> get(~p"/auth/vk/callback?code=test-code&state=other")

    assert redirected_to(conn) == ~p"/login"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Не удалось подтвердить VK ID"
  end

  test "POST /auth/dev/admin logs in an admin user", %{conn: conn} do
    conn = post(conn, ~p"/auth/dev/admin")

    assert redirected_to(conn) == ~p"/admin"
    assert get_session(conn, :user_id)
  end

  test "protected pages redirect guests to login", %{conn: conn} do
    conn = get(conn, ~p"/profile")

    assert redirected_to(conn) == ~p"/login"
  end

  defp restore_env(_key, nil), do: :ok
  defp restore_env(key, value), do: System.put_env(key, value)
end
