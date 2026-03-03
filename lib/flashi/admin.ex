defmodule Flashi.Admin do
  @moduledoc """
  Admin-facing moderation workflows and lightweight operational dashboards.
  """

  import Ecto.Changeset, only: [change: 2]
  import Ecto.Query, warn: false

  alias Flashi.Accounts
  alias Flashi.Accounts.User
  alias Flashi.Analytics
  alias Flashi.Catalog.Listing
  alias Flashi.Moderation.Appeal
  alias Flashi.Moderation.Report
  alias Flashi.Notifications
  alias Flashi.Repo
  alias Flashi.Trust.Deal

  @moderation_statuses [:pending_moderation, :flagged]
  @queue_statuses [:pending_moderation, :flagged, :removed]

  @spec dashboard() :: %{
          audit_events: [Flashi.Analytics.Event.t()],
          stats: map(),
          moderation_queue: [Listing.t()],
          recent_users: [User.t()]
        }
  def dashboard do
    %{
      audit_events: Analytics.list_admin_audit_events(),
      stats: %{
        pending_count: count_listings_by_status(:pending_moderation),
        flagged_count: count_listings_by_status(:flagged),
        active_count: count_listings_by_status(:active),
        user_count: Repo.aggregate(User, :count, :id),
        banned_user_count: count_banned_users(),
        deal_count: Repo.aggregate(Deal, :count, :id)
      },
      moderation_queue: list_moderation_queue(),
      recent_users: list_recent_users()
    }
  end

  @spec list_moderation_queue() :: [Listing.t()]
  def list_moderation_queue do
    listings =
      Listing
      |> where([listing], listing.status in ^@queue_statuses)
      |> order_by([listing], asc: listing.created_at)
      |> preload([:user, :category])
      |> Repo.all()

    report_counts = open_report_counts_by_listing(Enum.map(listings, & &1.id))
    appeal_counts = open_appeal_counts_by_listing(Enum.map(listings, & &1.id))

    listings
    |> Enum.map(fn listing ->
      %{
        listing
        | open_report_count: Map.get(report_counts, listing.id, 0),
          open_appeal_count: Map.get(appeal_counts, listing.id, 0)
      }
    end)
    |> Enum.filter(&queue_listing?(&1))
    |> Enum.sort_by(&{moderation_priority_rank(&1), &1.created_at || DateTime.utc_now()})
  end

  @spec moderation_priority(Listing.t()) :: :urgent | :review | :normal
  def moderation_priority(%Listing{} = listing) do
    signal_codes = moderation_signal_codes(listing)
    risk_level = moderation_risk_level(listing)

    cond do
      (listing.open_appeal_count || 0) >= 1 ->
        :urgent

      (listing.open_report_count || 0) >= 2 ->
        :urgent

      "blocked_keyword" in signal_codes ->
        :urgent

      risk_level == "high" ->
        :urgent

      (listing.open_report_count || 0) >= 1 ->
        :review

      listing.status == :flagged ->
        :review

      risk_level == "medium" ->
        :review

      signal_codes != [] ->
        :review

      true ->
        :normal
    end
  end

  @spec list_recent_users(pos_integer()) :: [User.t()]
  def list_recent_users(limit \\ 8) do
    User
    |> order_by([user], desc: user.inserted_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @spec approve_listing(Ecto.UUID.t(), User.t()) ::
          {:ok, Listing.t()}
          | {:error, :forbidden | :not_found | :invalid_status | Ecto.Changeset.t()}
  def approve_listing(listing_id, %User{role: :admin} = admin) do
    with %Listing{} = listing <- get_listing_for_admin(listing_id),
         true <- listing.status in @moderation_statuses do
      previous_status = listing.status
      now = DateTime.utc_now()

      listing
      |> change(%{
        status: :active,
        approved_at: now,
        expires_at: listing.expires_at || DateTime.add(now, 86_400, :second),
        moderation_result: admin_moderation_payload(listing, "approved")
      })
      |> Repo.update()
      |> case do
        {:ok, updated_listing} ->
          _ =
            log_audit_event(admin, "admin_listing_approved", %{
              "listing_id" => updated_listing.id,
              "previous_status" => previous_status,
              "new_status" => updated_listing.status,
              "subject_user_id" => updated_listing.user_id
            })

          _ = Notifications.notify_listing_approved(updated_listing)
          {:ok, Repo.preload(updated_listing, [:user, :category])}

        {:error, changeset} ->
          {:error, changeset}
      end
    else
      nil -> {:error, :not_found}
      false -> {:error, :invalid_status}
    end
  end

  def approve_listing(_listing_id, _actor), do: {:error, :forbidden}

  @spec flag_listing(Ecto.UUID.t(), User.t()) ::
          {:ok, Listing.t()} | {:error, :forbidden | :not_found | Ecto.Changeset.t()}
  def flag_listing(listing_id, %User{role: :admin} = admin) do
    with %Listing{} = listing <- get_listing_for_admin(listing_id) do
      previous_status = listing.status

      listing
      |> change(%{
        status: :flagged,
        moderation_result: admin_moderation_payload(listing, "flagged")
      })
      |> Repo.update()
      |> case do
        {:ok, updated_listing} ->
          _ =
            log_audit_event(admin, "admin_listing_flagged", %{
              "listing_id" => updated_listing.id,
              "previous_status" => previous_status,
              "new_status" => updated_listing.status,
              "subject_user_id" => updated_listing.user_id
            })

          _ = Notifications.notify_listing_flagged(updated_listing)
          {:ok, Repo.preload(updated_listing, [:user, :category])}

        {:error, changeset} ->
          {:error, changeset}
      end
    else
      nil -> {:error, :not_found}
    end
  end

  def flag_listing(_listing_id, _actor), do: {:error, :forbidden}

  @spec remove_listing(Ecto.UUID.t(), User.t()) ::
          {:ok, Listing.t()} | {:error, :forbidden | :not_found | Ecto.Changeset.t()}
  def remove_listing(listing_id, %User{role: :admin} = admin) do
    with %Listing{} = listing <- get_listing_for_admin(listing_id) do
      previous_status = listing.status

      listing
      |> change(%{
        status: :removed,
        moderation_result: admin_moderation_payload(listing, "removed")
      })
      |> Repo.update()
      |> case do
        {:ok, updated_listing} ->
          _ =
            log_audit_event(admin, "admin_listing_removed", %{
              "listing_id" => updated_listing.id,
              "previous_status" => previous_status,
              "new_status" => updated_listing.status,
              "subject_user_id" => updated_listing.user_id
            })

          {:ok, Repo.preload(updated_listing, [:user, :category])}

        {:error, changeset} ->
          {:error, changeset}
      end
    else
      nil -> {:error, :not_found}
    end
  end

  def remove_listing(_listing_id, _actor), do: {:error, :forbidden}

  @spec ban_user(Ecto.UUID.t(), User.t()) ::
          {:ok, User.t()}
          | {:error, :forbidden | :not_found | :cannot_ban_self | Ecto.Changeset.t()}
  def ban_user(user_id, %User{role: :admin, id: admin_id} = admin) do
    with %User{} = user <- Accounts.get_user(user_id),
         false <- user.id == admin_id do
      Repo.transaction(fn ->
        {:ok, banned_user} =
          user
          |> User.changeset(%{banned: true})
          |> Repo.update()

        from(listing in Listing,
          where: listing.user_id == ^banned_user.id and listing.status != :removed
        )
        |> Repo.update_all(set: [status: :removed, updated_at: DateTime.utc_now()])

        _ =
          log_audit_event(admin, "admin_user_banned", %{
            "subject_user_id" => banned_user.id
          })

        banned_user
      end)
      |> case do
        {:ok, banned_user} -> {:ok, banned_user}
        {:error, changeset} -> {:error, changeset}
      end
    else
      nil -> {:error, :not_found}
      true -> {:error, :cannot_ban_self}
    end
  end

  def ban_user(_user_id, _actor), do: {:error, :forbidden}

  defp get_listing_for_admin(listing_id) do
    case Ecto.UUID.cast(listing_id) do
      {:ok, uuid} ->
        Listing
        |> preload([:user, :category])
        |> Repo.get(uuid)

      :error ->
        nil
    end
  end

  defp count_listings_by_status(status) do
    from(listing in Listing, where: listing.status == ^status)
    |> Repo.aggregate(:count, :id)
  end

  defp count_banned_users do
    from(user in User, where: user.banned == true)
    |> Repo.aggregate(:count, :id)
  end

  defp open_report_counts_by_listing([]), do: %{}

  defp open_report_counts_by_listing(listing_ids) do
    from(report in Report,
      where: report.status == :open and report.listing_id in ^listing_ids,
      group_by: report.listing_id,
      select: {report.listing_id, count(report.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp open_appeal_counts_by_listing([]), do: %{}

  defp open_appeal_counts_by_listing(listing_ids) do
    from(appeal in Appeal,
      where: appeal.status == :open and appeal.listing_id in ^listing_ids,
      group_by: appeal.listing_id,
      select: {appeal.listing_id, count(appeal.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp queue_listing?(%Listing{status: :removed, open_appeal_count: count}), do: (count || 0) > 0
  defp queue_listing?(%Listing{}), do: true

  defp moderation_priority_rank(listing) do
    case moderation_priority(listing) do
      :urgent -> 0
      :review -> 1
      :normal -> 2
    end
  end

  defp moderation_signal_codes(%Listing{moderation_result: moderation_result})
       when is_map(moderation_result) do
    moderation_result
    |> Map.get("signals", [])
    |> Enum.map(fn
      %{"code" => code} when is_binary(code) -> code
      %{code: code} when is_binary(code) -> code
      %{code: code} when is_atom(code) -> Atom.to_string(code)
      _ -> nil
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp moderation_signal_codes(_listing), do: []

  defp moderation_risk_level(%Listing{moderation_result: moderation_result})
       when is_map(moderation_result) do
    case Map.get(moderation_result, "risk_level") do
      level when is_binary(level) -> level
      _ -> nil
    end
  end

  defp moderation_risk_level(_listing), do: nil

  defp admin_moderation_payload(listing, action) do
    base_result =
      case listing.moderation_result do
        value when is_map(value) -> value
        _ -> %{}
      end

    Map.merge(base_result, %{
      "decision" => action,
      "source" => "admin_console",
      "reviewed_at" => DateTime.utc_now()
    })
  end

  defp log_audit_event(admin, event_type, properties) do
    Analytics.track_event(admin, event_type, properties)
  end
end
