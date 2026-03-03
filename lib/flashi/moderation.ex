defmodule Flashi.Moderation do
  @moduledoc """
  User-submitted reports, seller appeals, and admin-facing resolution helpers.
  """

  import Ecto.Changeset, only: [change: 2]
  import Ecto.Query, warn: false

  alias Flashi.Accounts.User
  alias Flashi.Analytics
  alias Flashi.Catalog.Listing
  alias Flashi.Moderation.{Appeal, Report}
  alias Flashi.Repo

  @spec change_report(Report.t(), map()) :: Ecto.Changeset.t()
  def change_report(%Report{} = report, attrs \\ %{}) do
    Report.changeset(report, attrs)
  end

  @spec submit_report(User.t(), Listing.t(), map()) ::
          {:ok, Report.t()} | {:error, :cannot_report_own_listing | Ecto.Changeset.t()}
  def submit_report(%User{id: reporter_id}, %Listing{user_id: reporter_id}, _attrs),
    do: {:error, :cannot_report_own_listing}

  def submit_report(%User{} = reporter, %Listing{} = listing, attrs) do
    attrs =
      attrs
      |> Map.new(fn {key, value} -> {to_string(key), value} end)
      |> Map.merge(%{
        "reporter_user_id" => reporter.id,
        "target_user_id" => listing.user_id,
        "listing_id" => listing.id
      })

    %Report{}
    |> Report.changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, report} -> {:ok, Repo.preload(report, [:listing, :reporter, :target_user])}
      {:error, changeset} -> {:error, changeset}
    end
  end

  @spec open_reports() :: [Report.t()]
  def open_reports do
    Report
    |> where([report], report.status == :open)
    |> order_by([report], asc: report.inserted_at)
    |> preload([:listing, :reporter, :target_user])
    |> Repo.all()
  end

  @spec resolve_report(Ecto.UUID.t(), User.t()) ::
          {:ok, Report.t()} | {:error, :forbidden | :not_found | Ecto.Changeset.t()}
  def resolve_report(report_id, %User{role: :admin} = admin) do
    update_report_status(report_id, admin, :resolved)
  end

  def resolve_report(_report_id, _actor), do: {:error, :forbidden}

  @spec dismiss_report(Ecto.UUID.t(), User.t()) ::
          {:ok, Report.t()} | {:error, :forbidden | :not_found | Ecto.Changeset.t()}
  def dismiss_report(report_id, %User{role: :admin} = admin) do
    update_report_status(report_id, admin, :dismissed)
  end

  def dismiss_report(_report_id, _actor), do: {:error, :forbidden}

  @spec change_appeal(Appeal.t(), map()) :: Ecto.Changeset.t()
  def change_appeal(%Appeal{} = appeal, attrs \\ %{}) do
    Appeal.changeset(appeal, attrs)
  end

  @spec submit_appeal(User.t(), Listing.t(), map()) ::
          {:ok, Appeal.t()}
          | {:error, :not_listing_owner | :listing_not_appealable | Ecto.Changeset.t()}
  def submit_appeal(%User{} = user, %Listing{} = listing, _attrs) when user.id != listing.user_id,
    do: {:error, :not_listing_owner}

  def submit_appeal(%User{} = user, %Listing{} = listing, attrs) do
    if listing.status in [:flagged, :removed] do
      attrs =
        attrs
        |> Map.new(fn {key, value} -> {to_string(key), value} end)
        |> Map.merge(%{"user_id" => user.id, "listing_id" => listing.id})

      %Appeal{}
      |> Appeal.changeset(attrs)
      |> Repo.insert()
      |> case do
        {:ok, appeal} -> {:ok, Repo.preload(appeal, [:listing, :user])}
        {:error, changeset} -> {:error, changeset}
      end
    else
      {:error, :listing_not_appealable}
    end
  end

  @spec open_appeals() :: [Appeal.t()]
  def open_appeals do
    Appeal
    |> where([appeal], appeal.status == :open)
    |> order_by([appeal], asc: appeal.inserted_at)
    |> preload([:listing, :user])
    |> Repo.all()
  end

  @spec approve_appeal(Ecto.UUID.t(), User.t()) ::
          {:ok, Appeal.t()} | {:error, :forbidden | :not_found | Ecto.Changeset.t()}
  def approve_appeal(appeal_id, %User{role: :admin} = admin) do
    with %Appeal{} = appeal <- get_open_appeal(appeal_id) do
      Repo.transaction(fn ->
        now = DateTime.utc_now()
        listing = Repo.preload(appeal.listing, [:user, :category])

        {:ok, _listing} =
          listing
          |> change(%{
            status: :active,
            approved_at: now,
            expires_at: listing.expires_at || DateTime.add(now, 86_400, :second),
            moderation_result: %{
              "decision" => "appeal_approved",
              "source" => "admin_console",
              "reviewed_at" => now
            }
          })
          |> Repo.update()

        {:ok, updated_appeal} =
          appeal
          |> Appeal.changeset(%{
            status: :approved,
            resolved_by_admin_id: admin.id,
            resolved_at: now
          })
          |> Repo.update()

        _ =
          log_audit_event(admin, "admin_appeal_approved", %{
            "appeal_id" => updated_appeal.id,
            "listing_id" => updated_appeal.listing_id,
            "subject_user_id" => updated_appeal.user_id
          })

        Repo.preload(updated_appeal, [:listing, :user, :resolved_by_admin])
      end)
      |> case do
        {:ok, appeal} -> {:ok, appeal}
        {:error, changeset} -> {:error, changeset}
      end
    else
      nil -> {:error, :not_found}
    end
  end

  def approve_appeal(_appeal_id, _actor), do: {:error, :forbidden}

  @spec reject_appeal(Ecto.UUID.t(), User.t()) ::
          {:ok, Appeal.t()} | {:error, :forbidden | :not_found | Ecto.Changeset.t()}
  def reject_appeal(appeal_id, %User{role: :admin} = admin) do
    with %Appeal{} = appeal <- get_open_appeal(appeal_id) do
      appeal
      |> Appeal.changeset(%{
        status: :rejected,
        resolved_by_admin_id: admin.id,
        resolved_at: DateTime.utc_now()
      })
      |> Repo.update()
      |> case do
        {:ok, updated_appeal} ->
          _ =
            log_audit_event(admin, "admin_appeal_rejected", %{
              "appeal_id" => updated_appeal.id,
              "listing_id" => updated_appeal.listing_id,
              "subject_user_id" => updated_appeal.user_id
            })

          {:ok, Repo.preload(updated_appeal, [:listing, :user, :resolved_by_admin])}

        {:error, changeset} ->
          {:error, changeset}
      end
    else
      nil -> {:error, :not_found}
    end
  end

  def reject_appeal(_appeal_id, _actor), do: {:error, :forbidden}

  defp update_report_status(report_id, admin, status) do
    with %Report{} = report <- get_open_report(report_id) do
      report
      |> Report.changeset(%{
        status: status,
        resolved_by_admin_id: admin.id,
        resolved_at: DateTime.utc_now()
      })
      |> Repo.update()
      |> case do
        {:ok, updated_report} ->
          _ =
            log_audit_event(admin, report_audit_event_type(status), %{
              "report_id" => updated_report.id,
              "listing_id" => updated_report.listing_id,
              "subject_user_id" => updated_report.target_user_id
            })

          {:ok,
           Repo.preload(updated_report, [:listing, :reporter, :target_user, :resolved_by_admin])}

        {:error, changeset} ->
          {:error, changeset}
      end
    else
      nil -> {:error, :not_found}
    end
  end

  defp get_open_report(report_id) do
    case Ecto.UUID.cast(report_id) do
      {:ok, uuid} ->
        Report
        |> preload([:listing, :reporter, :target_user])
        |> Repo.get_by(id: uuid, status: :open)

      :error ->
        nil
    end
  end

  defp get_open_appeal(appeal_id) do
    case Ecto.UUID.cast(appeal_id) do
      {:ok, uuid} ->
        Appeal
        |> preload([:listing, :user])
        |> Repo.get_by(id: uuid, status: :open)

      :error ->
        nil
    end
  end

  defp report_audit_event_type(:resolved), do: "admin_report_resolved"
  defp report_audit_event_type(:dismissed), do: "admin_report_dismissed"

  defp log_audit_event(admin, event_type, properties) do
    Analytics.track_event(admin, event_type, properties)
  end
end
