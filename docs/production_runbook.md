# Flashi Production Runbook

This runbook is grounded in the current codebase. It covers the systems that are already implemented and intentionally calls out the areas that are still roadmap items.

## Deployment checklist

1. Pull the target revision and install dependencies:
   - `mix deps.get`
   - `npm --prefix assets install`
2. Verify the app is green before shipping:
   - `mix test`
   - `mix assets.build`
3. Apply database migrations:
   - `mix ecto.migrate`
4. Start or restart the Phoenix release.
5. Verify health:
   - `curl http://127.0.0.1:4000/up`
   - Open the web app and confirm the feed renders.
   - Log in as an admin and open `/admin`.

## Immediate post-deploy checks

1. Confirm the health endpoint returns `200`.
2. Confirm the admin panel loads and the moderation queue renders.
3. Create a test listing and verify:
   - it moves through moderation
   - it appears in the feed
   - the pending page is reachable
4. Open a test chat and send a message.
5. Create a test boost payment and confirm the webhook path accepts a success payload.

## Rollback

1. Re-deploy the previous known-good release.
2. If the latest release introduced schema changes, do not blindly roll back migrations.
3. Prefer code rollback first, then assess whether a forward-fix migration is safer than a database rollback.
4. Recheck:
   - `/up`
   - `/admin`
   - listing creation
   - chats

## Background job checks

Flashi relies on Oban for operational workflows.

Queues to monitor now:

- `default`
  - listing moderation
  - listing expiration
  - listing revision moderation
- `notifications`
  - pending deal reminders
  - stale deal auto-close
  - rating prompts

If jobs stall:

1. Check application logs for Oban failures.
2. Verify PostgreSQL connectivity.
3. Confirm the app process is running with Oban enabled.
4. Re-run the failed user flow after the queue recovers.

## Payment checks

The current monetization flow is listing boosts through YooKassa-style webhook processing.

Important checks:

1. Ensure `YOOKASSA_WEBHOOK_SECRET` matches the upstream sender if you enforce the header.
2. Confirm `/webhooks/yookassa` returns success for valid payloads.
3. Verify a succeeded payment:
   - moves the payment row to `succeeded`
   - marks the listing as boosted
   - creates an in-app notification for the seller
4. Verify a failed payment:
   - moves the payment row to `failed`
   - does not activate the boost
   - creates an in-app notification for the seller

## Moderation checks

Current moderation is heuristic-based and implemented inside the app. There is no external ML model service to restart yet.

Checks:

1. Open `/admin?panel=queue`.
2. Verify urgent, review, and normal counters are non-negative and render.
3. Confirm flagged listings show heuristic reasons.
4. Confirm reports and appeals panels load.
5. Confirm the audit panel shows recent admin actions after a moderation action.

## Search and indexing note

The repository includes Meilisearch in local infrastructure, but the current production code path does not depend on a hard external index for core app availability.

Operational implication:

- There is no dedicated production reindex runbook yet.
- If search integration is expanded later, add a separate reindex section and a verified rebuild command here.

## Expiry and lifecycle checks

Listings expire through scheduled job flow plus lifecycle logic in the app.

After incidents involving stale listings:

1. Open recent seller profiles and confirm old listings are no longer shown as active.
2. Check `/admin` for queue backlogs.
3. Spot-check affected listings:
   - expired listings should not remain boosted
   - sold listings should keep their trust/deal state

## Incident notes

When an incident occurs, record:

1. Timestamp of first detection.
2. User-visible symptom.
3. Affected subsystem:
   - web
   - database
   - Oban
   - payments
   - moderation
4. Short-term mitigation.
5. Follow-up code or runbook change needed.
