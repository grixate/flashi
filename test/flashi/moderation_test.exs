defmodule Flashi.ModerationTest do
  use Flashi.DataCase, async: false

  alias Flashi.Accounts.User
  alias Flashi.Analytics
  alias Flashi.Catalog.Category
  alias Flashi.Catalog.Listing
  alias Flashi.Moderation
  alias Flashi.Repo

  test "submit_report creates an open report" do
    seller = user_fixture(%{email: "moderation-seller@example.com"})
    reporter = user_fixture(%{email: "moderation-reporter@example.com"})
    category = category_fixture()
    listing = listing_fixture(seller, category, %{status: :active})

    assert {:ok, report} =
             Moderation.submit_report(reporter, listing, %{
               "reason" => "spam",
               "details" => "Похоже на повторяющийся спам"
             })

    assert report.status == :open
    assert report.reason == :spam
  end

  test "approve_appeal reactivates a flagged listing" do
    admin = user_fixture(%{role: :admin, email: "moderation-admin@example.com"})
    seller = user_fixture(%{email: "moderation-appeal-seller@example.com"})
    category = category_fixture()
    listing = listing_fixture(seller, category, %{status: :flagged})

    assert {:ok, appeal} =
             Moderation.submit_appeal(seller, listing, %{
               "reason" => "Это обычное объявление, без запрещённых товаров."
             })

    assert {:ok, approved_appeal} = Moderation.approve_appeal(appeal.id, admin)
    assert approved_appeal.status == :approved
    assert Repo.get!(Listing, listing.id).status == :active

    assert Enum.any?(
             Analytics.list_admin_audit_events(),
             &(&1.event_type == "admin_appeal_approved")
           )
  end

  defp user_fixture(attrs) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      email: "moderation-user-#{unique}@example.com",
      display_name: "Moderation User #{unique}",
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
      name: "Moderation Category #{unique}",
      slug: "moderation-category-#{unique}",
      icon: "shield",
      sort_order: unique
    })
    |> Repo.insert!()
  end

  defp listing_fixture(user, category, attrs) do
    unique = System.unique_integer([:positive])

    base_attrs = %{
      user_id: user.id,
      category_id: category.id,
      title: "Moderation Listing #{unique}",
      description: "Карточка для теста модерации",
      price: 9_000,
      price_type: :fixed,
      condition: :like_new,
      city: "moscow",
      status: :active
    }

    %Listing{}
    |> Listing.changeset(Map.merge(base_attrs, attrs))
    |> Repo.insert!()
  end
end
