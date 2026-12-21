# Release Guide

This app uses a two-tier release strategy:

## 1. Base Release (App Bundle + Play Store) - Codemagic

For major releases, updates to native code, or new app store submissions.

### Setup (One-time)

1. **Generate/Get Signing Keystore**
   - If you don't have one: `keytool -genkey -v -keystore notification-hub-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias notification-hub`
   - Store this file safely (not in git)

2. **Create GitHub Secrets**
   - Go to: `Settings > Secrets and variables > Actions > New repository secret`
   - Add these secrets:

    **KEYSTORE_PROPERTIES** (base64 encoded content of `android/key.properties`)
    ```properties
    storeFile=key.jks
    storePassword=YOUR_PASSWORD
    keyAlias=notification-hub
    keyPassword=YOUR_PASSWORD
    ```
    > ⚠️ **IMPORTANT**: The `keyAlias` value **must match** the alias used when creating the keystore with `keytool`. A mismatch will cause the CI build to fail with `KeytoolException: No key with alias 'X' found in keystore`.
   
   To create the base64 string:
   ```bash
   cat android/key.properties | base64
   ```
   
   **SIGNING_KEYSTORE** (base64 encoded keystore file)
   ```bash
   cat notification-hub-release.jks | base64
   ```
   
    **PLAY_STORE_SERVICE_ACCOUNT** (base64 encoded Play Store key)
    ```bash
    cat ~/Downloads/play-store-service-account.json | base64
    ```
    > ⚠️ After adding the secret, **grant the service account access in Google Play Console**: Go to Play Console → Users & Permissions → Invite new user, add the service account email (from `client_email` in the JSON), and assign at minimum a **"Release"** permission. Without this, CI will fail with `Google Api Error: The caller does not have permission`.

### Codemagic setup (one-time)

Builds are defined in `codemagic.yaml`. In Codemagic, open the app, Settings, and choose "Use codemagic.yaml" (the old UI workflow is ignored after that). The file expects these names in your Codemagic account; change the file if yours differ:
- Android keystore reference `appkari_release` (Teams, Code signing identities)
- Environment variable group `google_play` holding `GCLOUD_SERVICE_ACCOUNT_CREDENTIALS` (the Play service account JSON)

### Creating a Release

1. **Bump the version through a PR to `dev`:**
   ```bash
   ./scripts/release.sh bump 1.0.2      # or: major | minor | patch
   ```
   This fetches, creates `release/bump-1.0.2` from `origin/dev` (not from your local `dev`), bumps `pubspec.yaml` (version and build number), commits, pushes that branch and opens a PR to `dev` with `gh pr create` (if `gh` is not installed it prints the exact command). It refuses on a dirty tree, when your current branch is behind its upstream, when `origin/dev` cannot be fetched, or when `prod@1.0.2` already exists. It never pushes `main`. If a run stops half way (for example the push fails), run the same command again: the local bump branch is reused; if the branch is already pushed too, it only retries the PR; if only the remote branch exists it prints the PR command.

2. **Merge the PR, then merge `dev` into `main`** through your normal flow.

3. **Tag the merged `main` commit:**
   ```bash
   git switch main && git pull --ff-only
   ./scripts/release.sh tag             # creates the annotated tag prod@1.0.2, prints the push command
   ./scripts/release.sh tag --push      # same, and pushes the tag (this starts the production build)
   ```
   `tag` refuses unless the tree is clean, `HEAD` is exactly `origin/main` (after a fetch), the `pubspec.yaml` version is the one being tagged (pass it explicitly, `tag prod 1.0.2`, to double-check) and the tag exists neither locally nor on `origin`. Pushing a `prod@*` tag is what triggers the build, so the tag is only pushed with `--push` (or by running the printed `git push origin refs/tags/prod@1.0.2` yourself). Both `bump` and `tag` take `--dry-run` to run the checks and print the plan without changing anything. For a development build, `./scripts/release.sh tag dev` does the same against `origin/dev` and creates `dev@X.Y.Z`.

   The old one-step `release.sh prod` / `release.sh dev` (bump, tag and push to `main`) was removed and is refused with a pointer to these steps.

   To check the script itself: `bash scripts/test_release.sh` (builds throwaway repositories in a temp directory; takes under a minute; not part of CI).

   Do not create `prod@*` tags by hand on other branches: Codemagic fails the build unless the tagged commit is on `origin/main`.

