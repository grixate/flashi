defmodule Flashi.Catalog do
  @moduledoc """
  Catalog, listing lifecycle, and feed presentation helpers.
  """

  import Ecto.Changeset, only: [add_error: 3, change: 2]
  import Ecto.Query, warn: false

  alias Flashi.Catalog.{Category, Listing, ListingRevision, ShareEvent}
  alias Flashi.Moderation
  alias Flashi.Notifications
  alias Flashi.Repo

  @categories [
    %{name: "Электроника", slug: "electronics", icon: "📱", sort_order: 1},
    %{name: "Компьютеры и ноутбуки", slug: "computers", icon: "💻", sort_order: 2},
    %{name: "Телефоны и планшеты", slug: "phones", icon: "📲", sort_order: 3},
    %{name: "Фото и видеотехника", slug: "photo-video", icon: "📷", sort_order: 4},
    %{name: "Аудио и наушники", slug: "audio", icon: "🎧", sort_order: 5},
    %{name: "Игровые приставки", slug: "gaming", icon: "🎮", sort_order: 6},
    %{name: "Одежда и обувь", slug: "clothing", icon: "👕", sort_order: 7},
    %{name: "Детские товары", slug: "kids", icon: "🧸", sort_order: 8},
    %{name: "Мебель", slug: "furniture", icon: "🛋️", sort_order: 9},
    %{name: "Бытовая техника", slug: "appliances", icon: "🔌", sort_order: 10},
    %{name: "Дом и сад", slug: "home-garden", icon: "🏡", sort_order: 11},
    %{name: "Спорт и отдых", slug: "sports", icon: "⚽", sort_order: 12},
    %{name: "Красота и здоровье", slug: "beauty", icon: "💄", sort_order: 13},
    %{name: "Хобби и развлечения", slug: "hobbies", icon: "🎨", sort_order: 14},
    %{name: "Книги и учебники", slug: "books", icon: "📚", sort_order: 15},
    %{name: "Музыкальные инструменты", slug: "music", icon: "🎸", sort_order: 16},
    %{name: "Автозапчасти", slug: "auto-parts", icon: "🔧", sort_order: 17},
    %{name: "Велосипеды и самокаты", slug: "bikes", icon: "🚲", sort_order: 18},
    %{name: "Животные и товары", slug: "pets", icon: "🐾", sort_order: 19},
    %{name: "Другое", slug: "other", icon: "📦", sort_order: 20}
  ]

  @conditions [
    {"Новое", :new},
    {"Как новое", :like_new},
    {"Б/у", :used},
    {"На запчасти", :for_parts}
  ]

  @price_types [
    {"Фиксированная", :fixed},
    {"Торг", :negotiable},
    {"Бесплатно", :free}
  ]

  @share_targets [
    {"Скопировать ссылку", :copy_link},
    {"Telegram", :telegram},
    {"Системный шаринг", :system}
  ]

  @spec category_seed_data() :: list(map())
  def category_seed_data, do: @categories

  @spec schema_modules() :: keyword(module())
  def schema_modules do
    [
      category: Category,
      listing: Listing,
      listing_revision: ListingRevision,
      share_event: ShareEvent
    ]
  end

  @spec list_categories() :: [Category.t()]
  def list_categories do
    Category
    |> order_by(asc: :sort_order)
    |> Repo.all()
  end

  @spec category_options() :: [{String.t(), Ecto.UUID.t()}]
  def category_options do
    Enum.map(list_categories(), &{"#{&1.icon || "•"} #{&1.name}", &1.id})
  end

  @spec condition_options() :: [{String.t(), atom()}]
  def condition_options, do: @conditions

  @spec price_type_options() :: [{String.t(), atom()}]
  def price_type_options, do: @price_types

  @spec share_target_options() :: [{String.t(), atom()}]
  def share_target_options, do: @share_targets

  @spec list_feed_listings(keyword()) :: [Listing.t()]
  def list_feed_listings(opts \\ []) do
    city = Keyword.get(opts, :city, "moscow")
    limit = Keyword.get(opts, :limit, 10)

    Listing
    |> where([listing], listing.status == :active and listing.city == ^city)
    |> order_by([listing],
      desc: listing.boosted,
      asc: listing.expires_at,
      desc: listing.created_at
    )
    |> limit(^limit)
    |> preload([:user, :category])
    |> Repo.all()
  end

  @spec search_listings(String.t(), keyword()) :: [Listing.t()]
  def search_listings(query, opts \\ []) do
    query = query |> to_string() |> String.trim()
    city = Keyword.get(opts, :city, "moscow")

    Listing
    |> where([listing], listing.status == :active and listing.city == ^city)
    |> maybe_filter_query(query)
    |> order_by([listing], desc: listing.created_at)
    |> limit(20)
    |> preload([:user, :category])
    |> Repo.all()
  end

  @spec list_user_listings(Flashi.Accounts.User.t(), keyword()) :: [Listing.t()]
  def list_user_listings(user, opts \\ []) do
    status = Keyword.get(opts, :status)

    Listing
    |> where([listing], listing.user_id == ^user.id)
    |> maybe_filter_status(status)
    |> order_by([listing], desc: listing.created_at)
    |> preload([:category, :user])
    |> Repo.all()
  end

  @spec get_listing(Ecto.UUID.t() | nil) :: Listing.t() | nil
  def get_listing(nil), do: nil

  def get_listing(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} ->
        Listing
        |> preload([:user, :category])
        |> Repo.get(uuid)

      :error ->
        nil
    end
  end

  @spec get_listing!(Ecto.UUID.t()) :: Listing.t()
  def get_listing!(id) do
    Listing
    |> preload([:user, :category])
    |> Repo.get!(id)
  end

  @spec change_listing(Listing.t(), map(), keyword()) :: Ecto.Changeset.t()
  def change_listing(%Listing{} = listing, attrs \\ %{}, opts \\ []) do
    user = Keyword.get(opts, :user)

    attrs =
      attrs
      |> normalize_form_attrs()
      |> maybe_put_user_id(user)

    Listing.changeset(listing, attrs)
  end

  @spec create_listing(Flashi.Accounts.User.t(), map()) ::
          {:ok, Listing.t()} | {:error, Ecto.Changeset.t()}
  def create_listing(user, attrs) do
    attrs =
      attrs
      |> normalize_listing_attrs()
      |> maybe_put_user_id(user)
      |> Map.put("city", normalize_city(attrs["city"] || attrs[:city] || user.city))
      |> Map.put_new("district", attrs["district"] || attrs[:district] || user.district)

    %Listing{}
    |> Listing.changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, listing} ->
        enqueue_moderation(listing)
        {:ok, listing}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  @spec update_listing_price(Listing.t(), map(), keyword()) ::
          {:ok, Listing.t()}
          | {:error, Ecto.Changeset.t()}
          | {:error, :forbidden | :listing_not_editable}
  def update_listing_price(%Listing{} = listing, attrs, opts \\ []) do
    actor = Keyword.get(opts, :actor)

    cond do
      actor && actor.id != listing.user_id ->
        {:error, :forbidden}

      not editable_listing_status?(listing.status) ->
        {:error, :listing_not_editable}

      true ->
        normalized_attrs = normalize_price_update_attrs(attrs)
        validation = validate_price_update(normalized_attrs)

        if validation.valid? do
          listing
          |> change(%{price: Ecto.Changeset.get_field(validation, :price)})
          |> Repo.update()
        else
          {:error, %{validation | action: :validate}}
        end
    end
  end

  @spec change_listing_revision(Listing.t(), map()) :: Ecto.Changeset.t()
  def change_listing_revision(%Listing{} = listing, attrs \\ %{}) do
    normalized_attrs = normalize_form_attrs(attrs)

    attrs =
      normalized_attrs
      |> Map.merge(%{
        "listing_id" => listing.id,
        "title" => Map.get(normalized_attrs, "title", listing.title),
        "description" => Map.get(normalized_attrs, "description", listing.description)
      })

    %ListingRevision{}
    |> ListingRevision.changeset(attrs)
  end

  @spec submit_listing_revision(Listing.t(), map(), keyword()) ::
          {:ok, ListingRevision.t()}
          | {:error, Ecto.Changeset.t()}
          | {:error, :forbidden | :listing_not_editable}
  def submit_listing_revision(%Listing{} = listing, attrs, opts \\ []) do
    actor = Keyword.get(opts, :actor)
    changeset = change_listing_revision(listing, attrs)

    cond do
      actor && actor.id != listing.user_id ->
        {:error, :forbidden}

      listing.status != :active ->
        {:error, :listing_not_editable}

      revision_unchanged?(listing, changeset) ->
        {:error, add_error(changeset, :title, "Нет изменений для повторной модерации")}

      true ->
        case Repo.insert(changeset) do
          {:ok, revision} ->
            enqueue_listing_revision_moderation(revision)
            {:ok, revision}

          {:error, revision_changeset} ->
            {:error, revision_changeset}
        end
    end
  end

  @spec track_listing_view(Listing.t(), keyword()) :: {:ok, Listing.t()}
  def track_listing_view(%Listing{} = listing, opts \\ []) do
    viewer = Keyword.get(opts, :viewer)

    if listing.status == :active and not owner?(viewer, listing) do
      from(listing_record in Listing, where: listing_record.id == ^listing.id)
      |> Repo.update_all(inc: [view_count: 1])

      {:ok, get_listing!(listing.id)}
    else
      {:ok, listing}
    end
  end

  @spec record_share_event(Listing.t(), atom() | String.t(), keyword()) ::
          {:ok, Listing.t()} | {:error, :invalid_target | :listing_not_shareable}
  def record_share_event(%Listing{} = listing, target, opts \\ []) do
    actor = Keyword.get(opts, :actor)
    normalized_target = normalize_share_target(target)

    cond do
      is_nil(normalized_target) ->
        {:error, :invalid_target}

      not shareable_listing_status?(listing.status) ->
        {:error, :listing_not_shareable}

      true ->
        Repo.transaction(fn ->
          %ShareEvent{}
          |> ShareEvent.changeset(%{
            listing_id: listing.id,
            user_id: actor && actor.id,
            target: normalized_target
          })
          |> Repo.insert!()

          from(listing_record in Listing, where: listing_record.id == ^listing.id)
          |> Repo.update_all(inc: [share_count: 1])

          get_listing!(listing.id)
        end)
    end
  end

  @spec repost_listing(Listing.t(), keyword()) ::
          {:ok, Listing.t()} | {:error, :forbidden | :listing_not_repostable | Ecto.Changeset.t()}
  def repost_listing(%Listing{} = listing, opts \\ []) do
    actor = Keyword.get(opts, :actor)

    cond do
      actor && actor.id != listing.user_id ->
        {:error, :forbidden}

      listing.status != :expired ->
        {:error, :listing_not_repostable}

      true ->
        root_original_listing_id = listing.original_listing_id || listing.id

        attrs = %{
          user_id: listing.user_id,
          category_id: listing.category_id,
          title: listing.title,
          description: listing.description,
          price: listing.price,
          price_type: listing.price_type,
          condition: listing.condition,
          currency: listing.currency,
          city: normalize_city(listing.city),
          district: listing.district,
          latitude: listing.latitude,
          longitude: listing.longitude,
          media: listing.media || [],
          has_video: listing.has_video,
          original_listing_id: root_original_listing_id
        }

        case Repo.transaction(fn ->
               from(listing_record in Listing, where: listing_record.id == ^listing.id)
               |> Repo.update_all(inc: [repost_count: 1])

               %Listing{}
               |> Listing.changeset(attrs)
               |> Repo.insert()
             end) do
          {:ok, {:ok, reposted_listing}} ->
            enqueue_moderation(reposted_listing)
            {:ok, get_listing!(reposted_listing.id)}

          {:ok, {:error, changeset}} ->
            {:error, changeset}

          {:error, changeset} ->
            {:error, changeset}
        end
    end
  end

  @spec get_listing_revision(Ecto.UUID.t() | nil) :: ListingRevision.t() | nil
  def get_listing_revision(nil), do: nil

  def get_listing_revision(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> Repo.get(ListingRevision, uuid)
      :error -> nil
    end
  end

  @spec get_latest_listing_revision(Listing.t() | Ecto.UUID.t() | nil) ::
          ListingRevision.t() | nil
  def get_latest_listing_revision(nil), do: nil

  def get_latest_listing_revision(%Listing{id: listing_id}) do
    get_latest_listing_revision(listing_id)
  end

  def get_latest_listing_revision(listing_id) do
    ListingRevision
    |> where([revision], revision.listing_id == ^listing_id)
    |> order_by([revision], desc: revision.inserted_at)
    |> limit(1)
    |> Repo.one()
  end

  @spec moderate_listing(Listing.t()) :: {:ok, Listing.t()} | {:error, Ecto.Changeset.t()}
  def moderate_listing(%Listing{} = listing) do
    if listing.status != :pending_moderation do
      {:ok, listing}
    else
      moderation_result = moderation_result_for(listing)

      if moderation_result.decision == :flagged do
        listing
        |> change(%{
          status: :flagged,
          moderation_result: moderation_result_payload(moderation_result),
          moderation_risk_score: moderation_result.risk_score
        })
        |> Repo.update()
        |> case do
          {:ok, updated_listing} ->
            _ = Notifications.notify_listing_flagged(updated_listing)
            {:ok, updated_listing}

          {:error, changeset} ->
            {:error, changeset}
        end
      else
        approve_listing(listing, moderation_result)
      end
    end
  end

  @spec moderate_listing_revision(ListingRevision.t()) ::
          {:ok, ListingRevision.t()} | {:error, Ecto.Changeset.t()} | {:error, :listing_missing}
  def moderate_listing_revision(%ListingRevision{} = revision) do
    if revision.status != :pending_moderation do
      {:ok, revision}
    else
      case get_listing(revision.listing_id) do
        nil ->
          {:error, :listing_missing}

        listing ->
          moderation_result = moderation_result_for(revision)
          moderation_payload = moderation_result_payload(moderation_result)

          if moderation_result.decision == :flagged do
            revision
            |> change(%{status: :rejected, moderation_result: moderation_payload})
            |> Repo.update()
            |> case do
              {:ok, updated_revision} ->
                _ = Notifications.notify_listing_revision_rejected(listing, updated_revision)
                {:ok, updated_revision}

              {:error, changeset} ->
                {:error, changeset}
            end
          else
            Repo.transaction(fn ->
              case listing
                   |> change(%{
                     title: revision.title,
                     description: revision.description
                   })
                   |> Repo.update() do
                {:ok, updated_listing} ->
                  case revision
                       |> change(%{status: :approved, moderation_result: moderation_payload})
                       |> Repo.update() do
                    {:ok, updated_revision} -> {updated_listing, updated_revision}
                    {:error, revision_changeset} -> Repo.rollback(revision_changeset)
                  end

                {:error, listing_changeset} ->
                  Repo.rollback(listing_changeset)
              end
            end)
            |> case do
              {:ok, {updated_listing, updated_revision}} ->
                _ =
                  Notifications.notify_listing_revision_approved(
                    updated_listing,
                    updated_revision
                  )

                {:ok, updated_revision}

              {:error, changeset} ->
                {:error, changeset}
            end
          end
      end
    end
  end

  @spec expire_listing(Listing.t()) :: {:ok, Listing.t()} | {:error, Ecto.Changeset.t()}
  def expire_listing(%Listing{} = listing) do
    cond do
      listing.status == :active ->
        listing
        |> change(%{status: :expired, boosted: false, boosted_until: nil})
        |> Repo.update()
        |> case do
          {:ok, updated_listing} ->
            _ = Notifications.notify_listing_expired(updated_listing)
            {:ok, updated_listing}

          {:error, changeset} ->
            {:error, changeset}
        end

      listing.status == :expired and (listing.boosted || not is_nil(listing.boosted_until)) ->
        listing
        |> change(%{boosted: false, boosted_until: nil})
        |> Repo.update()

      true ->
        {:ok, listing}
    end
  end

  @spec listing_card(Listing.t()) :: map()
  def listing_card(%Listing{} = listing) do
    category_slug =
      if Ecto.assoc_loaded?(listing.category) && listing.category,
        do: listing.category.slug,
        else: "other"

    seller = if Ecto.assoc_loaded?(listing.user), do: listing.user, else: nil

    %{
      id: listing.id,
      title: listing.title,
      condition: condition_label(listing.condition),
      price: format_price(listing.price, listing.price_type),
      location: location_label(listing),
      timer: countdown_label(listing),
      badge: badge_label(listing),
      status: listing.status,
      image_url: category_placeholder_url(category_slug),
      seller_name: (seller && seller.display_name) || "Продавец",
      seller_rating: seller && seller.average_rating,
      seller_initials: seller_initials(seller)
    }
  end

  @doc "Returns a stock placeholder image URL for a given category slug."
  @spec category_placeholder_url(String.t()) :: String.t()
  def category_placeholder_url(slug) do
    query =
      case slug do
        "electronics" -> "electronics+gadgets"
        "computers" -> "laptop+computer"
        "phones" -> "smartphone"
        "photo-video" -> "camera+photography"
        "audio" -> "headphones+audio"
        "gaming" -> "gaming+console"
        "clothing" -> "clothing+fashion"
        "kids" -> "kids+toys"
        "furniture" -> "furniture+chair"
        "appliances" -> "home+appliance"
        "home-garden" -> "home+garden"
        "sports" -> "sports+outdoor"
        "beauty" -> "beauty+cosmetics"
        "hobbies" -> "hobby+craft"
        "books" -> "books+reading"
        "music" -> "musical+instrument"
        "auto-parts" -> "auto+parts"
        "bikes" -> "bicycle+scooter"
        "pets" -> "pets+animals"
        _ -> "marketplace+items"
      end

    "https://source.unsplash.com/400x700/?#{query}"
  end

  defp seller_initials(nil), do: "?"

  defp seller_initials(%{display_name: name}) when is_binary(name) and name != "" do
    name
    |> String.split(~r/\s+/, parts: 2)
    |> Enum.map(&String.first/1)
    |> Enum.join()
    |> String.upcase()
  end

  defp seller_initials(_), do: "?"

  @spec format_price(integer() | nil, atom() | nil) :: String.t()
  def format_price(_price, :free), do: "Бесплатно"
  def format_price(nil, _price_type), do: "—"

  def format_price(price, _price_type) when is_integer(price) do
    rubles = div(price, 100)

    rubles
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/.{3}(?=.)/, "\\0 ")
    |> String.reverse()
    |> Kernel.<>(" ₽")
  end

  @spec condition_label(atom() | nil) :: String.t()
  def condition_label(:new), do: "Новое"
  def condition_label(:like_new), do: "Как новое"
  def condition_label(:used), do: "Б/у"
  def condition_label(:for_parts), do: "На запчасти"
  def condition_label(_), do: "Без состояния"

  @spec location_label(Listing.t()) :: String.t()
  def location_label(listing) do
    [display_city(listing.city), listing.district]
    |> Enum.filter(&(&1 not in [nil, ""]))
    |> Enum.join(", ")
  end

  @spec countdown_label(Listing.t()) :: String.t()
  def countdown_label(%Listing{status: :pending_moderation}), do: "Проверяется"
  def countdown_label(%Listing{status: :flagged}), do: "На ручной проверке"
  def countdown_label(%Listing{status: :expired}), do: "Объявление истекло"
  def countdown_label(%Listing{expires_at: nil}), do: "Ожидает запуска"

  def countdown_label(%Listing{expires_at: expires_at}) do
    seconds = DateTime.diff(expires_at, DateTime.utc_now(), :second)

    cond do
      seconds <= 0 ->
        "Объявление истекло"

      seconds < 3600 ->
        minutes = div(seconds, 60)
        "Осталось #{minutes}м"

      true ->
        hours = div(seconds, 3600)
        minutes = div(rem(seconds, 3600), 60)
        "Осталось #{hours}ч #{minutes}м"
    end
  end

  @spec badge_label(Listing.t()) :: String.t()
  def badge_label(%Listing{status: :pending_moderation}), do: "Модерация"
  def badge_label(%Listing{boosted: true}), do: "Продвигается"

  def badge_label(%Listing{expires_at: expires_at}) when not is_nil(expires_at) do
    if DateTime.diff(expires_at, DateTime.utc_now(), :second) <= 7200 do
      "Скоро истечёт"
    else
      "Свежая карточка"
    end
  end

  def badge_label(_listing), do: "Свежая карточка"

  defp maybe_filter_query(queryable, ""), do: queryable

  defp maybe_filter_query(queryable, query) do
    wildcard = "%#{query}%"

    where(
      queryable,
      [listing],
      ilike(listing.title, ^wildcard) or ilike(listing.description, ^wildcard)
    )
  end

  defp maybe_filter_status(queryable, nil), do: queryable

  defp maybe_filter_status(queryable, status) do
    where(queryable, [listing], listing.status == ^status)
  end

  defp normalize_form_attrs(attrs) do
    attrs
    |> Enum.into(%{}, fn {key, value} ->
      {to_string(key), value}
    end)
    |> normalize_text_field("title")
    |> normalize_text_field("description")
    |> normalize_text_field("district")
    |> normalize_text_field("city")
  end

  defp normalize_listing_attrs(attrs) do
    attrs
    |> normalize_form_attrs()
    |> normalize_price()
    |> normalize_free_price()
  end

  defp normalize_price_update_attrs(attrs) do
    attrs
    |> normalize_form_attrs()
    |> normalize_price()
    |> normalize_free_price()
  end

  defp validate_price_update(attrs) do
    {%{}, %{price: :integer}}
    |> Ecto.Changeset.cast(%{price: attrs["price"]}, [:price])
    |> Ecto.Changeset.validate_required([:price])
    |> Ecto.Changeset.validate_number(:price, greater_than_or_equal_to: 0)
  end

  defp revision_unchanged?(listing, changeset) do
    Ecto.Changeset.get_field(changeset, :title) == listing.title and
      Ecto.Changeset.get_field(changeset, :description) == listing.description
  end

  defp editable_listing_status?(status), do: status in [:pending_moderation, :active, :flagged]
  defp shareable_listing_status?(status), do: status in [:pending_moderation, :active, :expired]

  defp owner?(nil, _listing), do: false
  defp owner?(viewer, listing), do: viewer.id == listing.user_id

  defp normalize_share_target(target) when is_atom(target) do
    if target in Keyword.values(@share_targets), do: target, else: nil
  end

  defp normalize_share_target(target) when is_binary(target) do
    case String.trim(target) do
      "copy_link" -> :copy_link
      "telegram" -> :telegram
      "system" -> :system
      "vk_wall" -> :vk_wall
      "vk_story" -> :vk_story
      "whatsapp" -> :whatsapp
      _ -> nil
    end
  end

  defp normalize_share_target(_target), do: nil

  defp normalize_text_field(attrs, key) do
    update_in(attrs[key], fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
  end

  defp normalize_price(attrs) do
    update_in(attrs["price"], fn
      value when is_binary(value) ->
        value
        |> String.trim()
        |> case do
          "" ->
            nil

          trimmed ->
            trimmed
            |> String.replace(~r/[^\d]/, "")
            |> case do
              "" -> nil
              digits -> String.to_integer(digits) * 100
            end
        end

      value when is_integer(value) ->
        value * 100

      value ->
        value
    end)
  end

  defp normalize_free_price(%{"price_type" => "free"} = attrs), do: Map.put(attrs, "price", 0)
  defp normalize_free_price(%{"price_type" => :free} = attrs), do: Map.put(attrs, "price", 0)
  defp normalize_free_price(attrs), do: attrs

  defp maybe_put_user_id(attrs, nil), do: attrs
  defp maybe_put_user_id(attrs, user), do: Map.put(attrs, "user_id", user.id)

  defp moderation_result_for(listing) do
    Moderation.analyze_listing_content(%{
      title: listing.title,
      description: listing.description
    })
  end

  defp moderation_result_payload(result) do
    %{
      "decision" => Atom.to_string(result.decision),
      "keyword_flags" => result.keyword_flags,
      "reasons" => result.reasons,
      "risk_level" => Atom.to_string(result.risk_level),
      "risk_score" => Decimal.to_string(result.risk_score, :normal),
      "signals" => result.signals,
      "source" => "auto_heuristics"
    }
  end

  defp approve_listing(listing, moderation_result) do
    approved_at = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    expires_at = DateTime.add(approved_at, 86_400, :second)

    listing
    |> change(%{
      status: :active,
      approved_at: approved_at,
      expires_at: expires_at,
      moderation_result: moderation_result_payload(moderation_result),
      moderation_risk_score: moderation_result.risk_score
    })
    |> Repo.update()
    |> case do
      {:ok, updated_listing} ->
        enqueue_expiration(updated_listing, expires_at)
        approved_listing = get_listing!(updated_listing.id)
        _ = Notifications.notify_listing_approved(approved_listing)
        _ = Notifications.notify_followers_about_listing(approved_listing)
        _ = Notifications.notify_saved_search_matches(approved_listing)
        {:ok, updated_listing}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  defp enqueue_moderation(listing) do
    %{listing_id: listing.id}
    |> Flashi.Workers.ModerateListing.new()
    |> Oban.insert()

    :ok
  end

  defp enqueue_listing_revision_moderation(revision) do
    %{listing_revision_id: revision.id}
    |> Flashi.Workers.ModerateListingRevision.new()
    |> Oban.insert()

    :ok
  end

  defp enqueue_expiration(listing, expires_at) do
    if inline_oban_testing?() and DateTime.compare(expires_at, DateTime.utc_now()) == :gt do
      :ok
    else
      %{listing_id: listing.id}
      |> Flashi.Workers.ExpireListing.new(scheduled_at: expires_at)
      |> Oban.insert()
    end

    :ok
  end

  defp inline_oban_testing? do
    Application.get_env(:flashi, Oban, [])[:testing] == :inline
  end

  defp normalize_city(nil), do: "moscow"

  defp normalize_city(city) do
    city
    |> to_string()
    |> String.trim()
    |> String.downcase()
    |> case do
      "" -> "moscow"
      normalized -> normalized
    end
  end

  defp display_city("moscow"), do: "Москва"
  defp display_city(city) when is_binary(city), do: String.capitalize(city)
  defp display_city(_), do: "Москва"
end
