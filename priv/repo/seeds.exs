alias Flashi.Accounts
alias Flashi.Accounts.User
alias Flashi.Catalog
alias Flashi.Catalog.Category
alias Flashi.Repo

now = DateTime.utc_now() |> DateTime.truncate(:second)
listing_now = DateTime.to_naive(now)

Repo.insert_all(
  Category,
  Enum.map(Catalog.category_seed_data(), fn attrs ->
    Map.merge(attrs, %{
      id: Ecto.UUID.generate(),
      inserted_at: now
    })
  end),
  on_conflict: {:replace_all_except, [:id]},
  conflict_target: [:slug]
)

seller =
  Repo.get_by(User, email: "seller@flashi.local") ||
    Repo.insert!(%User{
      email: "seller@flashi.local",
      display_name: "Алексей",
      first_name: "Алексей",
      city: "moscow",
      district: "Пресненский",
      theme: :dark,
      last_active_at: now,
      notification_preferences: Accounts.default_notification_preferences()
    })

buyer =
  Repo.get_by(User, email: "buyer@flashi.local") ||
    Repo.insert!(%User{
      email: "buyer@flashi.local",
      display_name: "Мария",
      first_name: "Мария",
      city: "moscow",
      district: "Тверской",
      theme: :dark,
      last_active_at: now,
      notification_preferences: Accounts.default_notification_preferences()
    })

greg =
  Repo.get_by(User, email: "greg@flashi.local") ||
    Repo.insert!(%User{
      email: "greg@flashi.local",
      display_name: "Greg Mikkelsen",
      first_name: "Greg",
      last_name: "Mikkelsen",
      city: "moscow",
      district: "Хамовники",
      theme: :dark,
      last_active_at: now,
      notification_preferences: Accounts.default_notification_preferences()
    })

elza =
  Repo.get_by(User, email: "elza@flashi.local") ||
    Repo.insert!(%User{
      email: "elza@flashi.local",
      display_name: "Elza Chicory",
      first_name: "Elza",
      last_name: "Chicory",
      city: "moscow",
      district: "Арбат",
      theme: :dark,
      last_active_at: now,
      notification_preferences: Accounts.default_notification_preferences()
    })

phone_category = Repo.get_by!(Category, slug: "phones")
electronics_category = Repo.get_by!(Category, slug: "electronics")
computers_category = Repo.get_by!(Category, slug: "computers")
photo_video_category = Repo.get_by!(Category, slug: "photo-video")
audio_category = Repo.get_by!(Category, slug: "audio")
clothing_category = Repo.get_by!(Category, slug: "clothing")
kids_category = Repo.get_by!(Category, slug: "kids")
home_garden_category = Repo.get_by!(Category, slug: "home-garden")
sports_category = Repo.get_by!(Category, slug: "sports")
books_category = Repo.get_by!(Category, slug: "books")
music_category = Repo.get_by!(Category, slug: "music")
bikes_category = Repo.get_by!(Category, slug: "bikes")

existing_listing_count =
  case Ecto.Adapters.SQL.query(Repo, "SELECT count(*)::bigint FROM listings", []) do
    {:ok, %{rows: [[count]]}} -> count
    _ -> 0
  end

