# notihub-rules Worker

Turns a sentence into a notification rule. While the app is in testing, `REQUIRE_SUBSCRIPTION` is `"false"` and anyone can use it; once premium launches it is for subscribers (product `notihub_monthly_premium`).

`POST /v1/rules` with `{ "text": "hide swiggy promos at night", "purchaseToken": "...", "apps": ["Swiggy"] }`
returns `{ "rule": { ... } }` in the format of `lib/models/rule_model.dart`.

- With `REQUIRE_SUBSCRIPTION = "true"`, the Play purchase token is checked with the Play Developer API for product `notihub_monthly_premium`. Without an active subscription the answer is 402.
- Only the sentence and app names are sent. Notification contents never leave the phone.
- Model name, product id and daily limit are variables in `wrangler.toml`.
- Secrets: `OPENAI_API_KEY` and `GOOGLE_SERVICE_ACCOUNT_JSON`. Never commit them.
- Daily limit (`DAILY_LIMIT`, default 30 per day): counted in the KV namespace bound as `RATE` (`notihub-rate`, bound in wrangler.toml and on the deployed worker). Without the binding there is no limit.

Test: `npm test` (Node 20 or later). Deploy: `npx wrangler deploy` from this folder.
