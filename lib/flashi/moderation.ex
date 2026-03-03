defmodule Flashi.Moderation do
  @moduledoc """
  Automated moderation heuristics, user-submitted reports, seller appeals, and
  admin-facing resolution helpers.
  """

  import Ecto.Changeset, only: [change: 2]
  import Ecto.Query, warn: false

  alias Flashi.Accounts.User
  alias Flashi.Analytics
  alias Flashi.Catalog.Listing
  alias Flashi.Moderation.{Appeal, Report}
  alias Flashi.Repo

  @blocked_keywords ~w(закладка мефедрон пистолет автомат боеприпасы)
  @direct_contact_terms ~w(telegram телеграм whatsapp ватсап t.me wa.me)
  @external_link_pattern ~r/(https?:\/\/|www\.|[[:alnum:]-]+\.(ru|com|net|org)\b)/iu
  @handle_pattern ~r/(^|\s)@[[:alnum:]_.]{3,}\b/u
  @phone_pattern ~r/\+?\d[\d\-\s()]{7,}\d/u
  @punctuation_pattern ~r/[!?]{3,}/u

  @spec analyze_listing_content(map()) :: %{
          decision: :approved | :flagged,
          keyword_flags: [String.t()],
          reasons: [String.t()],
          risk_level: :low | :medium | :high,
          risk_score: Decimal.t(),
          signals: [map()]
        }
  def analyze_listing_content(attrs) when is_map(attrs) do
    title = extract_text(attrs, :title)
    description = extract_text(attrs, :description)
    content = Enum.join([title, description], " ")
    normalized_content = String.downcase(content)

    signals =
      []
      |> add_blocked_keyword_signals(normalized_content)
      |> add_direct_contact_signal(content, normalized_content)
      |> add_external_link_signal(content)
      |> add_spam_formatting_signal(content)
      |> add_shouting_signal(content)

    score_points =
      signals
      |> Enum.reduce(10, fn signal, total -> total + signal.points end)
      |> min(99)

    keyword_flags =
      signals
      |> Enum.filter(&(&1.code == :blocked_keyword))
      |> Enum.map(& &1.detail)

    %{
      decision: moderation_decision(keyword_flags, score_points),
      keyword_flags: keyword_flags,
      reasons: signals |> Enum.map(& &1.reason) |> Enum.uniq(),
      risk_level: risk_level(score_points),
      risk_score: decimal_score(score_points),
      signals: Enum.map(signals, &signal_payload/1)
    }
  end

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

  defp extract_text(attrs, key) do
    case Map.get(attrs, key) || Map.get(attrs, Atom.to_string(key)) do
      value when is_binary(value) -> value
      _ -> ""
    end
  end

  defp add_blocked_keyword_signals(signals, normalized_content) do
    @blocked_keywords
    |> Enum.filter(&String.contains?(normalized_content, &1))
    |> Enum.map(fn keyword ->
      %{
        code: :blocked_keyword,
        label: "Запрещённый товар",
        detail: keyword,
        points: 85,
        reason: "Найден запрещённый товар: #{keyword}"
      }
    end)
    |> then(&(signals ++ &1))
  end

  defp add_direct_contact_signal(signals, content, normalized_content) do
    matches =
      []
      |> maybe_add_match(find_direct_contact_terms(normalized_content))
      |> maybe_add_match(if(Regex.match?(@handle_pattern, content), do: "@handle", else: nil))
      |> maybe_add_match(if(Regex.match?(@phone_pattern, content), do: "телефон", else: nil))
      |> Enum.uniq()

    if matches == [] do
      signals
    else
      signals ++
        [
          %{
            code: :direct_contact,
            label: "Вне платформы",
            detail: Enum.join(matches, ", "),
            points: 35,
            reason: "Обнаружена попытка увести общение вне чата"
          }
        ]
    end
  end

  defp add_external_link_signal(signals, content) do
    if Regex.match?(@external_link_pattern, content) do
      signals ++
        [
          %{
            code: :external_link,
            label: "Внешняя ссылка",
            detail: "Ссылка в описании",
            points: 25,
            reason: "В описании есть внешняя ссылка"
          }
        ]
    else
      signals
    end
  end

  defp add_spam_formatting_signal(signals, content) do
    if Regex.match?(@punctuation_pattern, content) do
      signals ++
        [
          %{
            code: :spam_formatting,
            label: "Спам-оформление",
            detail: "Повторяющаяся пунктуация",
            points: 15,
            reason: "Текст похож на спам по оформлению"
          }
        ]
    else
      signals
    end
  end

  defp add_shouting_signal(signals, content) do
    letters = Regex.scan(~r/\p{L}/u, content) |> length()
    uppercase_letters = Regex.scan(~r/\p{Lu}/u, content) |> length()

    if letters >= 12 and uppercase_letters * 10 >= letters * 6 do
      signals ++
        [
          %{
            code: :shouting,
            label: "Крикливый текст",
            detail: "Слишком много заглавных букв",
            points: 10,
            reason: "Текст агрессивно выделен заглавными буквами"
          }
        ]
    else
      signals
    end
  end

  defp find_direct_contact_terms(normalized_content) do
    Enum.filter(@direct_contact_terms, &String.contains?(normalized_content, &1))
  end

  defp maybe_add_match(matches, value) when is_list(value), do: matches ++ value
  defp maybe_add_match(matches, nil), do: matches
  defp maybe_add_match(matches, value), do: [value | matches]

  defp moderation_decision(keyword_flags, score_points) do
    if keyword_flags != [] or score_points >= 65, do: :flagged, else: :approved
  end

  defp risk_level(score_points) when score_points >= 65, do: :high
  defp risk_level(score_points) when score_points >= 40, do: :medium
  defp risk_level(_score_points), do: :low

  defp decimal_score(score_points) do
    score_points
    |> Integer.to_string()
    |> String.pad_leading(2, "0")
    |> then(&Decimal.new("0." <> &1))
  end

  defp signal_payload(signal) do
    %{
      "code" => Atom.to_string(signal.code),
      "label" => signal.label,
      "detail" => signal.detail,
      "points" => signal.points,
      "reason" => signal.reason
    }
  end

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
