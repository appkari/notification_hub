# Notification Hub — AI Agent Guide

## Project Overview

Android-only Flutter app that captures, organizes, and manages notifications from all installed apps via `NotificationListenerService`. Built with Flutter 3.50.3 (pinned in `.fvmrc`, also read by Codemagic), Gradle 9.5.0 (wrapper), AGP 9.3.1 with built-in Kotlin.

**Package**: `in.appkari.notihub` (production) / `in.appkari.notihub.dev` (development)  
**Min SDK**: Android API 21+

## Critical Rules (MUST FOLLOW)

### 🔴 Git: Ask before every operation

> **BEFORE running ANY git command** (`git commit`, `git push`, `git tag`, `git merge`, `git checkout` of another branch, etc.) **I MUST stop and ask the user first.**
>
> I will NEVER proceed with any git operation — including commits, pushes, tags, merges, branch switches, or branch creation — without an explicit "yes, go ahead" from the user in that same conversation turn.

This applies even when:
- The user says "release the app" (commits + tags are implied but I MUST ask)
- A script I'm asked to run would do git operations (I MUST warn and ask before it runs)
- The change seems trivial or urgent
- The user gives multi-step instructions that include implied commits

**The ONLY exception**: The user explicitly says "commit" or "push" or "create a tag" as a direct instruction in the current message.

- **NEVER create release tags** (`prod@*`, `dev@*`) unless the user explicitly requests it via the release script (`scripts/release.sh`).
- **NEVER modify CI/CD workflows** (`.github/workflows/`) without explicit user request.
- **NEVER modify `pubspec.yaml` version** without explicit user request.

## Architecture

### State Management
Provider pattern (`package:provider`). Key providers:
- `NotificationProvider` — notifications, capture state, app exclusion, DB operations
- `ThemeProvider` — light/dark/system theme mode
- `SubscriptionProvider` — in-app purchase premium status

### Key Flows

```
NotificationListenerService (Android)
  → MethodChannel → NotificationService (Dart singleton)
  → NotificationProvider (ChangeNotifier)
  → UI (HomeScreen → NotificationListView → AppNotificationCard)
  → Drift DB (persistence)
```

