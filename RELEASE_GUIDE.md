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
- Android keystore reference `notihub_release` (Teams, Code signing identities)
- Environment variable group `google_play` holding `GCLOUD_SERVICE_ACCOUNT_CREDENTIALS` (the Play service account JSON)

### Creating a Release

1. **Tag your release using the helper script (recommended):**
   ```bash
   # For a dev release (any branch):
   ./scripts/release.sh dev

   # For a prod release (must be on main):
   ./scripts/release.sh prod
   ```

   Or create the tag manually:
   ```bash
   # Dev release:
   git tag dev@1.0.2
   git push origin dev@1.0.2

   # Prod release (from main):
   git tag prod@1.0.2
   git push origin prod@1.0.2
   ```

2. **Codemagic will automatically** (workflows are in `codemagic.yaml`; the Flutter version is pinned there and checked against `.fvmrc`):
   - Build the signed App Bundle for the production flavor
   - Upload prod tags to the Play **internal testing** track
   - Dev tags are built but not deployed to Play

3. **Auto promotion to closed testing (alpha):** every `prod@*` tag also runs the `Promote Play release` GitHub Actions workflow (`.github/workflows/promote-play-release.yml`). It waits until Codemagic has put that version code on the internal track (up to about 50 minutes), then promotes the same release to **alpha** as `completed`, without rebuilding. If the Codemagic build fails, nothing is promoted and the run fails.
   - It uses the `PLAY_STORE_SERVICE_ACCOUNT` secret (raw or base64 JSON). The service account needs release permission in the Play Console.
   - To run it by hand (other tracks, a specific version code, draft or staged status), use Actions, "Promote Play release", Run workflow.
   - Promotion to **production** stays manual: run the same workflow with target track `production`, preferably as `draft` or `inProgress` with a small rollout fraction. Production releases go to Google Play review.

4. **Toolchain upgrades:** change `.fvmrc`, the Gradle wrapper, the Android Gradle Plugin and the NDK in one PR. Change `flutter_pin` in `codemagic.yaml` together with `.fvmrc`. The release build needs JDK 21 (`java: 21` in `codemagic.yaml`). Play also requires an up-to-date Play Billing library (currently 9.1.0 through `in_app_purchase_android`).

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
# Update version in pubspec.yaml
# Make code changes
git add .
git commit -m "feat: new dashboard"
./scripts/release.sh prod  # Bumps version, tags prod@1.2.0, pushes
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
./scripts/release.sh prod  # Bumps version, tags prod@1.1.0, pushes
```

---

## FAQ

**Q: When should I use Codemagic vs Shorebird?**
- Use **Codemagic** (git tags, `release.sh`) for: Major versions, native code changes, app store uploads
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
- For APK releases: Update version in `pubspec.yaml` (e.g., `1.0.1+2` → `1.0.2+3`)
- For code push: No build number needed, Shorebird handles it automatically

**Q: How much does this cost?**
- **GitHub Actions**: runs tests and the Play promotion workflow
- **Shorebird**: Free tier for up to 1M MAU
- **Total**: $0 for most apps
