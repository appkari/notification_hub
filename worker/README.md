# notihub-rules Worker

Turns a sentence into a notification rule. While the app is in testing, `REQUIRE_SUBSCRIPTION` is `"false"` and anyone can use it; once premium launches it is for subscribers (product `notihub_monthly_premium`).

`POST /v1/rules` with `{ "text": "hide swiggy promos at night", "purchaseToken": "...", "apps": ["Swiggy"] }`
returns `{ "rule": { ... } }` in the format of `lib/models/rule_model.dart`.

- With `REQUIRE_SUBSCRIPTION = "true"`, the Play purchase token is checked with the Play Developer API for product `notihub_monthly_premium`. Without an active subscription the answer is 402.
- Only the sentence and app names are sent. Notification contents never leave the phone.
- Model name, product id and daily limit are variables in `wrangler.toml`.
- Secrets: `OPENAI_API_KEY` and `GOOGLE_SERVICE_ACCOUNT_JSON`. Never commit them.
- Daily limit per subscriber: bind a KV namespace as `RATE`. Without it there is no limit, so bind it before deploying.

Test: `npm test` (Node 20 or later). Deploy: `npx wrangler deploy` from this folder.
