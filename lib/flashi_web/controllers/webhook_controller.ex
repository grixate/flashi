defmodule FlashiWeb.WebhookController do
  use FlashiWeb, :controller

  alias Flashi.Billing

  def yookassa(conn, params) do
    if valid_yookassa_secret?(conn) do
      provider_payment_id = get_in(params, ["object", "id"]) || params["provider_payment_id"]
      provider_status = get_in(params, ["object", "status"]) || params["status"]

      case Billing.process_yookassa_webhook(provider_payment_id, provider_status, params) do
        {:ok, payment} ->
          json(conn, %{
            status: "processed",
            payment_id: payment.id,
            payment_status: Atom.to_string(payment.status)
          })

        {:error, :not_found} ->
          conn
          |> put_status(:not_found)
          |> json(%{status: "error", message: "Payment not found"})

        {:error, :missing_payment_id} ->
          conn
          |> put_status(:unprocessable_entity)
          |> json(%{status: "error", message: "Missing provider payment id"})

        {:error, :missing_status} ->
          conn
          |> put_status(:unprocessable_entity)
          |> json(%{status: "error", message: "Missing provider status"})
      end
    else
      conn
      |> put_status(:unauthorized)
      |> json(%{status: "error", message: "Invalid webhook secret"})
    end
  end

  defp valid_yookassa_secret?(conn) do
    case System.get_env("YOOKASSA_WEBHOOK_SECRET") do
      nil ->
        true

      "" ->
        true

      expected_secret ->
        get_req_header(conn, "x-yookassa-secret")
        |> List.first()
        |> Kernel.==(expected_secret)
    end
  end
end
