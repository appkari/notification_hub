# Premium Subscription Setup

The app has one premium feature: the AI rule helper (and the rule suggestions
that share its switch). Everything else is free. See `docs/PRD.md` section 6.22
for the behavior as built.

## Current state: premium is OFF

While the app is in testing, premium is switched off in two places:

- App: `kAiRulesRequirePremium = false` in `lib/services/ai_rule_client.dart`.
  The Premium entry is hidden in Settings, AI rules are free and the app sends
  no purchase token.
- Worker: `REQUIRE_SUBSCRIPTION = "false"` in `worker/wrangler.toml`. The Worker
  does not check Play, limits use per IP address, `/v1/models` is open and error
  details are returned.

The two switches must always change together, never one. If only one is flipped,
the app and the Worker disagree (for example the app sends no token and the
Worker answers 402).

The Play product `notihub_monthly_premium` cannot be created until the app is in
production on Google Play, so purchases cannot be tested end to end yet.

## What exists in the code

```
lib/
├── models/subscription_model.dart       # Subscription record
├── services/subscription_service.dart   # Play Billing (in_app_purchase), restore, local expiry estimate
├── providers/subscription_provider.dart # State management
├── screens/subscription_screen.dart     # Premium screen (price from the store, status, AI rules)
└── widgets/premium_banner.dart          # Banner shown to non-premium users when the switch is on
worker/                                  # Cloudflare Worker: AI rule helper, Play verification, daily limit
```

- Product ID: `notihub_monthly_premium` (`SubscriptionService.monthlySubscriptionId`
  and the Worker variable `PLAY_PRODUCT_ID`). It must match the Play Console.
- The price shown to the user comes from the store, not from the code.
- The app never stores the Play purchase token. The stored record
  (`subscription_data` in SharedPreferences) has only status, product and order
  ids, dates and price. The token is held in memory and read again from Play
  Billing (restore) at app start and on resume, but only when
  `kAiRulesRequirePremium` is on or the stored status is premium (with the
  switch off and no premium record there are no extra Play Billing calls).
  Resume restores run at most once per 5 minutes and never run twice at once. If Play cannot be reached, the
  stored status still shows in the UI, but there is no token, so an AI call that
  needs one (only when `kAiRulesRequirePremium` is on) says the subscription
  could not be verified and asks the user to try again online. Records written
  by older versions that hold a token are rewritten without it on first load.

## Launch steps (in order)

1. Promote the alpha release to production and wait for it to be live
   (`Promote Play release` workflow, target `production`, preferably as a draft
   or a small staged rollout).
2. In the Play Console, go to **Monetize** > **Products** > **Subscriptions** and
   create the subscription:
   - **Product ID**: `notihub_monthly_premium`
   - **Base plan**: monthly, auto-renewing (for example base plan ID
     `monthly-premium`)
   - **Price**: to be decided (see the open questions in `docs/PRD.md` 13.1)
   - Optional: free trial and a grace period
3. Give the Google service account that the Worker uses read access to
   subscriptions (Play Console > Users and permissions).
4. Check that the Worker has the secrets `OPENAI_API_KEY`, `RATE_SALT` and
   `GOOGLE_SERVICE_ACCOUNT_JSON` (optional: `DEBUG_TOKEN`), and that the `RATE` KV binding is present on
   the deployed Worker. Without `RATE` there is no daily limit. The binding is in
   `worker/wrangler.toml` now.
5. Flip both switches in the same release: `kAiRulesRequirePremium = true` in the
   app and `REQUIRE_SUBSCRIPTION = "true"` in `worker/wrangler.toml`. Update the
   two tests that check the switches. Deploy the Worker and ship the app together.
6. Test the purchase flow with a license tester account before announcing
   (**Setup** > **License testing** in the Play Console; install the app from a
   Play testing track). The Worker refuses test purchases by default: set
   `ALLOW_TEST_PURCHASES = "true"` in `worker/wrangler.toml` only for the test and
   back to `"false"` for production.

## Troubleshooting

- **Product not found**: the product ID differs from the Play Console, or the
  product does not exist yet, or the app is not installed from a Play track.
- **Billing not available**: Google Play Services is missing or outdated.
- **Purchase failed**: the app must be signed and uploaded to Play; use a test
  account.
- **402 `subscription_required` from the Worker**: the Worker switch is on and
  the app did not send a valid token. Check that both switches match.
- **No daily limit**: the `RATE` KV binding is missing on the deployed Worker.

## References

- [Google Play Billing](https://developer.android.com/google/play/billing)
- [in_app_purchase plugin](https://pub.dev/packages/in_app_purchase)
