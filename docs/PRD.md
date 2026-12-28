# Notification Hub - Product Requirements Document

Status: describes the product as built at version 1.4.9 (build 26, `pubspec.yaml` `1.4.9+26`).
Scope: sections 1 to 14 record what exists and how it must behave. Section 15 (added 2026-12-20) records owner decisions from a repository review and the target behavior where it differs from what is built, with the GitHub issues that track each change.
Claims were checked against code, tests and repository docs on the `dev` branch at commit `d5df3b7`. Where something could not be verified it is marked "not verified".

Contents

1. Summary and purpose
2. Problem and target users
3. Goals and non-goals
4. Principles
5. Platform, flavors, distribution and release process
6. Functional requirements (6.1 to 6.22)
7. Data model and storage
8. Architecture overview
9. Backend: Cloudflare Worker
10. Privacy and security requirements
11. Non-functional requirements
12. Release status and known limitations
13. Open questions and roadmap
14. Glossary
15. Review decisions and target behavior (2026-12-20)
- Appendix A: feature to issue and PR index
- Appendix B: key files map

---

## 1. Summary and purpose

Notification Hub is an Android-only Flutter app (package `in.appkari.notihub`, app name "Notification Hub") that reads every notification posted on the phone through Android's `NotificationListenerService`, keeps a searchable copy on the device, and lets the user triage them: group by app, dismiss with undo, bookmark, snooze, hide by rule, hold during quiet hours, copy one-time codes, and export or back up.

The product turns the notification shade, which is ephemeral and unsearchable, into a local inbox with history. It optionally removes captured notifications from the system shade so the shade stays clean.

One optional feature talks to a server: the AI rule helper turns a typed sentence into a notification rule through a small Cloudflare Worker (section 9). Notification text is never sent.

## 2. Problem and target users

### 2.1 Problem

- Android's shade drops notifications once they are dismissed or replaced. Missed OTPs, delivery updates and bank messages cannot be found again.
- Noisy apps (promotions, ongoing progress updates, repeated messages) bury important ones.
- Built-in notification history on Android is limited and has no search, rules or export.

### 2.2 Target users

- Today the only user is the owner of the app. The app is in testing on the Google Play closed testing "alpha" track. There is no external user base, no analytics and no feedback channel in the app.
- Decision (2026-12-20): the app is personal today and is planned to go public. Requirements that matter only for outside users (data kept across upgrades, Worker cost limits, premium correctness, Play policy) are therefore required before a production release (section 15).
- The intended audience is an Android user who receives many notifications, wants a local searchable record, and wants control over noise without sending message content to a third party.

### 2.3 Distribution state

- Published to the Play internal track and promoted to alpha by automation (section 5.4). Whether Google Play review has passed for the alpha track, and whether any production release exists, is not verified from the repository.

## 3. Goals and non-goals

### 3.1 Goals

- G1. Capture every notification the listener can see, reliably, including while the Flutter engine is not running.
- G2. Keep a local, searchable inbox and history with sensible retention and no data loss during normal operation.
- G3. Give the user control: exclusions, rules, quiet hours, snooze, bookmarks.
- G4. Protect the data: no notification text leaves the device; optional biometric lock; no cloud backup.
- G5. Let the user take their data out and bring it back (export, backup, import).
- G6. Prepare an optional premium tier (AI rules, rule suggestions) that can be switched on without a code rewrite.

### 3.2 Non-goals (as built)

- No iOS, web or desktop support. Those platforms were removed from the project.
- No account, sign-in, sync across devices or cloud storage.
- No server-side storage of notifications.
- No replying to notifications from the app, and no notification forwarding (Telegram, email, webhook). These appear in `TODO.md` as backlog only.
- No localization. Android strings exist as resources but only one language is shipped (not verified beyond the resource files).
- No telemetry or crash reporting in the app (no such dependency in `pubspec.yaml`).

## 4. Principles

