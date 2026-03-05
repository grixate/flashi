defmodule Flashi.Accounts do
  @moduledoc """
  Accounts, authentication, and user profile helpers.
  """

  import Ecto.Query, warn: false

  alias Flashi.Accounts.{EmailAuthToken, User}
  alias Flashi.Repo
  alias Swoosh.Email

  @magic_link_ttl_minutes 15

  @notification_defaults %{
    "messages" => %{"enabled" => true, "muted" => false},
    "listing_updates" => %{"enabled" => true},
    "deal_updates" => %{"enabled" => true},
    "saved_searches" => %{"enabled" => true},
    "seller_follows" => %{"enabled" => true},
    "marketing" => %{"enabled" => false}
  }

  @identity_tiers [
    %{id: "tier_1", title: "Tier 1", description: "VK ID or email magic link"},
    %{id: "tier_2", title: "Tier 2", description: "Tier 1 plus verified phone"},
    %{id: "tier_3", title: "Tier 3", description: "Tier 2 plus document verification"}
  ]

  @spec default_notification_preferences() :: map()
  def default_notification_preferences, do: @notification_defaults

  @spec identity_tiers() :: list(map())
  def identity_tiers, do: @identity_tiers

  @spec admin_login_enabled?() :: boolean()
  def admin_login_enabled? do
    Mix.env() != :prod or System.get_env("ADMIN_LOGIN_ENABLED") in ~w(1 true TRUE)
  end

  @spec get_user(Ecto.UUID.t() | nil) :: User.t() | nil
  def get_user(nil), do: nil

  def get_user(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> Repo.get(User, uuid)
      :error -> nil
    end
  end

  @spec get_user_by_email(String.t() | nil) :: User.t() | nil
  def get_user_by_email(nil), do: nil

  def get_user_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: normalize_email(email))
  end

  @spec get_user_by_vk_id(integer() | nil) :: User.t() | nil
  def get_user_by_vk_id(nil), do: nil
  def get_user_by_vk_id(vk_id), do: Repo.get_by(User, vk_id: vk_id)

  @spec create_email_login_token(String.t()) ::
          {:ok, String.t()} | {:error, :invalid_email | Ecto.Changeset.t()}
  def create_email_login_token(email) when is_binary(email) do
    with {:ok, normalized_email} <- validate_email(email) do
      raw_token = generate_raw_token()
      expires_at = DateTime.add(DateTime.utc_now(), @magic_link_ttl_minutes * 60, :second)

      attrs = %{
        email: normalized_email,
        token_hash: hash_token(raw_token),
        expires_at: expires_at
      }

      %EmailAuthToken{}
      |> EmailAuthToken.changeset(attrs)
      |> Repo.insert()
      |> case do
        {:ok, _token} -> {:ok, raw_token}
        {:error, changeset} -> {:error, changeset}
      end
    end
  end

  @spec deliver_magic_link_email(String.t(), String.t()) ::
          :ok | {:error, term()}
  def deliver_magic_link_email(email, verification_url) do
    message =
      Email.new()
      |> Email.to(email)
      |> Email.from({"Flashi", "no-reply@flashi.local"})
      |> Email.subject("Ссылка для входа в Flashi")
      |> Email.text_body("""
      Перейдите по ссылке, чтобы войти в Flashi:

      #{verification_url}

      Ссылка действует #{@magic_link_ttl_minutes} минут.
      """)
      |> Email.html_body("""
      <p>Перейдите по ссылке, чтобы войти в <strong>Flashi</strong>:</p>
      <p><a href="#{verification_url}">Войти</a></p>
      <p>Ссылка действует #{@magic_link_ttl_minutes} минут.</p>
      """)

    case Flashi.Mailer.deliver(message) do
      {:ok, _response} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @spec consume_email_login_token(String.t()) ::
          {:ok, User.t(), :created | :existing} | {:error, :invalid_or_expired}
  def consume_email_login_token(raw_token) when is_binary(raw_token) do
    now = DateTime.utc_now()
    token_hash = hash_token(raw_token)

    Repo.transaction(fn ->
      token =
        from(t in EmailAuthToken,
          where: t.token_hash == ^token_hash,
          where: is_nil(t.used_at),
          where: t.expires_at > ^now,
          lock: "FOR UPDATE"
        )
        |> Repo.one()

      if token == nil do
        Repo.rollback(:invalid_or_expired)
      end

      {:ok, _used_token} =
        token
        |> Ecto.Changeset.change(used_at: now)
        |> Repo.update()

      ensure_email_user(token.email)
    end)
    |> case do
      {:ok, {user, state}} -> {:ok, user, state}
      {:error, :invalid_or_expired} -> {:error, :invalid_or_expired}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec upsert_vk_user(map()) ::
          {:ok, User.t(), :created | :existing} | {:error, Ecto.Changeset.t()}
  def upsert_vk_user(attrs) when is_map(attrs) do
    vk_id = attrs[:vk_id] || attrs["vk_id"]
    first_name = attrs[:first_name] || attrs["first_name"]
    last_name = attrs[:last_name] || attrs["last_name"]
    avatar_url = attrs[:avatar_url] || attrs["avatar_url"]
    phone = attrs[:phone] || attrs["phone"]
    email = attrs[:email] || attrs["email"]

    base_attrs = %{
      vk_id: vk_id,
      email: maybe_normalize_email(email),
      display_name: build_vk_display_name(first_name, last_name, vk_id),
      first_name: first_name,
      last_name: last_name,
      avatar_url: avatar_url,
      phone: phone,
      city: "moscow",
      last_active_at: DateTime.utc_now(),
      notification_preferences: default_notification_preferences()
    }

    case get_user_by_vk_id(vk_id) do
      nil ->
        %User{}
        |> User.changeset(base_attrs)
        |> Repo.insert()
        |> case do
          {:ok, user} -> {:ok, user, :created}
          {:error, changeset} -> {:error, changeset}
        end

      user ->
        user
        |> User.changeset(base_attrs)
        |> Repo.update()
        |> case do
          {:ok, updated_user} -> {:ok, updated_user, :existing}
          {:error, changeset} -> {:error, changeset}
        end
    end
  end

  @spec get_or_create_dev_user(String.t(), map()) :: {:ok, User.t()} | {:error, Ecto.Changeset.t()}
  def get_or_create_dev_user(email, attrs) when is_binary(email) do
    case get_user_by_email(email) do
      nil ->
        %User{}
        |> User.changeset(
          Map.merge(
            %{
              email: email,
              city: "moscow",
              last_active_at: DateTime.utc_now(),
              notification_preferences: default_notification_preferences()
            },
            attrs
          )
        )
        |> Repo.insert()

      user ->
        user
        |> User.changeset(%{last_active_at: DateTime.utc_now()})
        |> Repo.update()
    end
  end

  @spec get_or_create_admin_user() :: {:ok, User.t()} | {:error, Ecto.Changeset.t()}
  def get_or_create_admin_user do
    case get_user_by_email("admin@flashi.local") do
      nil ->
        %User{}
        |> User.changeset(%{
          email: "admin@flashi.local",
          display_name: "Администратор",
          city: "moscow",
          role: :admin,
          last_active_at: DateTime.utc_now(),
          notification_preferences: default_notification_preferences()
        })
        |> Repo.insert()

      user ->
        user
        |> User.changeset(%{role: :admin, last_active_at: DateTime.utc_now()})
        |> Repo.update()
    end
  end

  @spec update_user_theme(User.t(), :dark | :light | String.t()) ::
          {:ok, User.t()} | {:error, Ecto.Changeset.t() | :invalid_theme}
  def update_user_theme(%User{} = user, theme) do
    case normalize_theme(theme) do
      {:ok, normalized_theme} ->
        user
        |> User.changeset(%{theme: normalized_theme})
        |> Repo.update()

      :error ->
        {:error, :invalid_theme}
    end
  end

  @spec update_notification_preference(User.t(), atom() | String.t(), boolean()) ::
          {:ok, User.t()} | {:error, Ecto.Changeset.t() | :invalid_preference}
  def update_notification_preference(%User{} = user, key, enabled) when is_boolean(enabled) do
    normalized_key = to_string(key)

    case Map.get(@notification_defaults, normalized_key) do
      nil ->
        {:error, :invalid_preference}

      default_group ->
        current_preferences = merged_notification_preferences(user)

        updated_group =
          current_preferences
          |> Map.get(normalized_key, default_group)
          |> Map.merge(default_group)
          |> Map.put("enabled", enabled)

        user
        |> User.changeset(%{
          notification_preferences: Map.put(current_preferences, normalized_key, updated_group)
        })
        |> Repo.update()
    end
  end

  @spec notification_enabled?(User.t() | nil, atom() | String.t()) :: boolean()
  def notification_enabled?(nil, _key), do: false

  def notification_enabled?(%User{} = user, key) do
    normalized_key = to_string(key)
    default_group = Map.get(@notification_defaults, normalized_key, %{"enabled" => true})

    group =
      user
      |> merged_notification_preferences()
      |> Map.get(normalized_key, default_group)

    Map.get(group, "enabled", Map.get(default_group, "enabled", true)) == true
  end

  @spec update_user_profile(User.t(), map()) :: {:ok, User.t()} | {:error, Ecto.Changeset.t()}
  def update_user_profile(%User{} = user, attrs) do
    sanitized_attrs =
      attrs
      |> Map.take(["display_name", "city", "district"])
      |> Enum.into(%{}, fn {key, value} ->
        {String.to_existing_atom(key), normalize_profile_value(value)}
      end)
      |> Map.put(:last_active_at, DateTime.utc_now())

    user
    |> User.changeset(sanitized_attrs)
    |> Repo.update()
  end

  defp ensure_email_user(email) do
    now = DateTime.utc_now()

    case get_user_by_email(email) do
      nil ->
        attrs = %{
          email: email,
          display_name: default_display_name(email),
          city: "moscow",
          last_active_at: now,
          notification_preferences: default_notification_preferences()
        }

        case %User{} |> User.changeset(attrs) |> Repo.insert() do
          {:ok, user} -> {user, :created}
          {:error, changeset} -> Repo.rollback(changeset)
        end

      user ->
        case user |> User.changeset(%{last_active_at: now}) |> Repo.update() do
          {:ok, updated_user} -> {updated_user, :existing}
          {:error, changeset} -> Repo.rollback(changeset)
        end
    end
  end

  defp merged_notification_preferences(%User{} = user) do
    user_preferences = user.notification_preferences || %{}

    Enum.reduce(@notification_defaults, @notification_defaults, fn {key, default_group}, acc ->
      merged_group =
        case Map.get(user_preferences, key) do
          group when is_map(group) -> Map.merge(default_group, stringify_keys(group))
          _ -> default_group
        end

      Map.put(acc, key, merged_group)
    end)
  end

  defp stringify_keys(map) do
    Enum.into(map, %{}, fn {key, value} -> {to_string(key), value} end)
  end

  defp validate_email(email) do
    normalized = normalize_email(email)

    if Regex.match?(~r/^[^\s]+@[^\s]+\.[^\s]+$/, normalized) do
      {:ok, normalized}
    else
      {:error, :invalid_email}
    end
  end

  defp maybe_normalize_email(nil), do: nil

  defp maybe_normalize_email(email) when is_binary(email) do
    normalize_email(email)
  end

  defp normalize_email(email) do
    email
    |> String.trim()
    |> String.downcase()
  end

  defp default_display_name(email) do
    email
    |> String.split("@")
    |> List.first()
    |> String.replace(~r/[^a-z0-9._-]/i, "")
    |> case do
      "" -> "Пользователь"
      local_part -> local_part
    end
  end

  defp build_vk_display_name(first_name, last_name, vk_id) do
    [first_name, last_name]
    |> Enum.filter(&(&1 not in [nil, ""]))
    |> Enum.join(" ")
    |> case do
      "" when is_integer(vk_id) -> "Пользователь VK #{vk_id}"
      "" -> "Пользователь VK"
      display_name -> display_name
    end
  end

  defp normalize_profile_value(value) when is_binary(value), do: String.trim(value)
  defp normalize_profile_value(value), do: value

  defp generate_raw_token do
    32
    |> :crypto.strong_rand_bytes()
    |> Base.url_encode64(padding: false)
  end

  defp hash_token(raw_token) do
    :sha256
    |> :crypto.hash(raw_token)
    |> Base.encode16(case: :lower)
  end

  defp normalize_theme(theme) when theme in [:dark, :light], do: {:ok, theme}

  defp normalize_theme(theme) when is_binary(theme) do
    case String.downcase(theme) do
      "dark" -> {:ok, :dark}
      "light" -> {:ok, :light}
      _ -> :error
    end
  end

  defp normalize_theme(_theme), do: :error
end
