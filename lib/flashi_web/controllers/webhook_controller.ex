defmodule FlashiWeb.WebhookController do
  use FlashiWeb, :controller

  def yookassa(conn, _params) do
    conn
    |> put_status(:accepted)
    |> json(%{
      status: "accepted",
      message: "YooKassa webhook endpoint is reserved for the billing stage."
    })
  end
end
