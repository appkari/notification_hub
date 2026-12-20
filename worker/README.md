# notihub-rules Worker

Turns a sentence into a notification rule. While the app is in testing, `REQUIRE_SUBSCRIPTION` is `"false"` and anyone can use it; once premium launches it is for subscribers (product `notihub_monthly_premium`).

`POST /v1/rules` with `{ "text": "hide swiggy promos at night", "purchaseToken": "...", "apps": ["Swiggy"] }`
returns `{ "rule": { ... } }` in the format of `lib/models/rule_model.dart`.

- With `REQUIRE_SUBSCRIPTION = "true"`, the Play purchase token is checked with the Play Developer API for product `notihub_monthly_premium`. Without an active subscription the answer is 402.
- Only the sentence and app names are sent. Notification contents never leave the phone.
- Model name, product id and limits are variables in `wrangler.toml`.
- Secrets (set before deploying, never commit them): `OPENAI_API_KEY`, `GOOGLE_SERVICE_ACCOUNT_JSON`, `RATE_SALT` (a long random string; counter and cache keys in KV are HMAC-SHA-256 with it, so without it the ids are not secret), and optionally `DEBUG_TOKEN`.
- `GET /v1/models` and the error `detail` need the header `x-debug-token: <DEBUG_TOKEN>` in addition to `REQUIRE_SUBSCRIPTION = "false"`. With no `DEBUG_TOKEN` secret they are off.
- Cost limits (all need the `RATE` binding): `DAILY_LIMIT` per caller, `GLOBAL_DAILY_LIMIT` for all callers per day (429 `daily_limit`), IPv6 callers are counted by /64. The OpenAI request is capped at `MAX_OUTPUT_TOKENS` (`src/rules.js`).
- Subscription check: a purchase token must be 1 to 1000 characters of `A-Za-z0-9._:-` (else 400 `bad_token`). A cached answer is used first and costs nothing. On a cache miss, `VERIFY_IP_LIMIT` Play checks per address per day apply before Play is asked. Answers are cached in KV by HMAC of the token: valid for 1 hour, invalid for 10 minutes. A Google 401 is retried once. License-tester purchases (`testPurchase`) are rejected unless `ALLOW_TEST_PURCHASES = "true"`; set it to `true` only while testing a purchase.
- Daily limit (`DAILY_LIMIT`, default 30 per day): counted in the KV namespace bound as `RATE` (`notihub-rate`, bound in wrangler.toml and on the deployed worker). Without the binding there is no limit.

Test: `npm test` (Node 20 or later). Deploy: `npx wrangler deploy` from this folder.