if existing_listing_count == 0 do
  Repo.insert_all("listings", [
    # ── Greg Mikkelsen (5 listings) ─────────────────────────────────────
    %{
      id: Ecto.UUID.generate(),
      user_id: greg.id,
      category_id: computers_category.id,
      title: "MacBook Pro 16\" M3 Pro, 18/512 GB",
      description:
        "Space Black. Куплен в декабре 2023, использовался аккуратно. " <>
          "Состояние идеальное, царапин нет. Коробка и все аксессуары в комплекте. " <>
          "Гарантия до конца 2024 года.",
      price: 18_500_000,
      price_type: "negotiable",
      condition: "like_new",
      currency: "RUB",
      city: "moscow",
      district: "Хамовники",
      media: [
        %{
          "type" => "photo",
          "thumbnail_url" =>
            "https://picsum.photos/seed/macbook-pro-greg/800/500"
        }
      ],
      has_video: false,
      status: "active",
      boosted: true,
      view_count: 214,
      message_count: 12,
      share_count: 8,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400 * 28, :second),
      created_at: listing_now,
      updated_at: listing_now
    },
    %{
      id: Ecto.UUID.generate(),
      user_id: greg.id,
      category_id: photo_video_category.id,
      title: "Canon EOS R6 Mark II + RF 24-105mm f/4",
      description:
        "Полнокадровая беззеркальная камера. ~8000 кадров на затворе. " <>
          "Продаю комплектом с объективом, зарядником и двумя батареями. " <>
          "Отличное состояние, следов механических повреждений нет.",
      price: 22_900_000,
      price_type: "negotiable",
      condition: "used",
      currency: "RUB",
      city: "moscow",
      district: "Хамовники",
      media: [
        %{
          "type" => "photo",
          "thumbnail_url" =>
            "https://picsum.photos/seed/canon-camera-greg/800/500"
        }
      ],
      has_video: false,
      status: "active",
      boosted: false,
      view_count: 97,
      message_count: 4,
      share_count: 3,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400 * 21, :second),
      created_at: listing_now,
      updated_at: listing_now
    },
    %{
      id: Ecto.UUID.generate(),
      user_id: greg.id,
      category_id: bikes_category.id,
      title: "Trek Marlin 7 29\", горный велосипед",
      description:
        "Размер рамы M. Сезон откатал — езда только по грунту и паркам. " <>
          "Тормоза гидравлика Shimano, вилка RockShox. " <>
          "Свежее ТО: цепь и тросики заменены. Шлем в подарок.",
      price: 3_800_000,
      price_type: "fixed",
      condition: "used",
      currency: "RUB",
      city: "moscow",
      district: "Хамовники",
      media: [
        %{
          "type" => "photo",
          "thumbnail_url" =>
            "https://picsum.photos/seed/mountain-bike-trek/800/500"
        }
      ],
      has_video: false,
      status: "active",
      boosted: false,
      view_count: 63,
      message_count: 2,
      share_count: 1,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400 * 14, :second),
      created_at: listing_now,
      updated_at: listing_now
    },
    %{
      id: Ecto.UUID.generate(),
      user_id: greg.id,
      category_id: music_category.id,
      title: "Yamaha FG800 акустическая гитара",
      description:
        "Отличный инструмент для начинающих и любителей. " <>
          "Играл нечасто, состояние хорошее. Верхняя дека ель, нижняя/бока — нато. " <>
          "Чехол в комплекте. Возможен торг.",
      price: 1_650_000,
      price_type: "negotiable",
      condition: "used",
      currency: "RUB",
      city: "moscow",
      district: "Хамовники",
      media: [
        %{
          "type" => "photo",
          "thumbnail_url" =>
            "https://picsum.photos/seed/acoustic-guitar-yamaha/800/500"
        }
      ],
      has_video: false,
      status: "active",
      boosted: false,
      view_count: 41,
      message_count: 1,
      share_count: 0,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400 * 10, :second),
      created_at: listing_now,
      updated_at: listing_now
    },
    %{
      id: Ecto.UUID.generate(),
      user_id: greg.id,
      category_id: clothing_category.id,
      title: "Куртка The North Face Thermoball, XL",
      description:
        "Демисезонная куртка на синтепоне. Размер XL. " <>
          "Носил один сезон, состояние отличное. Все молнии работают, " <>
          "подкладка без дефектов. Цвет: тёмно-синий.",
      price: 750_000,
      price_type: "fixed",
      condition: "like_new",
      currency: "RUB",
      city: "moscow",
      district: "Хамовники",
      media: [
        %{
          "type" => "photo",
          "thumbnail_url" =>
            "https://picsum.photos/seed/north-face-jacket-greg/800/500"
        }
      ],
      has_video: false,
      status: "active",
      boosted: false,
      view_count: 28,
      message_count: 0,
      share_count: 0,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400 * 7, :second),
      created_at: listing_now,
      updated_at: listing_now
    },

    # ── Elza Chicory (5 listings) ────────────────────────────────────────
    %{
      id: Ecto.UUID.generate(),
      user_id: elza.id,
      category_id: audio_category.id,
      title: "Sony WH-1000XM5 наушники, чёрный",
      description:
        "Флагманские наушники с шумоподавлением. Покупала в январе 2024. " <>
          "Использовала аккуратно — только дома. В комплекте чехол, кабель, " <>
          "документы. Состояние как новое.",
      price: 2_190_000,
      price_type: "fixed",
      condition: "like_new",
      currency: "RUB",
      city: "moscow",
      district: "Арбат",
      media: [
        %{
          "type" => "photo",
          "thumbnail_url" =>
            "https://picsum.photos/seed/sony-headphones-elza/800/500"
        }
      ],
      has_video: false,
      status: "active",
      boosted: true,
      view_count: 189,
      message_count: 9,
      share_count: 5,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400 * 28, :second),
      created_at: listing_now,
      updated_at: listing_now
    },
    %{
      id: Ecto.UUID.generate(),
      user_id: elza.id,
      category_id: home_garden_category.id,
      title: "Коллекция комнатных растений, 8 штук",
      description:
        "Переезжаю, отдаю с любовью: монстера, потос, сансевьера, " <>
          "хойя, рео, пеперомия, фикус лировидный и хлорофитум. " <>
          "Горшки в комплекте. Самовывоз с Арбата.",
      price: 0,
      price_type: "free",
      condition: "used",
      currency: "RUB",
      city: "moscow",
      district: "Арбат",
      media: [
        %{
          "type" => "photo",
          "thumbnail_url" =>
            "https://picsum.photos/seed/indoor-plants-elza/800/500"
        }
      ],
      has_video: false,
      status: "active",
      boosted: false,
      view_count: 312,
      message_count: 24,
      share_count: 11,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400 * 5, :second),
      created_at: listing_now,
      updated_at: listing_now
    },
    %{
      id: Ecto.UUID.generate(),
      user_id: elza.id,
      category_id: kids_category.id,
      title: "Коляска Bugaboo Bee 6, конфигурация 0+",
      description:
        "Лёгкая и маневренная прогулочная коляска. Комплект: " <>
          "шасси, люлька, сиденье прогулочное, дождевик, бампер. " <>
          "Использовали один год, всё в рабочем состоянии. Цвет: серый.",
      price: 2_800_000,
      price_type: "negotiable",
      condition: "like_new",
      currency: "RUB",
      city: "moscow",
      district: "Арбат",
      media: [
        %{
          "type" => "photo",
          "thumbnail_url" =>
            "https://picsum.photos/seed/bugaboo-stroller-elza/800/500"
        }
      ],
      has_video: false,
      status: "active",
      boosted: false,
      view_count: 55,
      message_count: 3,
      share_count: 2,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400 * 18, :second),
      created_at: listing_now,
      updated_at: listing_now
    },
    %{
      id: Ecto.UUID.generate(),
      user_id: elza.id,
      category_id: sports_category.id,
      title: "Nike Air Max 90, размер 38.5 EU",
      description:
        "Оригинальные кроссовки, носила 1 сезон. Верх: замша + сетка, " <>
          "подошва без сильного износа. Цвет: белый/серый. " <>
          "Коробка сохранилась.",
      price: 580_000,
      price_type: "fixed",
      condition: "used",
      currency: "RUB",
      city: "moscow",
      district: "Арбат",
      media: [
        %{
          "type" => "photo",
          "thumbnail_url" =>
            "https://picsum.photos/seed/nike-airmax-elza/800/500"
        }
      ],
      has_video: false,
      status: "active",
      boosted: false,
      view_count: 76,
      message_count: 5,
      share_count: 1,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400 * 9, :second),
      created_at: listing_now,
      updated_at: listing_now
    },
    %{
      id: Ecto.UUID.generate(),
      user_id: elza.id,
      category_id: books_category.id,
      title: "Коллекция книг: дизайн и искусство, 60+ штук",
      description:
        "Собирала годами: Taschen, Phaidon, Gestalten и другие. " <>
          "Темы: графика, типографика, архитектура, мода. " <>
          "Продаю всю коллекцию целиком, цена за всё. Список отправлю в личку.",
      price: 1_900_000,
      price_type: "negotiable",
      condition: "used",
      currency: "RUB",
      city: "moscow",
      district: "Арбат",
      media: [
        %{
          "type" => "photo",
          "thumbnail_url" =>
            "https://picsum.photos/seed/design-books-elza/800/500"
        }
      ],
      has_video: false,
      status: "active",
      boosted: false,
      view_count: 104,
      message_count: 7,
      share_count: 4,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400 * 12, :second),
      created_at: listing_now,
      updated_at: listing_now
    },

    # ── legacy seed listings (seller / buyer) ────────────────────────────
    %{
      id: Ecto.UUID.generate(),
      user_id: seller.id,
      category_id: phone_category.id,
      title: "iPhone 15 Pro Max 256GB",
      description: "Видео-ориентированный seed для preview-фида.",
      price: 8_900_000,
      price_type: "negotiable",
      condition: "like_new",
      currency: "RUB",
      city: "moscow",
      district: "Пресненский",
      media: [%{"type" => "photo", "thumbnail_url" => "seed://iphone-thumb"}],
      has_video: false,
      status: "active",
      boosted: true,
      view_count: 128,
      message_count: 7,
      share_count: 4,
      repost_count: 0,
      approved_at: listing_now,
      expires_at: NaiveDateTime.add(listing_now, 86_400, :second),
      created_at: listing_now,
      updated_at: listing_now
    },
    %{
      id: Ecto.UUID.generate(),
      user_id: buyer.id,
      category_id: electronics_category.id,
      title: "GoPro Hero 12",
      description: "Второй seed для проверки сортировки и текущей недели.",
      price: 2_900_000,
      price_type: "fixed",
      condition: "used",
      currency: "RUB",
      city: "moscow",
      district: "Тверской",
      media: [%{"type" => "photo", "thumbnail_url" => "seed://gopro-thumb"}],
      has_video: false,
      status: "pending_moderation",
      boosted: false,
      view_count: 16,
      message_count: 0,
      share_count: 1,
      repost_count: 0,
      created_at: listing_now,
      updated_at: listing_now
    }
  ])
end

IO.puts("Seeded categories, sample users (seller, buyer, Greg, Elza), and 12 preview listings.")
