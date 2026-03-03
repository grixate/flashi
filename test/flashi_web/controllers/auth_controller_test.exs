defmodule FlashiWeb.AuthControllerTest do
  use FlashiWeb.ConnCase, async: true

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

  test "GET /auth/email/verify logs the user in and redirects to profile on first login", %{
    conn: conn
  } do
    assert {:ok, raw_token} = Accounts.create_email_login_token("first@example.com")

    conn = get(conn, ~p"/auth/email/verify?token=#{raw_token}")

    assert redirected_to(conn) == ~p"/profile"
    assert get_session(conn, :user_id)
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
end
