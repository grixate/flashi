# Flashi Edge-Case Smoke Matrix

Use this manual matrix as the final release gate after `mix test` is green.

## Runtime and connectivity

1. Open the feed, a chat thread, and a pending listing page in separate tabs.
2. Disable the network.
3. Confirm the offline banner appears on each open page.
4. Re-enable the network.
5. Confirm the app reconnects without a broken layout or a stuck loading state.

## Multi-tab state convergence

1. Open two chat tabs for the same user.
2. Open notifications in a third tab.
3. Send a message in one chat tab.
4. Confirm unread state updates in the other chat tab and notifications tab.
5. Mark notifications as read and confirm the badge state converges.

## Mobile layout checks

1. Check an iPhone-sized viewport.
2. Check a narrow Android viewport.
3. Confirm critical actions are visible on:
   - pending listing page
   - chat thread
   - notifications

## External ingress checks

1. Request an email magic link.
2. Confirm an invalid or reused magic link is rejected.
3. Send a simulated successful YooKassa webhook.
4. Send a simulated failed YooKassa webhook.
5. Confirm the seller sees the correct payment status and notification in-app.

## Release rule

If any scenario fails, either:

1. fix it before release, or
2. record it as an explicit known issue with sign-off.
