# TODO - Notification Hub

Open work only. Shipped features (search, save and share, bulk select, snooze and
alert rules, export and backup, home widget, duplicate folding, history
retention, privacy lock, quiet hours, blocked log) are described in
[docs/PRD.md](docs/PRD.md). Section 13 there has the longer roadmap and open
questions.

## Launch and release

- [ ] **Promote alpha to production** - run the `Promote Play release` workflow with target `production` (draft or small staged rollout)
- [ ] **Premium launch** - after production is live: create the Play product `notihub_monthly_premium`, then flip `kAiRulesRequirePremium` (`lib/services/ai_rule_client.dart`) and `REQUIRE_SUBSCRIPTION` (`worker/wrangler.toml`) together, keep the `RATE` binding, and test with a license tester (see [SUBSCRIPTION_SETUP.md](SUBSCRIPTION_SETUP.md))

## Known Bug

- [ ] **Some apps do not open on tap** - `launchApp` has a 3-step fallback (launcher intent, exported activity, app info page) but a few deeply system-integrated apps still fail; this is partly a platform limit

## Features

- [ ] **Favorites / Pinned Notifications** - keep important notifications at the top of the list
- [ ] **Tag / Label System** - user-assignable tags (Work, Personal, Finance, Travel)
- [ ] **Notification Notes / Annotations** - personal notes on a notification
- [ ] **Advanced Filtering** - combine app, keyword, date range and channel
- [ ] **Enhanced Dashboard Analytics** - heatmap, app leaderboard, volume trends (the dashboard has per-app, per-day and hourly counts today)
- [ ] **Dark Theme Polish** - review all screens for consistent dark mode
- [ ] **Notification Forwarding** - Telegram bot, email or webhook
- [ ] **Regex-Based Filtering** - pattern-based filtering
- [ ] **Notification Categories Tab Bar** - tabs for All, Unread, Saved, Alerts
- [ ] **Read Receipt Tracking** - read and unread state with an indicator
- [ ] **Markdown Rendering** - render rich text notification content
- [ ] **In-App Preview** - expandable content on the card
- [ ] **Quick Action Shortcuts** - Android launcher shortcuts for key screens

## Tech Debt

- [ ] **Kotlin tests in CI** - `PendingEventQueueTest.kt` is not run by GitHub Actions or Codemagic (add `gradlew test`)
- [ ] **More tests** - capture, launch and filtering flows; the listener service, `MainActivity` channel methods and the widget provider are not covered
- [ ] **Surface `sendTestNotification` failures** to the user
- [ ] **Purchase token storage** - it is kept in plain SharedPreferences; consider other storage or server-side checks at app start
- [ ] **Release script** - `scripts/release.sh` pushes to `main` directly, which a protected branch cannot accept
- [ ] **Keep the target SDK current** with Play requirements
- [ ] **On-device test checklist** - write one and record the results
