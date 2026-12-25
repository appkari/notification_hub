# Notification Hub

An Android app that saves every notification your phone shows, keeps it searchable on the device, and gives you rules, snooze, quiet hours and one-time code copy to control them. Built with Flutter. The text for the Play Store listing is in [docs/STORE_LISTING.md](docs/STORE_LISTING.md).

## Features

- **Centralized Notification Management**: View all your notifications in one place
- **App Grouping**: Notifications are neatly organized by app for better management
- **Notification Filtering**: Exclude specific apps from notification capture with a simple long press
- **Tabs**: Inbox, Saved, Snoozed, History and Settings in a bottom bar
- **Save and Snooze**: Every inbox notification has a bookmark and a clock button. A snoozed one is hidden until the time you pick, then comes back with a reminder and a badge on the Snoozed tab
- **Persistent Section**: Below the saved notifications on the home screen, the app lists the persistent (ongoing) notifications currently in the notification bar that you cannot dismiss (for example calls and media, and on older Android versions foreground services). Android does not let any app remove them; tap one to snooze it for a chosen time (Android may refuse). Snoozed ones are listed on the Snoozed tab with their return time (one Android does not list is hidden but remembered until its time passes), and each row has a button for the app's Android notification settings
- **Quiet Hours and Digest** (off by default): Choose a daily window and mark apps as low priority. During the window their notifications are held and shown as one digest card at the top of the inbox, then return to the inbox when the window ends. Nothing is deleted; held items stay searchable and in exports
- **Draggable Clear Button**: The Clear All action is a round tick button you can drag anywhere on the screen; it remembers its position
- **History Search**: Search cleared notifications by title, text, app or channel
- **One-tap Code Copy**: A "Copy code" chip appears on notifications that carry a one-time code (OTP, login, password and similar)
- **Channel Controls**: Long press a notification to stop saving its channel or open the system channel settings. Manage Apps lists the channels of each app with a switch per channel; channels of apps that are no longer installed are under "Removed apps"
- **Single Status Notification**: One persistent notification shows icons of the latest apps and how many notifications are saved
- **AI Rules (free while the app is in testing, premium later)**: Type a sentence and the Rules screen turns it into a notification rule that you confirm before it is saved. `worker/` holds the Cloudflare Worker that does this for premium subscribers
- **Privacy Focused**: Notifications stay on your device. Nothing leaves it unless you export or back up, share a notification, or use the AI rule helper (it sends the sentence you type, your app names and, once premium is on, your Play subscription token to the Worker and on to OpenAI, never notification text). Android cloud backup is off

## Roadmap

See [TODO.md](TODO.md) for the open backlog; open work is tracked in the GitHub issues.

For what the app does as built at 1.4.9 (requirements, data model, backend, privacy, known limitations), see [docs/PRD.md](docs/PRD.md).

## Device Setup

### Android Setup

1. **Grant Notification Listener Permission**:
   - Go to Settings > Apps > Special app access > Notification access
   - Find and enable "Notification Hub"

2. **Additional Steps for Some Devices**:
   - On some Android versions, you may need to enable additional permissions in Settings > Apps > Notification Hub > Permissions

3. **Battery Optimization**:
   - To ensure reliable background operation, disable battery optimization for Notification Hub
   - Go to Settings > Apps > Notification Hub > Battery > Unrestricted



## Usage

### Main Features

1. **Permission Setup**: Grant notification access permission when first launching the app
2. **Viewing Notifications**: All notifications are grouped by app in the main screen
3. **Excluding Apps**: Long press on an app name to exclude it from notification capture
4. **Managing apps and channels**: Open Manage Apps from settings to include or exclude an app, or switch single notification channels off (the app shows a "channels off" tag)
5. **Dashboard**: Open Settings > Dashboard to see notifications per app, per day and by hour

### How to Exclude an App

1. Long press on any app name in the main screen
2. Confirm the exclusion in the dialog that appears
3. Use the UNDO option in the snackbar if needed, or restore later from Settings

## Development

This project is built with Flutter and uses:

- Provider pattern for state management
- Drift (SQLite) for notifications and history, SharedPreferences for settings
- Flutter Local Notifications for notification handling

## Development Flavors

This app supports multiple flavors for different environments:

### Available Flavors

- **Development**: For development and testing
  - App Name: "Notification Hub Dev"
  - Package ID: `in.appkari.notihub.dev`
  - Debug mode enabled
  
- **Production**: For release builds
  - App Name: "Notification Hub"
  - Package ID: `in.appkari.notihub`
  - Debug mode disabled

### Running Different Flavors

**Using Flutter Command Line:**

```bash
# Development flavor
flutter run --flavor development -t lib/main_development.dart

# Production flavor
flutter run --flavor production -t lib/main_production.dart

# Release build for production
flutter build apk --flavor production -t lib/main_production.dart
```

**Using VS Code:**

Use the launch configurations in `.vscode/launch.json`:
- "Development" - Run development flavor in debug mode
- "Production" - Run production flavor in debug mode
- "Development (Profile)" - Run development flavor in profile mode
- "Production (Release)" - Run production flavor in release mode

### Platform Support

This app is **Android-only**. iOS, Windows, Linux, macOS, and web platforms have been removed to focus exclusively on Android functionality.

## Requirements

- **Flutter 3.50.3**, pinned in `.fvmrc`. Use [FVM](https://fvm.app) (`fvm install`, then `fvm flutter ...`) or install that version yourself. `codemagic.yaml` pins the same version and fails the build if it differs, so local and release builds use one version.
- **JDK 21 or newer** and the Android SDK. JDK 17 fails in Android lint for the release bundle. The build uses Gradle 9.5.0, Android Gradle Plugin 9.3.1 (Kotlin is built in) and NDK 28.2.13676358.
- Release builds need `android/key.properties` and the keystore (not in git, see `RELEASE_GUIDE.md`).

## Getting Started with Development

1. Clone the repository
2. Run `fvm install` (or install Flutter 3.50.3), then `flutter pub get` to install dependencies
3. Ensure you have notification permissions enabled on your Android device
4. Run the app with one of the flavor commands above

## Releasing

Releases are built by Codemagic from git tags (workflows are in `codemagic.yaml`) and promoted automatically to closed testing. See `RELEASE_GUIDE.md`.
