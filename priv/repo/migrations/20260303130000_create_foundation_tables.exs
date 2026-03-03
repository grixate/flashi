defmodule Flashi.Repo.Migrations.CreateFoundationTables do
  use Ecto.Migration

  def up do
    Oban.Migrations.up()

    create table(:users, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :vk_id, :bigint
      add :email, :string
      add :display_name, :string, null: false
      add :first_name, :string
      add :last_name, :string
      add :avatar_url, :string
      add :phone, :string
      add :city, :string, null: false, default: "moscow"
      add :district, :string
      add :role, :string, null: false, default: "user"
      add :banned, :boolean, null: false, default: false
      add :deal_count, :integer, null: false, default: 0
      add :verified_deal_count, :integer, null: false, default: 0
      add :average_rating, :decimal, precision: 3, scale: 2
      add :listing_count, :integer, null: false, default: 0
      add :last_active_at, :utc_datetime_usec
      add :theme, :string, null: false, default: "dark"
      add :notification_preferences, :map, null: false, default: %{}

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:users, [:email], where: "email IS NOT NULL")
    create unique_index(:users, [:vk_id], where: "vk_id IS NOT NULL")

    create table(:email_auth_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :email, :string, null: false
      add :token_hash, :string, null: false
      add :expires_at, :utc_datetime_usec, null: false
      add :used_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:email_auth_tokens, [:token_hash])
    create index(:email_auth_tokens, [:expires_at])

    create table(:categories, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :slug, :string, null: false
      add :icon, :string
      add :sort_order, :integer, null: false
      add :parent_id, references(:categories, type: :binary_id, on_delete: :nilify_all)

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:categories, [:slug])
    create index(:categories, [:sort_order])

    create table(:events, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :event_type, :string, null: false
      add :properties, :map

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:events, [:event_type, :inserted_at])
    create index(:events, [:user_id, :inserted_at])

    execute("""
    CREATE OR REPLACE FUNCTION create_weekly_listing_partition(start_date date)
    RETURNS void
    LANGUAGE plpgsql
    AS $$
    DECLARE
      partition_name text := 'listings_' || to_char(start_date, 'IYYY') || '_' || to_char(start_date, 'IW');
    BEGIN
      EXECUTE format(
        'CREATE TABLE IF NOT EXISTS %I PARTITION OF listings FOR VALUES FROM (%L) TO (%L)',
        partition_name,
        start_date,
        start_date + INTERVAL '7 days'
      );
    END;
    $$;
    """)

    execute("""
    CREATE TABLE listings (
      id uuid NOT NULL,
      user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      category_id uuid NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
      title varchar(250) NOT NULL,
      description text NOT NULL,
      price integer NOT NULL,
      price_type varchar(32) NOT NULL DEFAULT 'fixed',
      condition varchar(32) NOT NULL,
      currency varchar(8) NOT NULL DEFAULT 'RUB',
      city varchar(64) NOT NULL,
      district varchar(128),
      latitude numeric(10, 7),
      longitude numeric(10, 7),
      media jsonb NOT NULL DEFAULT '[]'::jsonb,
      has_video boolean NOT NULL DEFAULT false,
      status varchar(32) NOT NULL DEFAULT 'pending_moderation',
      moderation_result jsonb,
      moderation_risk_score numeric(3, 2),
      boosted boolean NOT NULL DEFAULT false,
      boosted_until timestamp(6) without time zone,
      view_count integer NOT NULL DEFAULT 0,
      message_count integer NOT NULL DEFAULT 0,
      share_count integer NOT NULL DEFAULT 0,
      repost_count integer NOT NULL DEFAULT 0,
      original_listing_id uuid,
      approved_at timestamp(6) without time zone,
      expires_at timestamp(6) without time zone,
      created_at timestamp(6) without time zone NOT NULL,
      updated_at timestamp(6) without time zone NOT NULL,
      PRIMARY KEY (id, created_at),
      CONSTRAINT listings_status_check CHECK (status IN ('pending_moderation', 'active', 'flagged', 'expired', 'sold', 'removed')),
      CONSTRAINT listings_price_type_check CHECK (price_type IN ('fixed', 'negotiable', 'free')),
      CONSTRAINT listings_condition_check CHECK (condition IN ('new', 'like_new', 'used', 'for_parts')),
      CONSTRAINT listings_price_check CHECK (price >= 0)
    ) PARTITION BY RANGE (created_at)
    """)

    create_listing_indexes()
    create_initial_listing_partitions()
  end

  def down do
    Oban.Migrations.down()

    execute("DROP TABLE IF EXISTS listings CASCADE")
    execute("DROP FUNCTION IF EXISTS create_weekly_listing_partition(date)")

    drop_if_exists table(:events)
    drop_if_exists table(:categories)
    drop_if_exists table(:email_auth_tokens)
    drop_if_exists table(:users)
  end

  defp create_listing_indexes do
    execute("CREATE INDEX listings_feed_idx ON listings (status, city, created_at DESC)")
    execute("CREATE INDEX listings_urgency_idx ON listings (status, city, expires_at ASC)")
    execute("CREATE INDEX listings_user_status_idx ON listings (user_id, status)")
    execute("CREATE INDEX listings_boost_idx ON listings (status, boosted, city)")
    execute("CREATE INDEX listings_has_video_idx ON listings (has_video)")
    execute("CREATE INDEX listings_category_idx ON listings (category_id, created_at DESC)")
  end

  defp create_initial_listing_partitions do
    start_of_week = Date.beginning_of_week(Date.utc_today(), :monday)
    next_week = Date.add(start_of_week, 7)

    execute("SELECT create_weekly_listing_partition('#{Date.to_iso8601(start_of_week)}'::date)")
    execute("SELECT create_weekly_listing_partition('#{Date.to_iso8601(next_week)}'::date)")
  end
end