1. Privacy first. Message text stays on the device. Network calls are limited and listed in section 10.
2. On-device by default. Rule matching, quiet hours, suggestions, OTP and smart chip detection all run locally. The suggestion engine is documented as pure and deterministic with no network (`lib/services/rule_suggestions.dart`).
3. Android only. The listener, widget, foreground service and Play Billing are Android features.
4. Fail safe. Unreadable settings turn features off rather than hiding or deleting data (quiet hours, per-app retention, privacy lock start locked).
5. Never silently drop. Held, snoozed and rule-hidden items are either kept or logged; destructive actions confirm or offer undo.
6. User choices reach both layers. A setting that changes what is captured must be applied in Dart and in Kotlin (rule in `AGENTS.md`).
7. Premium switches change together. The app switch and the Worker switch are turned on together, never one (`AGENTS.md`). Installed builds must already send the purchase token before either is turned on (#134, section 15).
8. Never remove what was not saved. A notification is removed from the system tray only after the app has stored it. Notifications the app does not keep (excluded apps and channels, notifications an ignore rule matches) stay in the tray. Decision 2026-12-20; built in #120, #123 and #124.
9. Upgrades keep data. From schema 9 onward a database upgrade must keep notifications, history and bookmarks (#129).

## 5. Platform, flavors, distribution and release process

### 5.1 Platform

- Flutter 3.50.3, pinned in `.fvmrc` and mirrored in `codemagic.yaml` (`flutter_pin`) and in `.github/workflows/android-test.yml`. A script in `codemagic.yaml` fails the build if they differ.
- Gradle 9.5.0 wrapper, Android Gradle Plugin 9.3.1 with built-in Kotlin, NDK 28.2.13676358, JDK 21 or newer (README, `codemagic.yaml`).
- `minSdk`, `targetSdk` and `compileSdk` come from the Flutter Gradle plugin (`android/app/build.gradle.kts`). `AGENTS.md` says minimum API 21; the exact resolved values were not verified.
- Play Billing Library 9.1.0 through `in_app_purchase_android` (`RELEASE_GUIDE.md`).
- Release build has code and resource shrinking enabled (`isMinifyEnabled = true`).

### 5.2 Flavors

| Flavor | Application id | App name | Entry point |
|---|---|---|---|
| development | `in.appkari.notihub.dev` | Notification Hub Dev | `lib/main_development.dart` |
| production | `in.appkari.notihub` | Notification Hub | `lib/main_production.dart` |

Run: `flutter run --flavor development -t lib/main_development.dart` (or production with its entry point).

### 5.3 Branches and CI

- Branches: `dev` is the integration branch; `main` is what gets tagged. Changes go through pull requests; "sync main with dev" PRs appear in history after each release.
- GitHub Actions `Tests & Lint` (`android-test.yml`) runs on push and pull request for `main`, `dev`, `develop`, `improve`: `flutter analyze`, `dart format --set-exit-if-changed lib test`, `flutter test`, and a separate `worker-test` job (`npm test` in `worker/`, Node 22).
- Codemagic also runs `flutter test` before building (both workflows).

### 5.4 Release process

1. Bump `pubspec.yaml` version in a PR, merge, then tag the merged `main` commit `prod@X.Y.Z` (or use `scripts/release.sh prod`, which pushes straight to `main` and is not suitable for a protected branch). Dev builds use `dev@X.Y.Z`.
2. Codemagic (workflows in `codemagic.yaml`):
   - `prod@*`: runs tests, builds the signed production app bundle (`flutter build appbundle --release --flavor production`), uploads to the Play internal track (`submit_as_draft: false`).
   - `dev@*`: builds the development APK and keeps it as an artifact only. It is not deployed.
3. GitHub workflow `Promote Play release` (`promote-play-release.yml`) runs on every `prod@*` tag. It checks that the tag version equals `pubspec.yaml`, waits up to about 50 minutes for the version code to appear on the internal track, then promotes the same release to the alpha track as `completed` without rebuilding. It can also be started by hand with other tracks, a version code, a draft or in-progress status and a rollout fraction. It needs the repository secret `PLAY_STORE_SERVICE_ACCOUNT`.
4. Promotion to production is manual (run the same workflow with target `production`, preferably as draft or small staged rollout). Not done yet.
5. Toolchain upgrades change `.fvmrc`, Gradle wrapper, AGP, NDK and `flutter_pin` in one PR.
6. Shorebird: `RELEASE_GUIDE.md` describes optional code-push patches (`scripts/patch.sh`) and `shorebird.yaml` is bundled as an asset with app ids for both flavors. The Codemagic and GitHub workflows do not use Shorebird, and no Shorebird package is in `pubspec.yaml`. Whether a Shorebird baseline release exists for any shipped build is not verified, so treat code push as documented but not part of the shipping pipeline.
7. Tags seen in the repository include `prod@1.4.8` and `prod@1.4.9`. GitHub "Releases" were last created at `prod@1.3.2` and are not maintained per tag.

## 6. Functional requirements

Status values: Shipped (version) means present in `dev` at 1.4.9. Versions come from the version-bump PRs in Appendix A. A few features were merged between bumps; for those the version is "1.4.7 to 1.4.8" style ranges from PR order and is approximate.

### 6.1 Notification capture and removal sync

Status: shipped since 1.0 (core); hardened in 1.4.7 to 1.4.9.

Behavior
- `NotiHubNotificationService` (Kotlin `NotificationListenerService`) receives every posted notification. If listening is paused or the app or channel is excluded (section 6.8), it is ignored and left in the shade.
- Posts for the same tray key are debounced for 300 ms so fast progress updates do not flood Dart (issue #8).
- Title falls back through title, big title, conversation title and ticker; text falls back through text, big text, text lines, last message, sub text, summary text and ticker.
- Each event carries package, app name, id (a tag becomes part of the id), tray key, timestamps, channel id and name, an icon, and whether the notification has a content intent.
- With "Remove Notifications from Shade" on (default true, setting `removeSystemTrayNotification`), the app removes a notification from the shade after it stored it (Dart asks Android to remove that key). Notifications a rule ignores, excluded notifications and ongoing ones Android does not let us remove are never removed. While the app is not running, the listener removes the notification itself, and only when the app would keep it. It first judges, then writes the event to the pending queue marked `removedNatively`, waits until the line is in the file, and only then cancels. It judges "kept" when: the setting is on; the app or channel is not excluded; Android lets a listener remove it; the queue holds at most 300 events; the mirrored hide rules were read, no rule change is pending, and none matches; and the text is judgeable (see below). Guarantees: a marked event is never dropped by the 24 hour age limit (native or in the Dart replay), by the 500 event trim, by `stopListening` clearing the queue, or by replacement through a newer post of the same tray key; it leaves the queue only when the app acknowledges it. The only limit is a hard cap of 5000 marked events, past which the oldest are dropped and logged (unreachable in practice because of the 300 event backlog check). Not guaranteed: a power loss between the write and the flush, and an uninstall or "clear data". Rule mirror: the app pushes its enabled hide rules to native storage (`updateIgnoreRules`, native prefs `notihub_rules`) at every start and every rule change. Before it saves a rule change it sends `markIgnoreRulesPending`; the native side then removes nothing until a push succeeds. A failed push is retried with backoff (2 s, 10 s, 30 s, 2 min, 5 min) and again whenever the app resumes. Kotlin `IgnoreRules` is a port of `Rule.matches` and `Rule.tryParse`; the vectors in `test/fixtures/ignore_rule_vectors.json` are run by `test/ignore_rule_parity_test.dart` and `IgnoreRulesTest.kt` so the two cannot drift. Text is judged on what the queue keeps (each string clipped to 2000 characters on a code point boundary), at the local hour of the post time clamped to now. Text containing characters whose lower-casing could differ between Dart and the JVM (cased letters outside ASCII, Latin, Greek and Cyrillic, a final sigma, a dotted capital I) is not judged and stays in the shade. If the mirrored rules are missing or unreadable (for example before the first start after an update), nothing is removed. A hide rule whose word is in a script that cannot be compared safely (for example Armenian or Cherokee) makes the mirror unreadable, so native removal is off while the app is closed; the settings text says so. If the app later gives up on a marked event after 3 failed attempts, the text is lost: it is logged (package and seq, no text) but the line is not kept, because acks are by sequence number and keeping one line would block every later ack. A retry of a failed rule push waits while a rule change is being saved. A running app keeps removing after it stored the row, so the two never both remove.
- Removal sync: with "Remove from app if source app removes notification" on (`removeIfSourceAppRemoves`, default off), when the source app removes a notification the matching active row is dismissed into history. Updates and removals match by package, id and tray key only (section 7.4).
- If the Flutter engine is not running, events are appended to a durable on-disk queue (6.1.1) and replayed on next start.
- Capture can be switched off by the user (`captureUserPaused`); the app then never starts listening on its own until it is switched on again. While it is off the home screen says "Capture is off" with a "Turn on" button; it asks for notification access only when Android has not granted it.
- The listener asks Android to rebind when the system drops it, restores the saved listening choice after a reboot or process restart, and posts a "stopped" notice only if the system destroyed the service while access is still on and the listener has not reconnected within 60 seconds (a normal unbind and rebind shows nothing).

6.1.1 Pending event queue
- `PendingEventQueue.kt`: JSON lines in `notihub_pending_events.jsonl`, each with an increasing `seq`. Max 500 events (trimmed to 400), max age 24 hours, strings capped at 2000 characters, corrupt lines skipped, one background thread for all file work.
- Dart drains the queue at start and on each native signal, processes events through the serial queue, and acknowledges an event only when handling it succeeded: saved, or dropped on purpose by a rule or an exclusion (`drainPendingEvents`, `ackPendingEvents`). Live events use the same path. Acks are by sequence number, so an event whose handling threw (a failed database write) is not acknowledged and neither is any later event; they stay in the file, the native side sends them again (`redeliver`) at the next drain, and a retry runs after 30 seconds. Events already handled are not run again, and a retry is judged as a replay so it never overwrites a newer row with older content. A failed event that the native side replaced meanwhile (a newer post of the same tray key) or expired no longer holds back acks and stops the retry timer. After 3 failed attempts (`NativeQueueDrain.maxAttempts`, counted per app start) the event is logged and dropped, so one event that can never be saved does not hold back the others. Events older than one day are not replayed (`pendingEventMaxAge`).
- A replayed event is judged by the time it was posted (rules hours, quiet hours), and an older replayed post never overwrites a newer stored row.

Edge cases
- Apps that reuse an id for unrelated messages produce separate rows (6.1.2).
- A notification with no text keeps an empty body.
- Rapid ongoing updates (installs, downloads) update one row in place.
- A "Boot" receiver reminds the user to re-enable access after reboot only when listening was active before.

6.1.2 Row identity
- Each active notification has its own `rowId`. A post updates an existing row only when it is the live update of it (same package, id and tray key). Any other post is a new row.
- Undo brings a message back as a new row without a tray key. If a live update then arrives for the same app and id, two rows exist by design (section 12).

Acceptance criteria
- A notification posted by another app appears in the inbox within the debounce window and is removed from the shade when the removal setting is on.
- A notification posted while the app process is dead appears after the app starts, once, in order.
- Excluded apps and channels are never saved and never cancelled from the shade.
- Two different messages that share package and id are both visible.
- After "source app removes notification" with the setting on, the row disappears from the inbox and appears in history; with the setting off, it stays.
- Switching capture off in Settings stops capture across restarts.

Known gaps against these criteria (2026-12-20, see section 15): the app start clears unsaved notifications from the tray (#120); progress updates can push real events out of the pending queue (#121); a notification removed within 300 ms is never saved (#122); live events are not durable before the database write (#123).

### 6.2 Home screen

Status: shipped.

Behavior
- Inbox grouped by app (`AppNotificationCard`), newest first, paginated in pages of 20 (`loadMoreNotifications`). Pull to refresh reloads.
- Each card shows the app icon and name, its items, smart chips (6.12) and an OTP copy chip. Tap opens the source app (3-step fallback in `MainActivity.kt`: launcher intent, exported activity, app info page).
- Swipe to dismiss moves an item (or a whole group) to history with an UNDO snackbar.
- Long press or card menu: Exclude app, Notification settings, App info; per item: Exclude channel, channel settings.
- A draggable round "Clear All" button (remembers its position, `clearButtonPosition`) clears everything after a confirmation. Snoozed and quiet-hours-held items are not cleared. Swiping an app's card away also leaves its snoozed items. Only the cleared notifications leave the shade. Snoozing one takes it out of the shade; one Android does not let the app remove (by the button or by a snooze rule) is snoozed in Android until the same time, and a rule does not snooze it again when Android gives it back unchanged. A group summary leaves the shade only after its group's other notifications have.
- Search field filters by title, text or app name (every word must match; the body is ignored while hidden by privacy, 6.14).
- Digest card at the top when quiet hours hold items (6.7).
- Below the saved notifications, an "Ongoing" section lists the notifications in the shade that the user cannot dismiss (6.3).
- Bulk select: long press starts selection; app bar offers select all, save or unsave, share, dismiss and details. Search is locked while selecting.
- Error state with Retry when the database read fails (one automatic retry first).
- First launch shows a permission request widget and an access sheet ("Allow access", "Not now").

Acceptance criteria
- Dismiss then UNDO restores the same text as an active row.
- Clear All shows "N notifications cleared" with UNDO, and UNDO restores the cleared items.
- Search "foo bar" shows only items containing both words in title, body, app or channel.
- Bulk save marks every selected message; bulk dismiss moves them all to history.
- A failed database read shows Retry and does not show an empty inbox as if nothing existed.

### 6.3 Persistent section

Status: shipped in 1.4.0 (PR #32). The "Silent" section that shipped with it was removed: silent notifications are treated like any other and are no longer listed separately.

- "Persistent" lists notifications the user cannot dismiss: those with the ongoing, no-clear or foreground-service flag. On Android 14 and later users can swipe those away, so only calls, media notifications and ones Android marks as not dismissable are listed. Tapping one asks to snooze it (default 7 days) using Android's snooze API; Android may refuse. Snoozed ones stay listed with their return time. A button opens the app's Android notification settings. Each snoozed row has an "Unsnooze" button (experimental): Android gives a listener no unsnooze call, so the app snoozes the same key again for 1 ms and then looks in the notification bar; if Android ignored it, the app says so and the row stays.
- Acceptance: a dismissable notification is not listed; an ongoing notification is never removed by the app.

### 6.4 Snooze

Status: three mechanisms. The user's own snooze (per row) is new after 1.4.15.

- User snooze: the clock button on an inbox row offers 1 hour, 3 hours, this evening (before 5 pm), tomorrow 9:00 and next week. It uses the same row deadline as a rule snooze, takes the notification out of the shade, and keeps a record in `manualSnoozes`. An identical repost keeps the snooze; new text ends it. When it ends the row returns, Notification Hub posts a "Snooze ended" reminder naming the app only (also when the app is closed; inexact alarm, so it can be late; set again after reboot and app update), and the Snoozed tab shows an unread badge and lists it under "Back now" for up to 7 days.
- Navigation: a bottom bar with Inbox, Saved, Snoozed, History and Settings. Saved and snooze buttons are on each inbox row. The Snoozed tab lists what is waiting (with Unsnooze), what came back, and the persistent ones Android is holding.

- Rule snooze (6.5): a matching notification is saved but hidden for N minutes (1 to 1440), then returns. Deadlines persist in the `snoozed_until` column of the row (schema 10; before that in `rule_snoozed_until_v1`). A running snooze is not extended by later updates of the same row. Folding a repeat keeps the original deadline.
- Ongoing snooze (6.3): Android-level snooze of ongoing notifications, tracked in `snoozedOngoing`. The persistent list on the Snoozed tab is judged against what Android reports as snoozed (`getSnoozedNotifications`, Android 8 and later): an entry Android does not list is shown for 2 minutes after the app snoozed it (the record stores `snoozedAt`; the view reloads 5 seconds and about 2 minutes after a snooze), then hidden from the list but kept in `snoozedOngoing`, because Android can report an empty or partial list for a moment or may not list snoozes made through this listener; one Android holds that the app did not snooze is shown, if it is a persistent one, as "Snoozed" (Android does not report one) and is not saved. An entry leaves `snoozedOngoing` only when its return time has passed (or is more than 8 days away) or its key is back in the notification bar; reading and writing the record is serialized; the record is written only when its entries really change. When Android's list cannot be read, the app's own record is shown for entries whose time is in the future and that are not in the bar. Limits: a snooze undone in the Android UI while the app was closed stays listed until its time passes when Android's list cannot be read, and a key snoozed again through the Android shade keeps the app's older return time while the record entry lasts.
- Rule-snoozed items are left out of the visible list, the widget count and the status notification count, and Clear All does not clear them (stated in its confirmation dialog).

Acceptance
- A snooze rule hides the row immediately and it reappears when the time passes without restart of the app being needed (timer re-armed on load).
- Dismissing a row removes its snooze entry.

### 6.5 Rules

Status: rules engine and Rules screen 1.4.6 (PR #58); manual editor and suggestions in 1.4.8 (PRs #98, #101); AI helper worker 1.4.4 (PRs #47, #48).

Model (`lib/models/rule_model.dart`)
- Fields: `name` (1 to 80 chars, required), `action` (`ignore`, `snooze`, `important`), `snoozeMinutes` (1 to 1440, required only for snooze), lists `appNames`, `packages`, `channels`, `anyWords`, `allWords`, `notWords` (each at most 20 entries, lowercased), and `fromHour`, `toHour` (0 to 23, both or neither).
- Parsing is strict: unknown action, wrong types, partial hour pairs or a rule with no condition are rejected (`Rule.tryParse`), because rule JSON can come from AI, backups or files.
- Matching: all given conditions must hold. App, channel names use "contains" on lower-cased text; package is an exact match; words are searched in title plus body; `notWords` exclude; the hour window can wrap midnight (for example 22 to 7). Time is local; replayed events use their post time.
- Limit: 50 rules on this device (`RuleStore.maxRules`). Adding past the limit returns false.
- Storage: JSON list in SharedPreferences through `RuleStore`; each stored rule has an id and an `enabled` flag.

Evaluation (`rule_engine.dart`)
- All enabled matching rules combine. Ignore wins over everything. The longest snooze wins. Important can combine with snooze.
- Rules are evaluated on new posts and on in-place updates (new text may match). With no rules the path is skipped.
- Ignore: the notification is not saved; if it was an update of a stored row, that row is deleted. A blocked-log entry is written (6.6). An ignored notification stays in the system tray (decision 2026-12-20, #124); only the app does not keep it.
- Snooze: saved but hidden until the deadline.
- Important: marks the item as important, and it is not held by quiet hours (6.7).

Rules screen (`rules_screen.dart`)
- Lists rules with a one-sentence description (`describeRule`), a switch to enable or disable, tap to edit, and swipe to delete.
- "New rule" opens the manual editor. A text box "Describe a rule" sends the sentence to the AI helper.

Manual editor (`rule_editor_screen.dart`)
- Name, action chips, snooze minutes (for snooze), app picker, channels, any, all and not words, optional hours with 00:00 style pickers; "Save rule"; unsaved-changes confirmation. Needs no subscription and no network.

AI rule helper
- Typed sentence (1 to 300 chars) plus up to 50 app names go to the Worker (section 9). The reply is parsed with the same strict parser; the user confirms before saving. An unclear result shows a hint to name an app, words or a time and an action.
- Errors surfaced: subscription required, daily limit, bad text, network, generic failure.
- Gating: `kAiRulesRequirePremium = false` in `lib/services/ai_rule_client.dart`. While false, anyone can use it; the app still sends the purchase token when it has one (the Worker ignores it). See 6.22.

Suggestions from history (`rule_suggestions.dart`, `RuleSuggestionsSection`)
- Computed on the phone from archived history; no network. Only the last 7 days count, up to 5000 newest rows.
- Needs at least 15 items in one app or channel; a word is suggested for hiding when at least 60 percent of those items contain it. An app with at least 30 items and no dominant word gets a 60 minute snooze suggestion. At most 3 suggestions are shown.
- "Not now" hides a suggestion for 30 days (`suggestion_store.dart`). Accepting saves a normal rule through the add-rule path.
- While "hide message text" is on, suggestion text and rule names use masked wording (no message words).
- Behind the same premium switch as AI rules: when on, non-premium users see a premium banner instead (code path present; switch currently off).

Edge cases
- A rule that would match nothing specific (no condition) is rejected.
- Backup import re-parses every rule and skips invalid or duplicate ones (cap 1000 in a file, then the 50 local limit applies).

Acceptance criteria
- An enabled ignore rule prevents a matching notification from showing up in the inbox and creates one blocked-log entry. It also stays in the system tray.
- A snooze rule for 60 minutes hides the item and it returns at the deadline.
- An important rule on a low-priority app inside quiet hours keeps the item in the inbox.
- Disabling a rule makes it inert without deleting it.
- An invalid AI answer never creates a rule.
- The 51st rule cannot be added.

### 6.6 Blocked log

Status: shipped 1.4.8 (PR #97).

- Shows notifications that an ignore rule hid. Only rule blocks are logged. Excluded apps and channels are dropped on the Android side before Dart sees them, so they are not in the log (the original issue #67 title mentions exclusions; the built feature covers rules only).
- Storage: one JSON file `notihub_blocked_log.json` in the app support folder; max 200 entries, max age 7 days; body cut to 200 characters; fields capped at 200. Not in the database, exports, backups or any network call. Excluded from Android backup rules.
- Entry actions: Restore (saves it as a normal notification without re-applying rules; refuses to overwrite a newer visible message of the same app and id), Turn off rule (disables the rule that hid it and removes that rule's entries), Clear log (confirm).
- Hide-message-text applies to log rows (not verified in detail).
- Acceptance: a hidden notification appears in the log with the rule name; Restore makes it visible; Turn off rule makes the rule show disabled in Rules.

### 6.7 Quiet hours and digest

Status: shipped 1.4.8 (PR #99). Off by default.

- Settings: enabled, start and end minute, days of week bit mask. Window includes the start minute, excludes the end; start later than end crosses midnight, and the day mask names the day the window starts; start equal to end means no window. Uses local wall-clock time; across daylight saving it follows the clock. Invalid or unreadable values turn quiet hours off and nothing is held.
- Only apps marked low priority (Manage Apps) are held. "Important" rule matches are never held. Judging uses the post time, not the processing time.
- Held items stay in the database, search and export; they are left out of the main list, the widget count and the status notification count until the window ends. A digest card at the top says how many, from which apps, and when they return; tap to expand; "Move to inbox now" releases them.
- Changing settings releases all held items first, so a change never leaves anything hidden.
- Holds persist in `quiet_hours_held_until_v1`; low priority apps in `quiet_hours_low_priority_apps`.
- Acceptance: with a 22:00 to 07:00 window, a low-priority app post at 23:00 is in the digest, not the list; at 07:00 it is in the list. Un-marking the app releases its held items. Turning the feature off releases all.

### 6.8 Excluded apps and channels

Status: shipped (apps in early versions, channel controls 1.4.4 PR #44, remove button PR #45, new-app prompt 1.4.6 PR #59).

- Exclude an app from the home card menu or the Manage Apps screen (app list with search, background apps toggle, checkbox, UNDO). Manage Apps also keeps excluded apps, and apps with a channel off, in the list (even system apps hidden by the background switch) so they can be included again; an excluded app that is no longer installed is dropped when the screen loads.
- Exclude a channel from an item menu, notification detail ("Stop saving this channel", with Undo) or Manage Apps: an app that has seen channels shows a channels button that opens a sheet with one switch per channel (channels excluded but never seen are listed by id). An app that is not excluded but has channels off carries a tag beside its name, "N channels off". Channels switched off for apps that are no longer installed are listed under a "Removed apps" entry at the top of Manage Apps, where each can be switched back on (the sheet says so when none are left). Saving a channel switch can fail; the switch then goes back and the home card and detail screen show "Could not save the channel setting". Stored per package|channel key. Settings has no separate excluded or channel list.
- Exclusions are stored in SharedPreferences (`excludedApps`, `excludedNotificationChannels`) and pushed to Kotlin (`updateExclusions`, native prefs `notihub_exclusions`). The Kotlin side filters first and leaves the notification in the shade.
- Excluding an app moves its existing inbox rows to history, deletes them from the active table and removes them from the shade; the call returns the removed rows so UNDO can restore them. New posts from an excluded app are left alone in the shade.
- New apps: when an app is installed after the last time the user was asked, a notification "New app: X" and a dialog ask whether to track it. The first run only records what is installed. The app's own packages are skipped. Needs `QUERY_ALL_PACKAGES`.
- Acceptance: an excluded app's notifications never enter the database and stay in the shade; removing the exclusion restores capture; a channel exclusion affects only that channel.

### 6.9 Per-app retention and history

Status: history 1.0; search and OTP 1.4.4 (PR #44); per-app retention 1.4.8 (PR #93, #94).

- Cleared and dismissed notifications go to `notification_history` with an `archivedAt` time. History screen groups by app, newest first, with a search box (title, text, app or channel; hidden body excluded).
- Global retention in Settings "Keep History For": 1, 3, 7 (default), 14, 30 days or Forever (0).
- Per-app override in Manage Apps: 1, 7, 30, 90 days or Forever. A value that cannot be read becomes Forever, never the default. Lowering retention asks "Keep less history?". If the stored map is unreadable, cleanup is paused and the user can reset per-app settings.
- Cleanup runs on the first history load after the app starts, then at most once an hour and when a retention setting changed (not on every archive; archiving adds the row to the in-memory list without re-reading the table). It never deletes bookmarked (`saved`) rows. Overrides are included in backups; on import local settings win and an incoming setting shorter than the default is skipped.
- Acceptance: with 7 days, an unsaved entry archived 8 days ago is removed at next cleanup; a saved one stays; an app set to Forever is kept.

### 6.10 Saved notifications (bookmarks)

Status: shipped 1.4.7 (PR #87).

- Bookmark from bulk selection or the detail screen (Save and Unsave buttons). A bookmarked message is kept through history cleanup (Settings: "Bookmarked items kept through cleanup"). Settings > Saved Notifications lists them (active and history), each message separately.
- Identity: `MessageKey` (package, id, title, body, time to the second) so an app that reuses an id does not merge bookmarks.
- Share: system share sheet for a notification or selection (PR #87, #89).
- Acceptance: saving one message does not save another with the same package and id; bookmarks are in backups and imported by turning `saved` on.

### 6.11 Repeat and duplicate folding

Status: shipped 1.4.8 (PR #90). On by default (`collapseRepeats`).

- The same message (same app, channel, title and text, non-empty text) posted again under a new id within 60 seconds is folded into the existing row: it takes the newer id and text, keeps the saved flag, the snooze deadline and tray keys of earlier posts, and all folded tray entries are cancelled on dismiss. An older, late copy changes nothing visible.
- Toggle: Settings > Capture > "Collapse repeated notifications".
- Acceptance: two identical posts 30 seconds apart under different ids show one row; 90 seconds apart show two; turning the setting off shows two.

### 6.12 Smart chips and OTP copy

Status: OTP 1.4.4 (PR #44, #46); other chips 1.4.8 (PR #91).

- OTP: a 4 to 8 digit code (or 3+3 pair, or prefixed such as "G-123456") in text that also has a keyword (otp, code, login, password, verify, pin and similar). Skips money, card endings, times, dates, percentages and phone numbers. Chip "Copy <code>" copies and shows "Code copied".
- Smart chips (`smart_chips.dart`): links (http and https only), tracking numbers (UPS 1Z, Amazon TBA, S10 such as EE123456789IN, and 12 or 15 digit courier numbers only when the text mentions tracking or a shipment), phone numbers (international with "+", or an Indian mobile after a word such as "call"), dates (named month or year-first formats only). At most 3 chips per notification, only the first 4000 characters scanned. Links and phones open; tracking numbers and dates copy.
- Detection is deliberately conservative: a missed chip is better than a wrong one.
- Acceptance: "Your OTP is 482913" shows a copy chip; "Rs 4829 debited" does not; a bare 12 digit number without tracking words shows no tracking chip.

### 6.13 Home screen widget

Status: shipped 1.4.8 (PR #95).

- Resizable Android widget (min 180 x 110 dp, `updatePeriodMillis` 0, updated by the app) showing the count of visible saved notifications. Tapping opens the app.
- Opt-in "Show latest items on home screen widget" (off by default) lists app and title of up to 3 latest items (each clipped to 60 characters). Turning it off clears the item text immediately. The Kotlin side drops items unless the summary says the user opted in.
- Held and snoozed items are not counted. Send failures keep the last summary and retry; stale failures and sends after dispose are ignored.
- Widget storage `notihub_widget` is excluded from Android backup rules.
- Acceptance: with the opt-in off, no notification text is ever written to widget storage; the count matches the inbox.

### 6.14 Privacy lock and hide message text

Status: shipped 1.4.8 (PR #96).

- Biometric app lock: biometrics with device PIN, pattern or password fallback (`local_auth`, `biometricOnly: false`). Turning it on needs a device lock screen and a successful authentication. A new process always starts locked; failed or errored authentication stays locked. Grace periods: 0, 60 (default) or 300 seconds after leaving the app.
- While the lock is on, `FLAG_SECURE` is set on the window (blanks the recents preview, blocks screenshots).
- "Hide message text": message bodies are replaced by a placeholder in lists, history, suggestions and rule names; one message can be revealed at a time and the reveal is tied to that text only (a new text under the same id is hidden again). Search ignores hidden bodies. Storage, export and rule matching still use the real text.
- Settings keys: `privacy_lock_enabled`, `privacy_lock_grace_seconds`, `privacy_hide_message_text`.
- Acceptance: with the lock on, cold start shows the lock first; cancelling authentication leaves the app locked; with hide text on, typing a word that only appears in a hidden body finds nothing.

### 6.15 Export, backup and import

Status: export 1.4.7 (PR #88); backup and import 1.4.8 (PRs #92, #94).

- Export history (Settings): active plus history, one entry per message, as JSON or CSV through the share sheet. Fields: package, appName, id, title, body, timestamp (UTC ISO), channelId, channelName, saved. Icons are never included. "Nothing to export" and "history could not be loaded" are explicit messages.
- Back up everything: JSON file `{"app":"notification_hub","format":2,"exportedAt","notifications","rules","retention"}` shared by the user (not stored by the app, not uploaded by it). Format 2 (schema 10) adds `"state"` (`active` or `archived`) to each notification; snoozes, holds and icons are never written. Format 1 files, the bare list of "Export history" and files with a newer format are handled as before (format 1 and 2 are read, newer is refused).
- Import / restore: picks a backup or an exported JSON file. Validated before anything is written: max 25 MiB, max 100000 notifications, max 1000 rules, a newer format is refused with a message, malformed entries are counted and skipped, duplicates inside the file are counted. Imported messages go to history (state `archived`, whatever `state` the file says: a backup never brings notifications back into the active list) and are skipped when the same message already exists; bookmarks are applied to stored copies; rules are added unless identical or the 50 limit is full; per-app retention is added for apps without a local setting. Nothing existing is deleted or overwritten. A database read failure aborts before writes.
- Acceptance: export then import into a fresh install reproduces the messages as history, the rules and the bookmarks; importing the same file twice adds nothing the second time.

### 6.16 Status notification

Status: shipped (updated 1.4.5, PR #52).

- Optional, on by default after 1.4.10 (Settings, "Keep App Running in Background"; turned off by the user it stays off; stored as `keepaliveService` in the app preferences and `pref_keepalive_enabled` in `notihub_prefs`). When it is on and listening is on, a persistent ongoing foreground notification titled "Notification Hub" (channel "Notification Hub Active"; keepalive service, `specialUse` foreground service type, notification id 9998) shows a custom view with up to 8 app icons of the latest saved apps and the saved count. Android 14 and later let the user swipe it away, so its delete intent starts the service again and the notification comes back; turning the setting off removes it for good. With nothing saved it says "All clear!". While the app is not running, the listener adds each post it queues to the count and icons (one per tray key; posts a hide rule matches and excluded ones are left out). These are provisional: quiet hours, rule snoozes and folding are only applied when the app runs next and replaces the numbers with its own. It helps keep the app process and listener alive and survives restarts (count and icons persisted in `notihub_prefs`; the boot receiver restarts it only when listening and the setting were both on). If it is down while both are on, the listener tries to start it when it reconnects and on each post it handles; Android 12 and later can refuse that start from the background unless battery optimisation is off for the app. The new-app notice (see "New apps") is posted by this service, so it also needs the setting on. With the setting off, nothing is shown and capture still works.
- Held and snoozed items are left out. Tapping opens the app.
- Acceptance: the count equals the visible inbox count after capture, dismissal and a process restart.

### 6.17 Dashboard

Status: shipped.

- Settings > Dashboard: notifications per app and per day, an hourly (0 to 23) histogram, and a rate computed over at least one day. Source is stored notifications.
- Acceptance: counts match stored rows (not verified on device). Richer analytics (heatmaps, trends) are backlog.

### 6.18 Notification detail

- Tap-through from a row: full title and text, app, channel, time, a Technical Details block, "Stop saving this channel" (with undo), "Open system channel settings", open the source app, and Save and Share buttons in the app bar.

### 6.19 Settings

Sections as built (headings other than Capture and Help are approximate): Theme (System, Light, Dark), Capture (Notification access status and switch, Remove from app if source removes, Collapse repeated notifications, widget items opt-in, Notification Listener Service state, Remove Notifications from Shade, tip to lock the app in Recents with vendor examples, Keep History For), Help (Send Test Notification), then entries for (Dashboard, Saved Notifications, Export history, Back up everything, Import / restore), Manage Apps (apps and channels), Rules, Blocked log, Premium (Subscription and AI rules), Quiet hours, Privacy, About (version from the app, 1.4.9 fix PR #115) and Privacy Policy (in-app text). Theme mode key `themeMode`.

Acceptance: every capture-affecting switch takes effect without an app restart and is applied natively where relevant.

### 6.20 Notification access onboarding

- On first open and when access is off, the home screen shows a permission request and an access sheet. Settings has a switch that opens the system notification-access list. On resume the app re-checks the permission. If the listener is off after a reboot, a notification asks the user to re-enable (6.1).

### 6.21 Undo

- Dismissing one item, a group, a clear, or a bulk dismiss offers UNDO. Undo restores each message from history as an active row with a new row id and no tray key, never replacing a newer message under the same package and id; restoring a message already active changes nothing. Exclusions also offer UNDO.

### 6.22 Subscription and premium

Status: code shipped 1.4.0 onward (billing PR #35, readiness PR #79); gate currently OFF.

- Product: Play subscription `notihub_monthly_premium` (`SubscriptionService.monthlySubscriptionId`, Worker var `PLAY_PRODUCT_ID`). `SUBSCRIPTION_SETUP.md` suggests base plan id `monthly-premium`; the real Play Console product state is not verified.
- App side: `in_app_purchase` with Play Billing 9.1.0, `SubscriptionService` (singleton, purchase stream, restore), `SubscriptionProvider`, Premium screen (price from the store, status, a feature list that currently names AI rules). The record kept in SharedPreferences (`subscription_data`) holds status, product id, order id, dates and price, and never the purchase token. The token is held in memory only (`SubscriptionService.purchaseToken`) and comes back from Play Billing (restore) at app start, on resume and when the user taps Restore purchases on the Premium screen; `refreshSubscriptionStatus` restores too (resume restores are throttled to once per 5 minutes, never run concurrently, and do not touch the provider loading state). A restore that completes and reports no purchase for `notihub_monthly_premium` drops the in-memory token and clears the stored premium record (refund, revocation); a restore that cannot reach the store or reports an error changes nothing. Every purchase Play marks as needing acknowledgement is acknowledged (`completePurchase`) even when saving the record failed, because Play refunds unacknowledged purchases after 3 days; the next restore saves the record. An older record that still has a `purchaseToken` is rewritten without it on first load (idempotent; a failed rewrite keeps the status and is retried next load). Local expiry is an estimate; a restored order Play still reports gets a 3 day grace.
- Offline: when Play cannot be reached the stored status and expiry still drive the UI, but there is no token. When premium is required, an AI call then stops before sending and shows "Your subscription could not be verified. Try again online." (after one more restore attempt). With the switch off nothing prompts, and the token is still sent when there is one.
- Switches (must be changed together):
  - App: `kAiRulesRequirePremium` in `lib/services/ai_rule_client.dart` is `false`. Also gates the suggestions section and the Rules screen AI box.
  - Worker: `REQUIRE_SUBSCRIPTION = "false"` in `worker/wrangler.toml`.
  - Tests lock both off: `test/release_switches_test.dart` and `worker/test/release_switch.test.js`.
- While off: AI rules are free and rate-limited per IP (section 9), the app still sends the purchase token when it has one (the Worker ignores it), `/v1/models` is open and error details are returned.
- When on: AI rules and suggestions need an active subscription; the app sends the in-memory purchase token (read at request time, never from storage); the Worker verifies it with the Play Developer API and rate-limits per token.
- Premium launch plan: see section 13.
- Acceptance: with both switches on, a user without an active subscription sees the premium banner and gets 402 from the Worker; with an active subscription a rule is created; with both off, anyone can use the helper.

---

## 7. Data model and storage

### 7.1 Drift database (`app_db.sqlite`, schema version 10)

Location: `getApplicationDocumentsDirectory()/app_db.sqlite`.

Table `messages` holds every stored message, active or archived: `row_id` (auto-increment primary key), `id` (text, Android id plus optional `|tag`), `package_name`, `app_name`, `title`, `body`, `timestamp`, `is_removed`, `key` (tray key, nullable), `has_content_intent`, `channel_id`, `channel_name`, `saved`, and the state columns `state` (`active` or `archived`, checked), `archived_at` (nullable), `snoozed_until` and `held_until` (nullable epoch millis).

Table `app_icons` holds one icon per app: `package` (primary key), `icon` (base64), `updated_at`. Message rows have no icon column; the store writes the icon when a post carries a new one and joins it on read.

Indexes (all non-unique): `idx_messages_state_timestamp`, `idx_messages_state_archived_at`, `idx_messages_package_id`. They are declared on the table, so they are part of the schema snapshot.

Identity
- Package plus id is not unique. The active row id comes from the provider (clock microseconds, strictly increasing, raised above every stored id, active or archived, on load, never reused). A row keeps its id when it is dismissed and when it is restored.
- A stored message is told apart by `MessageKey` (package, id, title, body, time to the second) in saved flags, restore, import and export.

State
- Dismiss (swipe, clear, source-app removal) changes `state` to `archived` on the same row, sets `archived_at` and clears `snoozed_until` and `held_until`. Undo changes it back to `active` on the same row and clears `archived_at` and the tray key. There is no copy between tables. `deleteNotificationRow` only deletes an active row.
- `snoozed_until` and `held_until` replace the SharedPreferences maps `rule_snoozed_until_v1` and `quiet_hours_held_until_v1`. The provider still keeps the maps in memory (keyed `package|id#rowId`) and writes what changed to the columns through the optional `DeadlineStore` capability of the store; on load it takes them from the rows. A store without that capability (test fakes) keeps the old preferences keys.
- Folded tray keys were never persisted and are not (section 6.11).

Search
- `DriftNotificationStore.searchNotifications` and `searchHistory` find messages by title, text or app name with SQLite `LIKE` (ASCII case-insensitive, `%` and `_` in the query are literal), newest first. No FTS5 table: whether the SQLite that ships with the app has FTS5 is not verified on a device, a failing `CREATE VIRTUAL TABLE` inside the migration would block the upgrade, and the home search matches substrings, which FTS5 tokens do not. The indexes narrow by state and order; the text match scans the rows of that state. The UI still filters the lists in memory in schema 10.

Migration
- Upgrading from any schema older than 9 drops the old tables and creates the new ones. Stored notifications and history are lost. Rules, settings, exclusions and the blocked log live outside this database and are kept. A fresh install runs the same create code.
- Schema 9 to 10 runs in one transaction that also writes `PRAGMA user_version = 10`. Order: read the two preferences maps (before the transaction, because preferences cannot be read inside it; failing to open the preferences at all stops the upgrade and leaves the file at schema 9, to be tried again at the next start; a key that holds malformed JSON or a value of the wrong type is treated as empty, so its snoozes and holds are dropped and those messages show again); create `messages` and `app_icons`; copy active rows with their row ids; copy history rows as `archived` (they get new row ids above every copied one); stop with an error unless the counts match; move the newest icon of each package into `app_icons`; write the snooze and hold entries into the columns (a key without `#rowId` names every active row of that package and id; entries of rows that no longer exist are dropped); only then drop `notifications` and `notification_history`. Any failure rolls everything back and the file stays at schema 9 with all rows. After the commit the two preferences keys are removed; if that fails or the app is killed first, the provider removes them after its next successful database read (they are never read again).
- No downgrade handler is defined. A build from before schema 10 (1.5.x and older) cannot open a schema 10 file; see section 12.
- A schema change needs a migration, a version bump and an upgrade test (`AGENTS.md`). From schema 9 onward no migration may drop data (#129).

### 7.2 Files

| File | Folder | Content |
|---|---|---|
| `notihub_pending_events.jsonl` | app files (Kotlin) | Events waiting for the Flutter engine |
| `notihub_blocked_log.json` | app support | Rule-blocked log, max 200 entries, 7 days |

### 7.3 SharedPreferences keys (high level)

- Capture and display: `excludedApps`, `excludedNotificationChannels`, `removeSystemTrayNotification`, `removeIfSourceAppRemoves`, `captureUserPaused`, `collapseRepeats`, `historyDays`, `historyRetentionOverrides`, `themeMode`, `clearButtonPosition`, `widgetShowItems`, `shownLockTipDialog`.
- Rules: rules list (via `RuleStore`), suggestion dismissals (`SuggestionStore`), `snoozedOngoing`. `rule_snoozed_until_v1` is only read by the schema 10 migration and removed afterwards.
- Quiet hours: `quiet_hours_enabled`, `quiet_hours_start_minute`, `quiet_hours_end_minute`, `quiet_hours_days`, `quiet_hours_low_priority_apps`. `quiet_hours_held_until_v1` is only read by the schema 10 migration and removed afterwards.
- Privacy: `privacy_lock_enabled`, `privacy_lock_grace_seconds`, `privacy_hide_message_text`.
- Apps and icons: `known_installed_packages_v1`, `app_icons_cache` and `app_icons_cache_order` (LRU, 100 icons).
- Subscription: `subscription_data`.
- Native prefs (Kotlin): `notihub_exclusions`, `notihub_prefs` (listening flag, saved count and packages), `notihub_widget` (summary).

### 7.4 Wiped or preserved on upgrade

- To schema 9 from 8 or older: wiped are all active notifications and all history (including bookmarks). Kept: rules, settings, exclusions, retention overrides, blocked log, subscription record, widget summary.
- To schema 10 from 9: nothing is wiped. Active, history, bookmarks, snoozes and holds are all kept (section 7.1). The icon moves from each row to one per app.

### 7.5 Excluded from Android backup

`android:allowBackup="false"` is set, so Android cloud backup is off. `backup_rules.xml` and `data_extraction_rules.xml` are inert today but exclude the database files, the pending event file, the blocked log and widget prefs in case backup is ever turned on. The comment in them says the rules must be reviewed first because SharedPreferences (settings, rules) would otherwise be backed up.

---

## 8. Architecture overview

```
Android NotificationListenerService (NotiHubNotificationService.kt)
  -> debounce 300 ms, exclusion filter, tray removal
  -> MethodChannel "notification_capture" -> Dart NotificationService (singleton)
       (engine down? -> PendingEventQueue.kt on disk -> drainPendingEvents/ack)
  -> NotificationProvider (ChangeNotifier), serial event queue
       rules -> repeat folding -> snooze -> quiet-hours hold -> Drift store
  -> UI (HomeScreen -> NotificationListView -> AppNotificationCard)
  -> status notification, widget summary
```

- Kotlin: `MainActivity.kt` (MethodChannel handler: launchApp, openUri, app and channel settings, updateExclusions, drainPendingEvents, setSecureWindow, getActiveNotifications, snoozeActiveNotifications and others), `NotiHubNotificationService.kt`, `NotiHubKeepaliveService.kt` (foreground status notification, new-app notices), `NotiHubBootReceiver.kt`, `NotiHubWidgetProvider.kt`, `PendingEventQueue.kt`, `ListenerAccess.kt`.
- Dart state: `NotificationProvider` (large, owns capture handling, rules, holds, bookmarks, backup import), `SubscriptionProvider`, `ThemeProvider`, `PrivacyController`.
- Serial event queue: events from the listener run one after another in arrival order so a removal never overtakes its post, and wait for the first database load (up to 20 s) so the load cannot overwrite them. Rule changes also run one at a time.
- Storage: `NotificationStore` / `DriftNotificationStore` wrap Drift (optional capabilities: `HistoryImporter`, `MessageStore`, `DeadlineStore`, `MessageSearch`); stores for rules, blocked log, suggestions and retention use SharedPreferences or JSON files.
- Backend: one Cloudflare Worker (section 9) called only by the AI rule helper.
- Packages (selected): drift, provider, shared_preferences, in_app_purchase, local_auth, share_plus, file_picker, permission_handler, installed_apps, notification_listener_service, flutter_local_notifications.

---

## 9. Backend: Cloudflare Worker (`worker/`, name `notihub-rules`)

Purpose: turn a sentence into one rule JSON using an OpenAI chat completion with a strict JSON schema, after optionally verifying a Play subscription.

### 9.1 Endpoints

- `POST /v1/rules`
  - Request: `{ "text": string (1 to 300 chars after trim), "apps": string[] (optional), "purchaseToken": string (required only when subscription is required) }`.
  - Apps are cleaned: strings only, control characters removed, 60 chars each, max 50.
  - Success: `200 { "rule": { name, action, snoozeMinutes?, appNames?, channels?, anyWords?, allWords?, notWords?, fromHour?, toHour? } }`. Empty lists and nulls are dropped; lists max 20 entries; name max 80; snooze only for the snooze action (1 to 1440); hours only when both are valid.
  - Errors: 400 `bad_json`, 400 `bad_text`, 400 `bad_token` (purchase token not 1 to 1000 characters of `A-Z a-z 0-9 . _ : -`; subscription check on), 402 `subscription_required`, 404 `not_found` (any other method or path), 429 `daily_limit` (per caller, global, or too many Play checks from one address), 502 `verify_failed` (Play check failed for a reason other than a bad token), 502 `ai_failed` (with `detail` only for a caller that sends the secret in `x-debug-token` while the subscription check is off).
- `GET /v1/models` (optional `q`): lists OpenAI model ids the key can use, up to 300. Only available while `REQUIRE_SUBSCRIPTION` is exactly `"false"` and the request has an `x-debug-token` header equal to the secret `DEBUG_TOKEN`; otherwise 404.

### 9.2 Configuration (`wrangler.toml`)

- Variables: `OPENAI_MODEL`, `PLAY_PACKAGE` (`in.appkari.notihub`), `PLAY_PRODUCT_ID` (`notihub_monthly_premium`), `DAILY_LIMIT` (`30`, per caller), `GLOBAL_DAILY_LIMIT` (`300`, all callers), `VERIFY_IP_LIMIT` (`60` Play checks per address per day), `ALLOW_TEST_PURCHASES` (`false`), `REQUIRE_SUBSCRIPTION` (`false` now).
- Secrets (names only): `OPENAI_API_KEY`, `GOOGLE_SERVICE_ACCOUNT_JSON`, `RATE_SALT` (HMAC key for ids in KV), `DEBUG_TOKEN` (optional).
- KV namespace binding: `RATE` (namespace `notihub-rate`).
- Any value of `REQUIRE_SUBSCRIPTION` other than `"false"` means the check is on.

### 9.3 Subscription check

- Google service account signs a JWT, gets an access token (reused for 50 minutes per isolate), and calls the Play Developer API `subscriptionsv2` for the token. Active or in-grace-period subscriptions pass; a cancelled one passes until its expiry time. The product id must match. A 400, 404 or 410 from Play is a clear "no"; other failures return 502. A 401 from Google is retried once with a new access token. A purchase made by a license tester (`testPurchase`) counts only when `ALLOW_TEST_PURCHASES` is `"true"`.
- A cached answer is used first and costs nothing. On a cache miss, before Play is asked, the request is checked against a per-address limit (`VERIFY_IP_LIMIT`; IPv6 by /64) that only real Play calls count against. Answers are cached in KV under `v:<HMAC of the token>`: a valid one for 1 hour (a cancelled subscription can therefore work up to an hour longer), an invalid one for 10 minutes. Errors are not cached.

### 9.4 Daily limit

- Counted in KV `RATE` under `u:<HMAC-SHA-256 (key `RATE_SALT`) of caller>:<UTC date>` with a 2 day TTL. The caller is the purchase token when the check is on, the connecting IP address (IPv6: its /64) when it is off. A global counter `g:<UTC date>` caps all callers together (`GLOBAL_DAILY_LIMIT`); the OpenAI request has an output token cap. A use is reserved before the AI call and given back if OpenAI never answered; an answer that cannot be used (cut off, empty, not JSON) was billed and stays counted. KV read or write problems let the request through. KV is eventually consistent, so the limit is approximate under parallel requests.
- Without the `RATE` binding there is no limit. The binding is currently present in `wrangler.toml` (PR #113).

### 9.5 Prompt safety

- The system prompt tells the model to treat the sentence as data. The schema is strict, and the app re-validates the answer with `Rule.tryParse`.

### 9.5.1 Known gaps (2026-12-20)


### 9.6 Tests and deploy

- `npm test` (`node --test`); 18 test cases across `worker.test.js`, `play.test.js`, `release_switch.test.js`. Deploy with `npx wrangler deploy` from `worker/`. Deployment is manual and not part of CI.
- Whether the deployed Worker currently matches `wrangler.toml` (model name, binding) is not verified from the repository.

---

## 10. Privacy and security requirements

### 10.1 What leaves the device and when

| Data | When | To |
|---|---|---|
| Typed rule sentence and up to 50 app names | User uses the AI rule helper | Worker, then OpenAI |
| Play purchase token | Only when premium is required and the user uses the helper | Worker, then Google Play API |
| Request IP address | Every helper call (used for the daily limit when premium is off) | Worker |
| Exported or backup file, shared notification | User picks a share target | User's chosen app |
| Play Billing traffic | When billing is initialized (Play services) | Google Play |

Notification titles, bodies and channel text are never sent by the app. Message text appears only in files the user exports and in the blocked log (device only).

### 10.2 Permissions (manifest)

`BIND_NOTIFICATION_LISTENER_SERVICE` (the service), `POST_NOTIFICATIONS`, `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_SPECIAL_USE` (optional keepalive status notification), `RECEIVE_BOOT_COMPLETED`, `QUERY_ALL_PACKAGES` (app list, new-app detection, icons), `USE_BIOMETRIC`, `INTERNET`, and no storage permissions (the legacy read and write ones were removed: export and import use the share sheet and the system file picker, and all app files are in app-private storage). `QUERY_ALL_PACKAGES` is a Play-policy sensitive permission; whether a Play declaration was accepted is not verified.

### 10.3 Requirements

- P1. No notification text in any network request.
- P2. `FLAG_SECURE` while the privacy lock is on.
- P3. Android cloud backup off (`allowBackup=false`) and the sensitive files listed in the (inert) backup rules.
- P4. The blocked log and the widget summary never contain more text than defined (200 chars; widget items only on opt-in).
- P5. The lock starts locked on every new process and fails closed.
- P6. Imported files are untrusted: size capped, schema checked, entries counted and skipped, icons never read.
- P7. Secrets live in the Worker platform (names in 9.2) and CI secrets (`PLAY_STORE_SERVICE_ACCOUNT`, Codemagic groups); none in the repository.
- P8. Exports are not encrypted; the user is responsible for where they share them.
- P9. The in-app Privacy Policy text and README privacy line must match this section when behavior changes (PR #103 made them accurate).

The Play purchase token is never stored on the device; it exists in memory while the app runs (see 6.22).

---

## 11. Non-functional requirements

### 11.1 Performance
- UI list built lazily; home pages of 20; notifyListeners throttled to 100 ms for frequent updates; native debounce 300 ms.
- No rules means the rule path is skipped so progress updates stay cheap.
- Suggestion engine reads at most 5000 rows; smart chips scan at most 4000 characters.
- Icon cache limited to 100 entries (LRU). Native icon bitmaps 96 px (listener) and 72 px (status).
- No performance numbers, frame budgets or load tests are recorded.

### 11.2 Reliability
- Durable pending queue (500 events, 24 h); acknowledge after processing.
- Listener rebind, boot reminder, and a notice when the system kills the service.
- Database reads retried once; Retry button on failure.
- All writes that affect lists run through serial queues to avoid races (clear-all, dismiss, restore, import).
- Unreadable settings fail safe (quiet hours off, retention paused, lock locked).

### 11.3 Battery
- The foreground status service and the listener are the always-on parts. README advises setting battery to Unrestricted and locking the app in Recents. No battery measurements exist.

### 11.4 Accessibility
- Icon buttons have tooltips (for example "Close selection", "Select all", "Clear search"); explicit `Semantics` use is minimal (4 occurrences in `lib/`). No accessibility audit, TalkBack test or large-font test is recorded.

### 11.5 Testing
- Dart: 71 test files, about 1,136 `test` and `testWidgets` cases (counted by pattern at `c2e7089`). They cover model, provider, rules, quiet hours, retention, backup, export, privacy lock, widget summary, smart chips, OTP, subscription, new apps, identity and several sweeps.
- Worker: 38 cases (Node test runner).
- Kotlin: nine unit test files under `android/app/src/test/`, run by the `kotlin-test` job in `android-test.yml` (`gradle testDevelopmentDebugUnitTest`).
- CI: analyze, format check, Dart tests, Worker tests and Kotlin tests on every push and PR to the listed branches; Codemagic reruns `flutter test` per tag.
- Not covered: the `NotificationListenerService` itself, `MainActivity` channel methods, the widget provider, the keepalive service, boot receiver, real Play Billing, real biometrics, the live Worker with OpenAI and Play, and any on-device or UI integration test.

---

## 12. Release status and known limitations

- On-device verification: the owner is using the app, but the repository holds no device test log. Behavior marked "not verified" in this document was not confirmed on a device here.
- Play state: internal and alpha tracks are fed by automation. Review status of the alpha release and any production readiness are unknown.
- Premium is off in the app and in the Worker; the Play subscription product may not exist yet (plan: create it after the first production release).
- Kotlin tests are not in CI.
- No downgrade path. A build older than schema 10 (1.5.x and older) cannot be installed over a schema 10 file: the older build has no downgrade handler and the file has a newer schema than it knows (what exactly it does was not verified on a device). Release notes for the first schema 10 build must say that going back to 1.5.x is not possible without clearing app data. Upgrading from schema 8 or older deletes stored notifications and history.
- Undo plus live update leaves two rows by design: an undone message has no tray key, so a later live update of the same app and id creates a separate row.
- Folded tray keys are in memory only (not in the database, not in preferences); after a restart earlier tray entries of a folded row are no longer known.
- Ongoing notifications cannot be removed by any app; snoozing them relies on Android and may be refused.
- Some apps cannot be opened by `launchApp` even with the 3-step fallback (platform limit; `TODO.md` lists this as the top bug).
- The blocked log covers rules only, not exclusions.
- `scripts/release.sh` pushes to `main` directly, which a protected branch workflow cannot use (#137).
- Defects found in the 2026-12-20 review are listed in section 15 with their issues.

## 13. Open questions and roadmap

### 13.1 Premium launch (in order)

1. Promote the alpha release to production (manual promote workflow, staged rollout); wait for it to be live. Before that: the P0 capture fixes, the data-keeping upgrade rule and the Play policy items in section 15.
   - Ship this build first: it always sends the in-memory purchase token, even with the switch off (#134), and has the restore and acknowledgement fixes (#135). Wait until most installs have it, then flip the Worker and the app switch (step 4).
2. Create the Play subscription product `notihub_monthly_premium` with a monthly base plan in the Play Console and grant the service account access to read subscriptions.
3. Set the Worker secrets `OPENAI_API_KEY` and `GOOGLE_SERVICE_ACCOUNT_JSON` (already required for AI today) and the new `RATE_SALT` (and `DEBUG_TOKEN` if wanted), and confirm the `RATE` KV binding is on the deployed Worker (no binding means no limit).
4. With the Worker guards in place (#132, #133), flip both switches in the same release: `kAiRulesRequirePremium = true` in the app and `REQUIRE_SUBSCRIPTION = "true"` in `worker/wrangler.toml`; update the two switch tests. Deploy the Worker and ship the app together.
5. Test the purchase flow with a Play license tester account before announcing. Test purchases are refused by default: set `ALLOW_TEST_PURCHASES = "true"` for the test and back to `"false"` for production.

Open questions
- Price and free tier: what is the price, and what remains free (manual rules, blocked log, suggestions are gated by the same switch)?
- Should rule suggestions stay behind premium? They currently share the AI switch.
- The purchase token is no longer stored (memory only, re-read from Play). Should expiry be verified server side at app start rather than estimated locally?
- Is Play Billing the only way to unlock, and is a restore path needed outside Play?
- Does the `QUERY_ALL_PACKAGES` justification pass Play review?

### 13.2 Items from `TODO.md` still open (as listed, some partly done)

- Known bug: some apps do not open on tap (partly mitigated by the 3-step fallback).
- Favorites / pinned notifications; Tag / label system; Notification notes; Advanced multi-criteria filtering; Enhanced dashboard analytics (heatmap, leaderboard, trends); Dark theme polish.
- Notification forwarding (Telegram, email, webhook); Regex filtering; Category tab bar (All, Unread, Saved, Alerts); Read receipts; Markdown rendering; In-app expandable preview; Quick action shortcuts.
- Tech debt: icon cache size management (LRU shipped, PR #13), list virtualization (pagination shipped), surfacing `sendTestNotification` errors, more tests for capture, launch and filtering, a CI pipeline (shipped), and keeping the target SDK current.

### 13.3 Other follow-ups noted in the repository
- Run Kotlin unit tests in CI.
- Decide whether to keep the Shorebird documentation.
- Add an on-device test checklist and record the results.

---

## 14. Glossary

- Active row: a notification currently in the inbox (`notifications` table).
- Alpha: the Google Play closed testing track used here.
- Blocked log: device-only list of notifications an ignore rule hid.
- Digest: one card summarizing notifications held by quiet hours.
- Fold: merge a repeated post under a new id into the existing row.
- Held: hidden from the main list until the quiet window ends; still stored.
- History: archived (dismissed or cleared) notifications.
- Internal track: first Play track that Codemagic uploads to.
- Listener: Android `NotificationListenerService` that sees all notifications.
- MessageKey: package, id, title, body and time to the second; identifies one message.
- Ongoing: a notification Android does not let apps remove.
- Pending event queue: the on-disk queue of events waiting for Flutter.
- Row id: this app's own id of an active row.
- Saved (bookmark): a message kept through cleanup. Not the same as "saved in the inbox".
- Silent: notification with importance LOW or below.
- Snooze: hide for a time then return.
- Tray key: Android's key for a notification in the shade.
- Worker: the Cloudflare Worker `notihub-rules`.

---

## 15. Review decisions and target behavior (2026-12-20)

Source: a whole-repository review at `eec87f2` (`dev`). Each item is a GitHub issue written so a coding agent can fix it on its own (label `agent-ready`). Until an issue is closed, sections 1 to 14 describe the built behavior.

### 15.1 Owner decisions

| Decision | Effect |
|---|---|
| The app is personal now and will go public. | Data kept across upgrades, Worker cost limits, premium correctness and Play policy are required before a production release. |
| A notification an ignore rule matches must not disappear from the system tray. | The tray is cleared only after the app has stored a notification (principle 8, #124). |
| Android only stays for now. | No change to platform scope. Capture and storage may move further into Kotlin later if reliability still needs it. |

### 15.2 Target architecture

- The Android listener writes every event to the durable queue first and Dart acknowledges it after the database write, for live and replayed events alike (#123).
- The tray entry is removed after Dart's keep decision (rules, quiet hours, snooze), never before (#124).
- One `messages` table with `state`, `snoozed_until`, `held_until` and `saved` replaces the two copy-on-move tables and the SharedPreferences snooze and hold maps; icons live in an `app_icons` table (#130). Upgrades keep data (#129).
- `NotificationProvider` is split behind its current API into a repository, a pure ingest decision and the quiet-hours and retention controllers (#131).
- The Worker stays, with a global cost cap and abuse limits (#132, #133), deployed from CI (#136).

### 15.3 Issues

| Priority | Issue | Area |
|---|---|---|
| P0 | #120 App start clears unsaved notifications from the tray | Android capture |
| P0 | #121 Pending queue trim drops real events behind progress updates | Android capture |
| P0 | #122 Notification removed within the debounce window is never saved | Android capture |
| P0 | #123 Deliver live events durably and acknowledge after Dart saves | Android capture |
| P0 | #124 Remove from the tray only after the app decided to keep the notification | Capture policy |
| P1 | #125 Programmatic-removal keys leak and hide real source-app removals | Android capture |
| P1 | #126 "Send test notification" never shows up in the app | Settings |
| P1 | #127 Per-notification work on the main thread and unused extras | Performance |
| P1 | #128 Whole history reloaded and pruned on every archive | Performance |
| P1 | #129 Never drop user data on upgrade; upgrade test harness | Database |
| P1 | #130 One messages table with state columns, icons table (schema 10) | Database |
| P1 | #132 Cap AI cost while the endpoint is open | Worker |
| P1 | #133 Rate-limit before Play verification and cache results | Worker |
| P1 | #134 Always send the purchase token to the Worker | Premium |
| P1 | #135 Restore purchases, acknowledge reliably, drop revoked premium | Premium |
| P1 | #139 Play policy and Android 14+ readiness (partly owner work) | Android |
| P2 | #131 Split NotificationProvider | Code health |
| P2 | #136 Run Kotlin unit tests and deploy the Worker from CI | CI |
| P2 | #137 Make release.sh and tag builds safe | Release |
| P2 | #138 Remove Gradle init leftovers and stale docs | Docs |

Order: #120 to #123, then #124 (needs #123); #125 to #128 at any time; #129 before #130, and #131 after #130; Worker and premium items before section 13.1 step 4.

---

## Appendix A: feature to issue and PR index

PR numbers are merged PRs in `appkari/notification_hub`. Issues #6, #7, #8 and #67 to #76 are closed. Open issues: #120 to #139 from the 2026-12-20 review (section 15.3).

| Feature | Issues | PRs |
|---|---|---|
| Undo dismissed notifications | | #5 |
| Keepalive foreground service (app getting killed) | #6 | #11 |
| Instant toggle for remove-if-source-removes | #7 | #9 |
| Debounce ongoing and frequent updates | #8 | #10, #22 |
| Early hardening: memory leak, LRU icon cache, ordering and indexes, pending intents, excluded filters, collisions | | #12 to #31 |
| Ongoing section (the Silent section was removed) | | #32 |
| Release 1.4.0 to 1.4.3, Play Billing 9.1.0, Flutter 3.50.3 | | #33 to #37 |
| Alpha promotion workflow, docs | | #38 to #42 |
| History search, OTP copy, channel controls, excluded app remove, broader code detection | | #44, #45, #46 |
| Rule model, Worker, testing mode | | #47, #48, #49 |
| Release 1.4.4 to 1.4.6 | | #50, #55, #60 |
| Status notification fix | | #52 |
| AGP 9.3.1 and Gradle 9.5.0 | | #53 |
| Worker model gpt-6-luna | | #54 |
| Codemagic workflows and fixes | | #57, #62, #64 |
| Rules applied and Rules screen | | #58 |
| New-app tracking prompt | | #59 |
| Notification access switch and sheet | | #66 |
| Bug sweep, PR review skill | | #77, #78 |
| Premium billing readiness | | #79 |
| Row identity (package and id) hardening | | #80, #107, #108 |
| Queue while Flutter engine down | | #81 |
| App list, settings, dashboard, scripts fixes | | #82 |
| Search by title, text or app | | #83 |
| Release 1.4.7 | | #84 |
| Save and share | | #87 |
| Export JSON and CSV | | #88 |
| Bulk select | | #89 |
| Repeat and duplicate folding | #71 | #90 |
| Smart chips | #74 | #91 |
| Backup and restore | #73 | #92, #94 |
| Per-app retention | #76 | #93, #94 |
| Home screen widget | #75 | #95 |
| Privacy lock and hide text | #72 | #96 |
| Blocked log | #67 | #97 |
| Manual rule editor | #68 | #98 |
| Quiet hours and digest | #70 | #99 |
| Sweeps and review follow-ups | | #100, #102, #104, #106, #114 |
| Rule suggestions from history | #69 | #101 |
| Release switches, no cloud backup, privacy text | | #103 |
| Worker token reuse and KV tolerance | | #105, #113 |
| share_plus and file_picker for AGP 9 | | #109 |
| AI rules free while in testing | | #110 |
| Release 1.4.8 | | #111, #112 |
| Real app version, CI and release hardening | | #115 |
| Release 1.4.9 | | #116, #117 |

Note: this table groups by theme and uses PR titles as the source; the exact content of each PR was not re-read for this document.

## Appendix B: key files map

| Area | Path |
|---|---|
| Entry points | `lib/main.dart`, `lib/main_development.dart`, `lib/main_production.dart`, `lib/flavors.dart` |
| Database | `lib/database/app_database.dart` (generated `app_database.g.dart`) |
| Models | `lib/models/notification_model.dart`, `rule_model.dart`, `message_key.dart`, `blocked_entry.dart`, `subscription_model.dart` |
| Providers | `lib/providers/notification_provider.dart`, `subscription_provider.dart`, `theme_provider.dart` |
| Native bridge | `lib/services/notification_service.dart` |
| Rules | `lib/services/rule_engine.dart`, `rule_store.dart`, `rule_draft.dart`, `rule_suggestions.dart`, `suggestion_store.dart`, `ai_rule_client.dart` |
| Persistence helpers | `lib/services/notification_store.dart`, `blocked_log_store.dart`, `icon_cache_service.dart`, `new_apps_service.dart` |
| Data out and in | `lib/services/export_service.dart`, `backup_service.dart`, `share_service.dart` |
| Privacy | `lib/services/privacy_lock_service.dart`, `lib/utils/message_masking.dart`, `lib/widgets/privacy/` |
| Billing | `lib/services/subscription_service.dart`, `lib/screens/subscription_screen.dart`, `lib/widgets/premium_banner.dart` |
| Widget sync | `lib/services/home_widget_sync.dart`, `lib/utils/widget_summary.dart` |
| Utilities | `lib/utils/otp_detector.dart`, `smart_chips.dart`, `quiet_hours.dart`, `history_retention.dart`, `notification_search.dart`, `notification_selection.dart`, `excluded_apps.dart` |
| Screens | `lib/screens/home_screen.dart`, `settings_screen.dart`, `rules_screen.dart`, `rule_editor_screen.dart`, `blocked_log_screen.dart`, `app_management_screen.dart`, `notification_history_screen.dart`, `saved_notifications_screen.dart`, `notification_detail_screen.dart`, `dashboard_screen.dart`, `subscription_screen.dart` |
| Home widgets | `lib/widgets/home/` (cards, list, bar view, digest card, chips, clear button, search field) |
| Kotlin | `android/app/src/main/kotlin/in/appkari/notihub/` (`MainActivity.kt`, `NotiHubNotificationService.kt`, `NotiHubKeepaliveService.kt`, `NotiHubBootReceiver.kt`, `NotiHubWidgetProvider.kt`, `PendingEventQueue.kt`, `ListenerAccess.kt`) |
| Android config | `android/app/src/main/AndroidManifest.xml`, `res/xml/backup_rules.xml`, `data_extraction_rules.xml`, `notihub_widget_info.xml`, `android/app/build.gradle.kts` |
| Worker | `worker/src/index.js`, `rules.js`, `play.js`, `worker/wrangler.toml`, `worker/test/` |
| CI and release | `codemagic.yaml`, `.github/workflows/android-test.yml`, `promote-play-release.yml`, `scripts/release.sh`, `patch.sh`, `RELEASE_GUIDE.md`, `shorebird.yaml` |
| Tests | `test/` (71 files), `worker/test/`, `android/app/src/test/kotlin/in/appkari/notihub/` (9 files) |
| Docs | `README.md`, `AGENTS.md`, `TODO.md`, `SUBSCRIPTION_SETUP.md` |
