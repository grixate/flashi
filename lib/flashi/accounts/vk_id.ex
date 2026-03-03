defmodule Flashi.Accounts.VKID do
  @moduledoc """
  Minimal VK ID OAuth 2.1 adapter boundary.
  """

  @authorize_path "/authorize"
  @token_path "/oauth2/auth"
  @user_info_path "/oauth2/user_info"

  @spec configured?() :: boolean()
  def configured? do
    config_values()
    |> elem(0)
    |> Kernel.==(:ok)
  end

  @spec build_authorize_url(keyword()) :: {:ok, String.t()} | {:error, :not_configured}
  def build_authorize_url(opts) do
    with {:ok, config} <- config_values() do
      params =
        %{
          "client_id" => config.client_id,
          "redirect_uri" => Keyword.fetch!(opts, :redirect_uri),
          "response_type" => "code",
          "scope" => "vkid.personal_info phone",
          "state" => Keyword.fetch!(opts, :state),
          "code_challenge" => Keyword.fetch!(opts, :code_challenge),
          "code_challenge_method" => "S256"
        }

      {:ok, "#{config.base_url}#{@authorize_path}?#{URI.encode_query(params)}"}
    end
  end

  @spec exchange_code(String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, :not_configured | {:request_failed, term()} | :invalid_payload}
  def exchange_code(code, code_verifier, redirect_uri) do
    with {:ok, config} <- config_values(),
         {:ok, token_response} <-
           request_json(
             :post,
             "#{config.base_url}#{@token_path}",
             [{"content-type", "application/x-www-form-urlencoded"}],
             URI.encode_query(%{
               "grant_type" => "authorization_code",
               "client_id" => config.client_id,
               "client_secret" => config.client_secret,
               "code" => code,
               "code_verifier" => code_verifier,
               "redirect_uri" => redirect_uri
             })
           ),
         {:ok, access_token} <- extract_access_token(token_response),
         {:ok, profile_response} <-
           request_json(
             :get,
             "#{config.base_url}#{@user_info_path}",
             [{"authorization", "Bearer #{access_token}"}]
           ),
         {:ok, normalized_profile} <- normalize_profile(profile_response) do
      {:ok, normalized_profile}
    end
  end

  defp request_json(method, url, headers, body \\ "") do
    request = Finch.build(method, url, headers, body)

    case Finch.request(request, Flashi.Finch) do
      {:ok, %Finch.Response{status: status, body: body}} when status in 200..299 ->
        Jason.decode(body)

      {:ok, %Finch.Response{status: status, body: body}} ->
        {:error, {:request_failed, {status, body}}}

      {:error, reason} ->
        {:error, {:request_failed, reason}}
    end
  end

  defp extract_access_token(%{"access_token" => access_token}) when is_binary(access_token) do
    {:ok, access_token}
  end

  defp extract_access_token(%{"result" => %{"access_token" => access_token}})
       when is_binary(access_token) do
    {:ok, access_token}
  end

  defp extract_access_token(_payload), do: {:error, :invalid_payload}

  defp normalize_profile(payload) when is_map(payload) do
    data = payload["user"] || payload["response"] || payload["result"] || payload

    vk_id =
      data["user_id"] ||
        data["id"] ||
        data["sub"]

    if is_nil(vk_id) do
      {:error, :invalid_payload}
    else
      {:ok,
       %{
         vk_id: normalize_vk_id(vk_id),
         first_name: data["first_name"],
         last_name: data["last_name"],
         avatar_url: data["avatar"],
         phone: data["phone"],
         email: data["email"]
       }}
    end
  end

  defp normalize_profile(_payload), do: {:error, :invalid_payload}

  defp normalize_vk_id(value) when is_integer(value), do: value

  defp normalize_vk_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, _rest} -> integer
      :error -> nil
    end
  end

  defp config_values do
    client_id = System.get_env("VK_ID_CLIENT_ID") || System.get_env("VK_CLIENT_ID")
    client_secret = System.get_env("VK_ID_CLIENT_SECRET") || System.get_env("VK_CLIENT_SECRET")
    base_url = System.get_env("VK_ID_BASE_URL") || "https://id.vk.ru"

    if is_binary(client_id) and client_id != "" and is_binary(client_secret) and
         client_secret != "" do
      {:ok, %{client_id: client_id, client_secret: client_secret, base_url: base_url}}
    else
      {:error, :not_configured}
    end
  end
end
