defmodule Flashi.Catalog do
  @moduledoc """
  Catalog and discovery helpers for listings, categories,
  and feed presentation.
  """

  alias Flashi.Catalog.{Category, Listing, ListingRevision, ShareEvent}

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

  @preview_feed [
    %{
      id: "preview-1",
      title: "iPhone 15 Pro Max 256GB",
      condition: "Как новое",
      price: "89 000 ₽",
      location: "Москва, Пресненский",
      timer: "Осталось 14ч 23м",
      badge: "Видео • 3x охват"
    },
    %{
      id: "preview-2",
      title: "DJI Osmo Pocket 3",
      condition: "Б/у",
      price: "47 500 ₽",
      location: "Москва, Тверской",
      timer: "Осталось 2ч 08м",
      badge: "Скоро истечёт"
    },
    %{
      id: "preview-3",
      title: "Sony WH-1000XM5",
      condition: "Новое",
      price: "24 900 ₽",
      location: "Москва, Хамовники",
      timer: "Осталось 19ч 52м",
      badge: "Продвигается"
    }
  ]

  @spec category_seed_data() :: list(map())
  def category_seed_data, do: @categories

  @spec preview_feed_cards() :: list(map())
  def preview_feed_cards, do: @preview_feed

  @spec schema_modules() :: keyword(module())
  def schema_modules do
    [
      category: Category,
      listing: Listing,
      listing_revision: ListingRevision,
      share_event: ShareEvent
    ]
  end
end