### Data Layer
- **Drift** (`package:drift`) — local SQLite DB for notifications and history
  - `app_database.dart` — schema 10: one `Messages` table (`state` active/archived, `archived_at`, `snoozed_until`, `held_until`, `saved`) and `AppIcons` (one icon per package). `message_rows.dart` keeps the row and companion types the store seam still uses (`Notification`, `NotificationHistoryData`, `NotificationsCompanion`, `NotificationHistoryCompanion`)
  - `notification_store.dart` — `DriftNotificationStore` wraps DB operations; optional capabilities `HistoryImporter`, `MessageStore`, `DeadlineStore` (snooze and hold columns), `MessageSearch`
  - A message is one row of `messages`; dismiss changes `state` to `archived` on that row and undo changes it back (no copy between tables). `row_id` is the key: an app can reuse an id, so package + id is not unique. `idx_messages_package_id` is a plain (non-unique) lookup index. A stored message is told apart by `MessageKey` (package, id, title, text, time to the second) in saved flags, restore, import and export.
  - Shade removal: with the setting on, a running app removes a notification after it stored the row (`removeSavedNotification`). With the app closed, `NotiHubNotificationService.forwardPostedNotification` judges first (`ClosedAppRemoval`: setting on, no mirrored hide rule matches, rules not pending, text judgeable, removable, queue backlog <= 300), then writes the event with `removedNatively` via `PendingEventQueue.appendAndWait`, and only then cancels. Marked lines are exempt from the age limit (Kotlin and the Dart replay cutoff), the cap trim (hard cap 5000), `clear()` and same-key replacement; they leave only on ack. Hide rules are mirrored by `RulesController` (`markIgnoreRulesPending` before a save, `updateIgnoreRules` after, retried with backoff and on resume); native `IgnoreRulesMirror` ignores them while pending or unreadable. The Kotlin matcher `IgnoreRules` must stay in step with `Rule.matches`/`Rule.tryParse`, enforced by `test/fixtures/ignore_rule_vectors.json` (Dart and Kotlin tests). Change the matcher and the vectors together.
  - Active rows: `AppNotification.rowId` names the row; the provider hands out the values (clock microseconds, never reused) and uses `AppNotification.rowKey` for snooze, hold, tray-key maps, list keys and bulk selection. A post updates an existing active row in place only when it is the live update of it: same package, id and Android tray key (`NotificationProvider._liveIndex`; a post without a key falls back to the newest row with that package and id). Any other post is a new message and gets its own row. A row brought back by Undo has no tray key (it is not in the tray), so it is never updated or removed by the app, and cannot cancel a newer notification that has the same key. Source-app removal events use the same rule. Undo never replaces a row; restoring a message that is already active changes nothing.
  - Upgrade rule (#129): from schema 9 onward a migration never drops user data; see Review guidelines. Snapshots live in `drift_schemas/`, generated helpers in `test/generated_migrations/`, the harness is `test/database_upgrade_test.dart`.
  - Schema 9 has no data-preserving migration: upgrading from any older version drops the old tables (stored notifications and history are lost; rules, settings, exclusions and the blocked log live outside this database and are kept). Schema 10 (#130) migrates 9 to 10 in one transaction: it copies both old tables into `messages` (history becomes `archived`), moves the icons into `app_icons`, writes the snooze and hold maps read from SharedPreferences into the columns, and only then drops the old tables. The migration reads the preferences before its transaction (`LegacyDeadlineSource`) and removes the two old keys after the commit. A fresh install and an upgraded file run the same create code. A build older than schema 10 cannot open a schema 10 file (no downgrade).
- **SharedPreferences** — settings (excluded apps/channels, edited in Manage Apps; history days, theme, icon cache) and `snoozedOngoing`, the record of ongoing notifications snoozed through Android (an entry is dropped only when its time passes or its key is back in the bar, never because Android did not list it; a fresh entry is shown for 2 minutes even if unlisted; the record is read and written through `utils/async_lock.dart`; `utils/snoozed_reconcile.dart`). `excludeChannel` and `includeChannel` throw when saving fails and undo the in-memory change. The snooze and quiet-hours hold deadlines are columns of the message row since schema 10, not preferences

### Directory Structure

```
lib/
├── main.dart / main_development.dart / main_production.dart  (entry points)
├── database/     — Drift DB schema
├── models/       — AppNotification, NotificationChannelInfo, SubscriptionModel
├── providers/    — ChangeNotifier providers
├── screens/      — Home, Settings, Dashboard, History, Detail, AppManagement, Subscription
├── services/     — one file per collaborator; the provider only wires them. Native bridge and storage: NotificationService, NotificationStore, SavedMessages, IconCacheService, SubscriptionService. Ingest and rules: IngestPipeline (pure decision), InboxIngest (live capture), RulesController, RuleEngine, DeadlineLedger, QuietHoursController, SuggestionsController. Loading and edits: InboxLoader, InboxMutations, notification_mapper, notification_queries, StartupController, NativeQueueDrain (acks a queued event only after it was handled; failed events are retried as replays, given up after 3 attempts, forgotten when the native side replaced them), CaptureControl, ExclusionControl, RetentionController, BackupImporter and BackupService. Glue: SummarySync, AppActions, PersistedFlag, AppLifecycleWatcher, RowIdentity, WorkQueue. List the folder for the full set
└── widgets/
    └── home/     — PermissionRequestWidget, NotificationListView, AppNotificationCard, NotificationItemWidget

android/app/src/main/kotlin/in/appkari/notihub/
├── MainActivity.kt              — MethodChannel handler (launchApp, openAppInfo, etc.)
├── NotiHubNotificationService.kt — NotificationListenerService (capture, pending intents)
└── NotiHubBootReceiver.kt       — Boot receiver
```

## Key Patterns

### Widget Design
- Pure rendering widgets (stateless, no side effects)
- Composition over inheritance
- Smart callbacks (pass functions up, don't own state in leaf widgets)
- Spacing helpers: `heightSpacer()` / `widthSpacer()` (from `widgets/integer_multiple.dart`)
- All items in TODO.md must use `- [ ]` markdown checkboxes

### Naming
- Files: `snake_case`
- Classes/types: `UpperCamelCase`
- Variables/functions: `lowerCamelCase`
- Constants: `UPPER_SNAKE_CASE`
- 2-space indentation

### Imports
- Use `package:` imports with explicit `show` members
- Ordered and trimmed

## Flavors & Build

```bash
# Development
flutter run --flavor development -t lib/main_development.dart

# Production
flutter run --flavor production -t lib/main_production.dart
```

### Codegen & Lint
```bash
flutter pub get                          # get deps
dart run build_runner build               # run build_runner
flutter analyze                          # analyze/lint
dart format .                            # format
flutter test                             # run tests
```

## Release Process (Codemagic)

Codemagic watches git tags and handles all builds + Play Store deploys. The workflows live in `codemagic.yaml` at the repo root (edit that file, not the Codemagic UI). Flutter is pinned there as `flutter_pin` and a script fails the build if it differs from `.fvmrc`, so change both in the same PR as any toolchain upgrade, never to a floating value like `stable`. Java 21 is set in the same file.

Prod tags build the production flavor and upload to the Play **internal** track; the promote workflow then moves the same release to **alpha** (below). The prod workflow fails at its first step unless the tagged commit is on `origin/main`, and runs `flutter analyze` before the tests and the build.

**Creating a release (manual).** Nothing pushes to `main`, and nothing pushes a tag unless `--push` is given:
```bash
# 1. Version bump: branch release/bump-X.Y.Z from origin/dev, commit, push, PR to dev
bash scripts/release.sh bump 1.4.10        # or: major | minor | patch
# 2. Merge the PR, then merge dev into main through your normal flow
# 3. On the merged main commit: annotated tag prod@X.Y.Z (prints the push command)
git switch main && git pull --ff-only
bash scripts/release.sh tag                # add --push to push the tag (starts the build)
```
Both steps accept `--dry-run` (runs the checks, changes nothing). `tag` refuses unless the tree is clean, `HEAD` equals `origin/main`, `pubspec.yaml` has the version being tagged, and the tag exists neither locally nor on origin. `bump` refuses on a dirty tree, when the current branch is behind its upstream, when `origin/dev` cannot be fetched, or when `prod@X.Y.Z` already exists; rerunning after a partial run reuses the local bump branch. `tag dev` tags `origin/dev` as `dev@X.Y.Z` the same way. The old one-step `release.sh prod|dev` is refused. Tests for the script: `bash scripts/test_release.sh` (throwaway repos, not run in CI).

**Auto promotion to closed testing (alpha):** every `prod@*` tag also runs the `Promote Play release` workflow. It waits (up to about 50 minutes) until Codemagic has put that version code on the internal track, then promotes it to alpha as `completed`, without rebuilding. If the Codemagic build fails, nothing is promoted and the run fails. It can also be run by hand from the Actions tab with other tracks, a version code or a draft status. It uses the repo secret `PLAY_STORE_SERVICE_ACCOUNT`. Whether Play sends the release to review depends on the track and on Managed publishing in the Play Console.

**GitHub Actions**: The prod GH workflow (`release-prod.yml`) only runs `flutter analyze` + `flutter test` for validation. Codemagic handles all builds and deploys.

## Known Issues

- **launchApp fallback**: `MainActivity.kt` has a 3-tier fallback for opening apps: launcher intent → exported activity → app info settings page. Some deeply system-integrated apps may still fail to open — this is a platform limitation.
- **Icon cache**: SharedPreferences-based icon cache can grow unbounded. Needs LRU eviction.
- **Test coverage**: about 1,140 Dart test cases (`test` and `testWidgets`) in about 70 files under `test/`, the Worker has 38 tests (`npm test` in `worker/`), and there are nine Kotlin unit test files under `android/app/src/test/` that the `kotlin-test` job in `android-test.yml` runs with `gradle testDevelopmentDebugUnitTest` (the wrapper is not tracked). Not covered: the `NotificationListenerService`, `MainActivity` channel methods, the widget provider, real Play Billing and any on-device test. See `docs/PRD.md` section 11.5.

## Project TODO

See [TODO.md](TODO.md) for the feature roadmap, bug tracker, and tech debt backlog.

## Product Requirements

See [docs/PRD.md](docs/PRD.md) for the product as built at 1.4.9 (features, data model, Worker contract, privacy, known limitations).

## Review guidelines

- Use `.agents/skills/pr-review/SKILL.md` for pull request reviews, together with
  `.agents/skills/review-notification-hub/SKILL.md` for this repository's checks.
- Settings that change what is captured must reach both the Dart and the Android side.
- Turn the AI premium gate on in the app and in the Worker together, never one.
- Schema changes need a migration, a version bump and an upgrade test.
- A migration from schema 9 onward must keep notifications, history and bookmarks. Dropping a table (or its rows) is not allowed; copy the data into the new shape instead. Only versions older than 9 were allowed to drop (already shipped, do not copy that code). Process for a schema change: bump `schemaVersion`, write the step, run `dart run drift_dev schema dump lib/database/app_database.dart drift_schemas/` and `dart run drift_dev schema generate drift_schemas/ test/generated_migrations/`, commit the new `drift_schemas/drift_schema_vN.json` and `test/generated_migrations/schema_vN.dart`, and extend `test/database_upgrade_test.dart` (it fails if a migration loses rows or `saved` flags).