4. **Codemagic will automatically** (workflows are in `codemagic.yaml`; the Flutter version is pinned there and checked against `.fvmrc`):
   - For `prod@*` tags: fail unless the tagged commit is on `origin/main` (first step; Codemagic tag builds are shallow, so the step fetches `main` with full history), then run `flutter analyze` and the tests
   - Build the signed App Bundle for the production flavor
   - Upload prod tags to the Play **internal testing** track
   - Dev tags are built but not deployed to Play

5. **Auto promotion to closed testing (alpha):** every `prod@*` tag also runs the `Promote Play release` GitHub Actions workflow (`.github/workflows/promote-play-release.yml`). It waits until Codemagic has put that version code on the internal track (up to about 50 minutes), then promotes the same release to **alpha** as `completed`, without rebuilding. If the Codemagic build fails, nothing is promoted and the run fails.
   - It uses the `PLAY_STORE_SERVICE_ACCOUNT` secret (raw or base64 JSON). The service account needs release permission in the Play Console.
   - To run it by hand (other tracks, a specific version code, draft or staged status), use Actions, "Promote Play release", Run workflow.
   - Promotion to **production** stays manual: run the same workflow with target track `production`, preferably as `draft` or `inProgress` with a small rollout fraction. Production releases go to Google Play review.

6. **Toolchain upgrades:** change `.fvmrc`, the Gradle wrapper, the Android Gradle Plugin and the NDK in one PR. Change `flutter_pin` in `codemagic.yaml` together with `.fvmrc`. The release build needs JDK 21 (`java: 21` in `codemagic.yaml`). Play also requires an up-to-date Play Billing library (currently 9.1.0 through `in_app_purchase_android`).

### CI checks and Worker deploy (GitHub Actions)

**Checks** (`.github/workflows/android-test.yml`, on push and pull request to `main`, `dev`, `develop` and `improve`):
- `test`: `flutter analyze`, format check and `flutter test`.
- `worker-test`: `npm test` in `worker/`.
- `kotlin-test`: JDK 21 (Temurin) and Flutter 3.50.3 (same pin as `.fvmrc`), `flutter pub get`, Gradle 9.5.0 installed by `gradle/actions/setup-gradle` (`android/gradlew` is not tracked, so the job does not use the wrapper; a step fails if the version differs from `android/gradle/wrapper/gradle-wrapper.properties`), then `cd android && gradle testDevelopmentDebugUnitTest`. It runs the JVM unit tests in `android/app/src/test/` (for example `PendingEventQueueTest`). Locally, run the same command from `android/` (needs the Android SDK; `./gradlew` exists there after a Flutter build has created it).

**Worker deploy** (`.github/workflows/worker-deploy.yml`): the Cloudflare Worker in `worker/` is deployed from CI so that `worker/wrangler.toml` (including `REQUIRE_SUBSCRIPTION`) cannot drift from production.
- A push to `main` that touches `worker/**` runs `npm test` and then `npx wrangler deploy` (working directory `worker/`). The Worker has no npm dependencies and no lockfile, so there is no `npm ci` step.
- It can also be started by hand: Actions, "Deploy Worker", Run workflow. A manual run always runs the tests, but the deploy job only runs when the workflow was started on `main`; started on any other branch it tests only, so a feature branch cannot reach production by accident.
- Runs are serialized (concurrency group `worker-deploy`, never cancelled midway) and the token is only exposed to the deploy step. The step fails with a clear message if the secret is empty.
- Releases reach `main` by merging from `dev`, so a Worker change goes live when it is merged to `main`, not when it lands on `dev`.
- **One-time setup, by the repository owner:** create the repository secret `CLOUDFLARE_API_TOKEN` (Settings, Secrets and variables, Actions, New repository secret). Create the token in the Cloudflare dashboard (My Profile, API Tokens) from the "Edit Cloudflare Workers" template, limited to the account that hosts `notihub-rules`. `wrangler.toml` has no `account_id`: with a single-account token wrangler picks the account itself; otherwise add `account_id` to `wrangler.toml`. Worker secrets (`OPENAI_API_KEY` and so on) are not touched by a deploy and stay as set in Cloudflare.
- Manual deploy from a laptop still works: `cd worker && npx wrangler deploy`.

