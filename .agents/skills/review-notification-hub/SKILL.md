---
name: review-notification-hub
description: Repository-specific review checks for Notification Hub (Flutter Android app, native Kotlin listener, Cloudflare Worker). Read together with the pr-review skill when reviewing any change in this repository.
---

# Notification Hub review checks

Apply these on top of `.agents/skills/pr-review/SKILL.md`. They come from bugs
found in this codebase. Each one needs evidence from the diff, as the shared
skill requires.

## Two sides must agree
- **Dart and Kotlin.** The app (Dart) saves notifications; the Android service
  (Kotlin) also removes them from the tray. Any user setting that changes what is
  captured (excluded apps, excluded channels, rules) must also reach the native
  side, or the tray and the app disagree. Check both sides and the sync call.
- **App and Worker.** The premium gate exists in two places: `kAiRulesRequirePremium`
  in `lib/services/ai_rule_client.dart` and `REQUIRE_SUBSCRIPTION` in `worker/wrangler.toml`.
  They must be changed together. Block a change that turns on only one.

## Data safety
- A failed database read must never delete saved notifications or history.
- Notification identity is package plus id (plus key). An id alone collides across apps. An app can also reuse an id for another message, so an active row is named by its row id (`rowId`/`rowKey`), never by package and id alone; a post updates a row only when it is that notification's live update (same tray key).
- After an `await`, do not use an index found before it. Re-find the item by identity.
- A schema change needs a migration, a version bump, regenerated `app_database.g.dart`
  and a test that upgrades from the previous version.
- **A migration from schema 9 onward must preserve data.** Block any step that
  drops or recreates `notifications` or `notification_history` (or their
  successors) without copying every row, and any change that loses `saved`
  flags. Check that the PR adds `drift_schemas/drift_schema_vN.json`, the
  generated `test/generated_migrations/schema_vN.dart`, and extends
  `test/database_upgrade_test.dart` so the upgrade is tested with seeded rows.

## Android
- Check Android 12 to 15 limits: foreground service starts, exported components,
  `PendingIntent` flags, notification channels.
- Listener lifecycle: connected, disconnected, rebind, process restart. State kept
  only in memory is lost on restart; persisted state must be read on start.
- Do not open system screens automatically on launch.
- Never read another app's notification extras without a try/catch.

## UI
- After an `await` in a widget, check `mounted` before `setState` or context use,
  except where the action must still finish (for example showing an UNDO snackbar).
- Lists of Dismissible or stateful rows need stable keys.
- `FutureBuilder` futures must not be recreated on every build.

## Worker and billing
- Errors from Google Play or OpenAI that are not the user's fault must not be
  reported as "no subscription" (use a 5xx).
- Test-only helpers (`/v1/models`, error `detail`) must stay behind
  `REQUIRE_SUBSCRIPTION=false`.
- Never put keys, service account JSON or keystores in the repository or logs.

## Release and CI
- Flutter version in `.fvmrc` must equal `flutter_pin` in `codemagic.yaml`.
- Release builds need JDK 21 or newer.
- Version bump goes through a PR; `main` is synced from `dev`; the tag is made on
  the merged `main` commit.

## Always run
`flutter analyze`, `dart format --output=none --set-exit-if-changed lib test`
(after `flutter pub get`), `flutter test`, and `npm test` in `worker/` when it
changed. State plainly what was not run on a real device.
