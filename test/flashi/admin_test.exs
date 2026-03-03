defmodule Flashi.AdminTest do
  use Flashi.DataCase, async: false

  alias Flashi.Admin
  alias Flashi.Accounts.User
  alias Flashi.Analytics
  alias Flashi.Catalog.Category
  alias Flashi.Catalog.Listing
  alias Flashi.Moderation
  alias Flashi.Repo

  test "approve_listing activates a queued listing" do
    admin = user_fixture(%{role: :admin, email: "admin-approve@example.com"})
    seller = user_fixture(%{email: "admin-approve-seller@example.com"})
    category = category_fixture()

    listing =
      pending_listing_fixture(seller, category, %{
        title: "Queued Listing",
        status: :pending_moderation
      })

    assert {:ok, updated_listing} = Admin.approve_listing(listing.id, admin)
    assert updated_listing.status == :active
    assert updated_listing.approved_at
    assert updated_listing.expires_at

    assert Enum.any?(
             Analytics.list_admin_audit_events(),
             &(&1.event_type == "admin_listing_approved")
           )
  end

  test "ban_user blocks the account and removes their listings" do
    admin = user_fixture(%{role: :admin, email: "admin-ban@example.com"})
    seller = user_fixture(%{email: "admin-ban-seller@example.com"})
    category = category_fixture()

    listing =
      pending_listing_fixture(seller, category, %{
        title: "Seller Listing",
        status: :active
      })

    assert {:ok, banned_user} = Admin.ban_user(seller.id, admin)
    assert banned_user.banned
    assert Repo.get!(Listing, listing.id).status == :removed
    assert Enum.any?(Analytics.list_admin_audit_events(), &(&1.event_type == "admin_user_banned"))
  end

  test "list_moderation_queue prioritizes urgent items ahead of review and normal ones" do
    seller = user_fixture(%{email: "admin-priority-seller@example.com"})
    reporter = user_fixture(%{email: "admin-priority-reporter@example.com"})
    category = category_fixture()
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    normal_listing =
      pending_listing_fixture(seller, category, %{
        title: "Normal Queue Item",
        status: :pending_moderation,
        created_at: DateTime.add(now, -300, :second)
      })

    review_listing =
      pending_listing_fixture(seller, category, %{
        title: "Review Queue Item",
        status: :pending_moderation,
        created_at: DateTime.add(now, -120, :second)
      })

    urgent_listing =
      pending_listing_fixture(seller, category, %{
        title: "Urgent Queue Item",
        status: :flagged,
        moderation_result: %{
          "risk_level" => "high",
          "signals" => [%{"code" => "blocked_keyword", "label" => "Запрещённый товар"}]
        },
        created_at: now
      })

    assert {:ok, _report} =
             Moderation.submit_report(reporter, review_listing, %{
               "reason" => "spam",
               "details" => "Нужно поднять в очереди"
             })

    queue = Admin.list_moderation_queue()

    positions =
      queue |> Enum.with_index() |> Map.new(fn {listing, index} -> {listing.id, index} end)

    queued_review_listing = Enum.find(queue, &(&1.id == review_listing.id))

    assert positions[urgent_listing.id] < positions[review_listing.id]
    assert positions[review_listing.id] < positions[normal_listing.id]
    assert Admin.moderation_priority(urgent_listing) == :urgent
    assert Admin.moderation_priority(queued_review_listing) == :review
    assert Admin.moderation_priority(normal_listing) == :normal
    assert queued_review_listing.open_report_count == 1
  end

  test "multiple open reports escalate a queued listing to urgent priority" do
    seller = user_fixture(%{email: "admin-report-escalation-seller@example.com"})
    reporter_one = user_fixture(%{email: "admin-report-escalation-1@example.com"})
    reporter_two = user_fixture(%{email: "admin-report-escalation-2@example.com"})
    category = category_fixture()

    listing =
      pending_listing_fixture(seller, category, %{
        title: "Reported Queue Item",
        status: :pending_moderation
      })

    assert {:ok, _report} =
             Moderation.submit_report(reporter_one, listing, %{
               "reason" => "spam",
               "details" => "Первый сигнал"
             })

    assert {:ok, _report} =
             Moderation.submit_report(reporter_two, listing, %{
               "reason" => "scam",
               "details" => "Второй сигнал"
             })

    queued_listing = Admin.list_moderation_queue() |> Enum.find(&(&1.id == listing.id))

    assert queued_listing.open_report_count == 2
    assert Admin.moderation_priority(queued_listing) == :urgent
  end

  test "removed listings with open appeals stay in the queue as urgent items" do
    seller = user_fixture(%{email: "admin-appeal-queue-seller@example.com"})
    category = category_fixture()

    listing =
      pending_listing_fixture(seller, category, %{
        title: "Removed Appeal Item",
        status: :removed
      })

    assert {:ok, _appeal} =
             Moderation.submit_appeal(seller, listing, %{
               "reason" => "Это безопасное объявление, прошу пересмотреть удаление."
             })

    queued_listing = Admin.list_moderation_queue() |> Enum.find(&(&1.id == listing.id))

    assert queued_listing.open_appeal_count == 1
    assert Admin.moderation_priority(queued_listing) == :urgent
  end

  defp user_fixture(attrs) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      email: "admin-user-#{unique}@example.com",
      display_name: "Admin User #{unique}",
      city: "moscow"
    }

    %User{}
    |> User.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end

  defp category_fixture do
    unique = System.unique_integer([:positive])

    %Category{}
    |> Category.changeset(%{
      name: "Admin Category #{unique}",
      slug: "admin-category-#{unique}",
      icon: "🧪",
      sort_order: unique
    })
    |> Repo.insert!()
  end

  defp pending_listing_fixture(user, category, attrs) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      user_id: user.id,
      category_id: category.id,
      title: "Admin Listing #{unique}",
      description: "Тестовая карточка для админки",
      price: 15_000,
      price_type: :fixed,
      condition: :like_new,
      city: "moscow",
      status: :pending_moderation
    }

    %Listing{}
    |> Listing.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end
end