---

## 2. Code Push (Shorebird) — Instant Updates

For quick bug fixes and feature updates without app store review.

> **Important**: This project uses **flavors** (`development` / `production`). All Shorebird commands must include the `--flavor` flag.

### Setup (One-time)

1. **Create Shorebird account** at https://console.shorebird.dev
2. **Install Shorebird CLI**:
   ```bash
   curl --proto '=https' --tlsv1.2 -LsSf https://raw.githubusercontent.com/shorebirdtech/install/main/install.sh | sh
   ```
3. **Log in**:
   ```bash
   shorebird login
   ```
4. **Init the project** (links this app to your account):
   ```bash
   shorebird init --force
   ```
   This updates `shorebird.yaml` with app IDs tied to your account.

### Publishing a Code Update

**Option A: From your local machine (recommended)**

Use the helper script (reads the current version from `pubspec.yaml` automatically):

```bash
# Quick Dart-only fix (incremental patch)
./scripts/patch.sh production

# New baseline (needed after native changes, Flutter upgrades, etc.)
./scripts/patch.sh production  # then choose "release"
```

**Option B: Manual commands**

```bash
# Incremental patch (Dart-only changes)
shorebird patch android --flavor production --release-version=1.3.4+13

# New baseline release
shorebird release android --flavor production
```

> **Note**: The `--release-version` must be the **full version string** from `pubspec.yaml` (e.g. `1.3.4+13`). Use `shorebird releases list --flavor production` to see existing releases.

---

## Release Workflow Examples

### Scenario 1: Quick Bug Fix (Dart-only)
```bash
# Make code changes
git add .
git commit -m "fix: crash on notification click"

# Push as Shorebird patch (no app store, no APK)
./scripts/patch.sh production
# Choose "patch" — users get the fix in ~5 minutes
```

### Scenario 2: New Version with Native Changes
```bash
# Make code changes
git add .
git commit -m "feat: new dashboard"
./scripts/release.sh bump 1.2.0  # PR to dev; merge it, then merge dev into main
git switch main && git pull --ff-only
./scripts/release.sh tag --push  # tags prod@1.2.0 on origin/main and pushes the tag
# Codemagic builds the app bundle and uploads it to the internal track

# Then create new Shorebird baseline
./scripts/patch.sh production
# Choose "release" — must create a new baseline after native changes
```

### Scenario 3: Multiple Patches
```bash
# Hotfix #1
git commit -m "fix: notification bug"
./scripts/patch.sh production  # Choose "patch" — users get fix in 5 min

# Hotfix #2
git commit -m "fix: crash in settings"
./scripts/patch.sh production  # Choose "patch" — second incremental update

# When ready for major release
./scripts/release.sh bump 1.1.0   # then merge, and: ./scripts/release.sh tag --push
```

---

## FAQ

**Q: When should I use Codemagic vs Shorebird?**
- Use **Codemagic** (git tags, `release.sh bump` / `release.sh tag`) for: Major versions, native code changes, app store uploads
- Use **Shorebird** (`patch.sh`) for: Dart/Flutter code fixes, quick patches, emergency hotfixes

**Q: Can I release before I tag?**
- Yes! Shorebird releases are independent of GitHub tags
- Use Shorebird for patches, then tag a release when you're ready for the app store

**Q: How do I rollback a Shorebird release?**
```bash
shorebird releases list --flavor production
shorebird release rollback 1.3.4+13 1  # Rollback to previous patch on that version
```

**Q: Do I need to update build number manually?**
- For APK releases: No, `./scripts/release.sh bump` raises the version and build number in `pubspec.yaml` for you (e.g., `1.0.1+2` → `1.0.2+3`) and opens the PR
- For code push: No build number needed, Shorebird handles it automatically

**Q: How much does this cost?**
- **GitHub Actions**: runs tests and the Play promotion workflow
- **Shorebird**: Free tier for up to 1M MAU
- **Total**: $0 for most apps
