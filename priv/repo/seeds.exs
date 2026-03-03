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

phone_category = Repo.get_by!(Category, slug: "phones")
electronics_category = Repo.get_by!(Category, slug: "electronics")

existing_listing_count =
  case Ecto.Adapters.SQL.query(Repo, "SELECT count(*)::bigint FROM listings", []) do
    {:ok, %{rows: [[count]]}} -> count
    _ -> 0
  end

if existing_listing_count == 0 do
  Repo.insert_all("listings", [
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

IO.puts("Seeded categories, sample users, and preview listings.")
