import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:material_ui/material_ui.dart' show debugPrint;
import 'package:flutter/services.dart'
    show MethodChannel, PlatformException, MethodCall, MissingPluginException;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/notification_model.dart';
import '../models/rule_model.dart' show RuleAction;
import 'rule_engine.dart' show StoredRule;

class NotificationService {
  // Singleton pattern
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _localNotificationsPlugin =
      FlutterLocalNotificationsPlugin();
  bool _localNotificationsInitialized = false;

  final _notificationsStreamController =
      StreamController<AppNotification>.broadcast();
  Stream<AppNotification> get notificationsStream =>
      _notificationsStreamController.stream;

  final _pendingSignalsController =
      StreamController<Map<String, String>>.broadcast();

  /// The Android side queued a live event: drain the queue now. Every event is
  /// stored natively first and handed over by [drainPendingEvents]; this signal
  /// only says there is something to fetch. It carries the app icons that were
  /// not sent before (package name to base64 PNG), because the queue keeps none.
  Stream<Map<String, String>> get pendingEventSignals =>
      _pendingSignalsController.stream;

  bool _isListening = false;
  bool get isListening => _isListening;

  // Set of excluded package names
  Set<String> _excludedApps = {};
  final String _excludedAppsKey = 'excludedApps'; // Key for SharedPreferences
  Set<String> _excludedChannels = {};
  bool _excludedChannelsLoaded = false;
  static const String _excludedChannelsKey = 'excludedNotificationChannels';

  /// This app's own packages (production and development). They are always in
  /// the excluded apps so its status notification cannot loop; only the test
  /// notification gets through (see [_handleMethodCall]).
  static const Set<String> ownPackages = {
    'in.appkari.notihub',
    'in.appkari.notihub.dev',
  };

  // Default excluded app package names (WhatsApp, SMS, call apps, clock apps
  // for alarms and timers, and self)
  static const List<String> _defaultExcludedApps = [
    'com.whatsapp', // WhatsApp
    'com.google.android.apps.messaging', // Google Messages
    'com.android.mms', // Default SMS/MMS
    'com.android.dialer', // Default Phone/Dialer
    'com.truecaller', // Truecaller (calls/SMS)
    'com.google.android.deskclock', // Google Clock (alarms, timers)
    'com.android.deskclock', // AOSP and many OEM clocks
    'com.sec.android.app.clockpackage', // Samsung Clock
    'in.appkari.notihub', // Production version of this app
    'in.appkari.notihub.dev', // Development version of this app
  ];

  static final MethodChannel _notificationChannel = MethodChannel(
    'notification_capture',
  );

  bool _removeSystemTrayNotification = true;
  bool get removeSystemTrayNotification => _removeSystemTrayNotification;

  /// SharedPreferences key of the optional keepalive (persistent notification) setting.
  static const String keepaliveKey = 'keepaliveService';
  bool _keepaliveEnabled = true;

  /// Whether the persistent "keep the app alive" notification is wanted. On by default.
  bool get keepaliveEnabled => _keepaliveEnabled;

  // New setting: remove notification from app if source app removes it
  static const String _removeIfSourceAppRemovesKey = 'removeIfSourceAppRemoves';
  bool _removeIfSourceAppRemoves = false;
  int _removeIfSourceAppRemovesPersistVersion = 0;
  bool get removeIfSourceAppRemoves => _removeIfSourceAppRemoves;

  void setRemoveIfSourceAppRemoves(bool value) {
    final previousValue = _removeIfSourceAppRemoves;
    _removeIfSourceAppRemoves = value;
    final persistVersion = ++_removeIfSourceAppRemovesPersistVersion;
    _persistRemoveIfSourceAppRemoves(
      value: value,
      previousValue: previousValue,
      persistVersion: persistVersion,
    );
  }

  Future<void> _persistRemoveIfSourceAppRemoves({
    required bool value,
    required bool previousValue,
    required int persistVersion,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final didSave = await prefs.setBool(_removeIfSourceAppRemovesKey, value);
      if (!didSave &&
          persistVersion == _removeIfSourceAppRemovesPersistVersion) {
        _removeIfSourceAppRemoves = previousValue;
        debugPrint(
          'NotificationService: Failed to persist removeIfSourceAppRemoves setting (setBool returned false).',
        );
      }
    } catch (e) {
      if (persistVersion == _removeIfSourceAppRemovesPersistVersion) {
        _removeIfSourceAppRemoves = previousValue;
      }
      debugPrint(
        'NotificationService: Failed to persist removeIfSourceAppRemoves setting: $e',
      );
    }
  }

  // Initialize notification service
  Future<void> initialize() async {
    debugPrint('NotificationService: Initializing...');
    await _loadExcludedApps(); // Load excluded apps on initialization
    await _loadExcludedChannels();
    // Tell the Android side what is excluded before anything can be cleared from
    // the tray, so excluded apps are left alone there.
    await _syncExclusionsToNative();
    // Load removeSystemTrayNotification setting from SharedPreferences
    final prefs = await SharedPreferences.getInstance();
    _removeSystemTrayNotification =
        prefs.getBool('removeSystemTrayNotification') ?? true;
    _removeIfSourceAppRemoves =
        prefs.getBool(_removeIfSourceAppRemovesKey) ?? false;
    // Sync the setting to the Android service on app start
    await updateRemoveSystemTraySetting(_removeSystemTrayNotification);
    _keepaliveEnabled = prefs.getBool(keepaliveKey) ?? true;
    await updateKeepaliveSetting(_keepaliveEnabled);
    debugPrint(
      'NotificationService: Initialized. Excluded apps loaded: $_excludedApps',
    );
    await _initializeLocalNotifications();
  }

  Future<void> _initializeLocalNotifications() async {
    if (_localNotificationsInitialized) return;
    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    final InitializationSettings initializationSettings =
        InitializationSettings(android: initializationSettingsAndroid);
    await _localNotificationsPlugin.initialize(initializationSettings);
    _localNotificationsInitialized = true;
  }

  /// Events older than this are dropped when replaying the native queue.
  static const Duration pendingEventMaxAge = Duration(days: 1);

  // Start listening to platform notifications
  Future<void> startListening() async {
    if (!_isListening) {
      debugPrint('NotificationService: Starting listening...');
      try {
        final bool? success = await _notificationChannel.invokeMethod(
          'startListening',
        );
        if (success == true) {
          _isListening = true;
          debugPrint('NotificationService: Listening started.');
        } else {
          debugPrint(
            'NotificationService: Failed to start listening: Method returned false.',
          );
        }
      } on PlatformException catch (e) {
        debugPrint(
          'NotificationService: Failed to start listening: ${e.message}',
        );
      }
      _notificationChannel.setMethodCallHandler(_handleMethodCall);
    }
  }

  /// Replays events the Android side queued while the Flutter engine was not
  /// running, oldest first, through the same path as live events. The caller
  /// must already be subscribed to [notificationsStream], because that stream
  /// drops events with no listener. This does not delete anything natively:
  /// call [ackPendingEvents] once the replayed events have been handled
  /// successfully (saved, or dropped on purpose by a rule or exclusion).
  /// When [PendingDrain.ready] is false, more events were queued meanwhile and
  /// the caller should drain again.
  Future<PendingDrain> drainPendingEvents({
    DateTime? now,
    bool force = false,
  }) async {
    // The native side starts sending live events once it has answered, so the
    // handler must exist by then, even when startListening was not called.
    _notificationChannel.setMethodCallHandler(_handleMethodCall);
    try {
      final Map<dynamic, dynamic>? reply = await _notificationChannel
          .invokeMethod<Map<dynamic, dynamic>>('drainPendingEvents', {
            'force': force,
          });
      if (reply == null) return const PendingDrain(ready: true);
      final events = reply['events'];
      final ready = reply['ready'] != false;
      if (events is! List) return PendingDrain(ready: ready);
      final cutoff = (now ?? DateTime.now()).subtract(pendingEventMaxAge);
      var count = 0;
      int? upToSeq;
      final seqs = <int>[];
      final marked = <int, String>{};
      for (final event in events) {
        if (event is! Map) continue;
        final data = Map<dynamic, dynamic>.from(event);
        final method = data.remove('method');
        // The listener already took this notification out of the shade: the
        // queue line is the only copy of its text, so no age limit applies.
        final removedNatively = data.remove('removedNatively') == true;
        // The seq stays in the data: the event carries it to the provider, which
        // reports back whether handling it worked.
        final seq = data['seq'];
        if (seq is int) {
          seqs.add(seq);
          if (removedNatively) marked[seq] = '${data['packageName']}';
          if (upToSeq == null || seq > upToSeq) upToSeq = seq;
        }
        // Queued while this app was running: a live event, not a replay.
        final live = data.remove('live') == true;
        final timestamp = data['timestamp'];
        if (method is! String) continue;
        if (!removedNatively &&
            timestamp is int &&
            DateTime.fromMillisecondsSinceEpoch(timestamp).isBefore(cutoff)) {
          continue;
        }
        // Order replayed events by when they were posted, not when they were
        // queued. A live event keeps its queue time (about now) and is judged
        // like one that arrived directly.
        final postTime = data.remove('postTime');
        if (live) {
          data['fromQueue'] = false;
        } else if (postTime is int) {
          data['timestamp'] = postTime;
        }
        count++;
        try {
          await _handleMethodCall(MethodCall(method, data));
        } catch (e) {
          debugPrint('NotificationService: Replayed event failed: $e');
        }
      }
      return PendingDrain(
        count: count,
        upToSeq: upToSeq,
        ready: ready,
        seqs: seqs,
        marked: marked,
      );
    } on PlatformException catch (e) {
      debugPrint(
        'NotificationService: Failed to drain pending events: ${e.message}',
      );
    } on MissingPluginException {
      // Older native side without a queue: nothing to replay.
    }
    return const PendingDrain(ready: true);
  }

  /// Tells the native side the events up to [upToSeq] were handled, so it can
  /// delete them. With [redeliver] it also sends the events that stay (they
  /// failed) again with the next [drainPendingEvents]; it normally hands out
  /// each event once per app start.
  Future<void> ackPendingEvents(int upToSeq, {bool redeliver = false}) async {
    try {
      await _notificationChannel.invokeMethod<void>('ackPendingEvents', {
        'upToSeq': upToSeq,
        'redeliver': redeliver,
      });
    } on PlatformException catch (e) {
      debugPrint(
        'NotificationService: Failed to acknowledge pending events: ${e.message}',
      );
    } on MissingPluginException {
      // Older native side without a queue.
    }
  }

  // Stop listening to platform notifications
  Future<void> stopListening() async {
    if (_isListening) {
      debugPrint('NotificationService: Stopping listening...');
      try {
        final bool? success = await _notificationChannel.invokeMethod(
          'stopListening',
        );
        if (success == true) {
          _isListening = false;
          debugPrint('NotificationService: Listening stopped.');
        } else {
          debugPrint(
            'NotificationService: Failed to stop listening: Method returned false.',
          );
        }
      } on PlatformException catch (e) {
        debugPrint(
          'NotificationService: Failed to stop listening: ${e.message}',
        );
      }
      _notificationChannel.setMethodCallHandler(null);
    }
  }

  // Handle method calls from the platform side
  Future<dynamic> _handleMethodCall(MethodCall call) async {
    debugPrint('NotificationService: Received method call: ${call.method}');
    switch (call.method) {
      case 'openTab':
        openTabRequests.value++;
        break;
      case 'onNotificationReceived':
        try {
          final Map<dynamic, dynamic> notificationData =
              Map<dynamic, dynamic>.from(call.arguments);
          final AppNotification notification = AppNotification.fromMap(
            Map<String, dynamic>.from(notificationData),
          );

          // Self-protection: Block persistent summary notifications to prevent infinite loop
          if (notification.packageName == 'in.appkari.notihub' ||
              notification.packageName == 'in.appkari.notihub.dev') {
            debugPrint(
              'NotificationService: Self-notification detected: ${notification.title} | ${notification.body}',
            );

            // Only the notification "Send test notification" posts is let through.
            // The Android side marks it (isTestNotification) and drops every
            // other notification of this app before it gets here.
            final isTestNotification =
                notificationData['isTestNotification'] == true;

            // Block persistent summary notifications (they have specific characteristics)
            final isPersistentSummary =
                notification.title == 'Notification Hub Summary' ||
                (notification.title.contains('app') &&
                    notification.title.contains('notification'));

            debugPrint(
              'NotificationService: isTestNotification=$isTestNotification, isPersistentSummary=$isPersistentSummary',
            );

            if (isPersistentSummary) {
              debugPrint(
                'NotificationService: Persistent summary notification blocked to prevent infinite loop: ${notification.title}',
              );
              return; // Block persistent summary notifications
            }

            if (!isTestNotification) {
              debugPrint(
                'NotificationService: Self-notification blocked (not a test): ${notification.title}',
              );
              return; // Block other self-notifications
            }

            // Allow test notifications to pass through
            debugPrint(
              'NotificationService: Test notification allowed: ${notification.title}',
            );
          }

          final isSelfNotification =
              notification.packageName == 'in.appkari.notihub' ||
              notification.packageName == 'in.appkari.notihub.dev';

          final isChannelExcluded =
              notification.channelId != null &&
              _excludedChannels.contains(
                _channelPreferenceKey(
                  notification.packageName,
                  notification.channelId!,
                ),
              );

          // Filter out excluded apps/channels (but allow self-notifications that passed the test above)
          if ((!_excludedApps.contains(notification.packageName) &&
                  !isChannelExcluded) ||
              isSelfNotification) {
            debugPrint(
              'NotificationService: Received notification: ${notification.title} from ${notification.packageName}',
            );
            _notificationsStreamController.add(notification);
          } else {
            debugPrint(
              'NotificationService: Notification from excluded source ${notification.packageName}/${notification.channelId} ignored.',
            );
          }
        } catch (e) {
          debugPrint('NotificationService: Error handling notification: $e');
        }
        break;
      case 'pendingEventsAvailable':
        final args = call.arguments;
        final icons = <String, String>{};
        if (args is Map && args['icons'] is Map) {
          (args['icons'] as Map).forEach((k, v) {
            if (k is String && v is String) icons[k] = v;
          });
        }
        _pendingSignalsController.add(icons);
        break;
      case 'onNotificationRemoved':
        try {
          final Map<dynamic, dynamic> notificationData =
              Map<dynamic, dynamic>.from(call.arguments);
          if (notificationData['programmatic'] == true) {
            debugPrint(
              'NotificationService: Ignoring programmatic removal for key: \\${notificationData['key']}',
            );
            return;
          }
          final AppNotification notification = AppNotification.fromMap(
            Map<String, dynamic>.from(notificationData),
          );
          debugPrint(
            'NotificationService: Received notification removed: \\${notification.id} from \\${notification.packageName}',
          );
          // Create a copy with isRemoved set to true
          final removedNotification = notification.copyWith(isRemoved: true);
          _notificationsStreamController.add(removedNotification);
        } catch (e) {
          debugPrint('NotificationService: Error handling removal: \\$e');
        }
        break;
      default:
        debugPrint(
          'NotificationService: Ignoring unknown method call: ${call.method}',
        );
        // Should return something for unhandled calls
        return Future.value();
    }
  }

  // Open notification listener settings page directly
  Future<void> openNotificationSettings() async {
    try {
      await _notificationChannel.invokeMethod('openNotificationSettings');
    } on PlatformException catch (e) {
      debugPrint(
        'NotificationService: Failed to open notification settings: ${e.message}',
      );
    }
  }

  // Request notification listening permission (Platform level)
  Future<bool> requestPermission() async {
    debugPrint('NotificationService: Requesting permission...');
    // Check if already granted first
    final isGranted = await isPermissionGranted();
    if (isGranted) {
      debugPrint('NotificationService: Permission already granted.');
      return true;
    }

    try {
      final bool? granted = await _notificationChannel.invokeMethod(
        'requestPermission',
      );
      debugPrint('NotificationService: Permission request result: $granted');
      return granted ?? false;
    } on PlatformException catch (e) {
      debugPrint(
        'NotificationService: Failed to request permission: ${e.message}',
      );
      return false;
    }
  }

  // Check if notification listening permission is granted (Platform level)
  Future<bool> isPermissionGranted() async {
    try {
      final bool? granted = await _notificationChannel.invokeMethod(
        'isPermissionGranted',
      );
      return granted ?? false;
    } catch (e) {
      debugPrint(
        'NotificationService: Failed to check permission: ${e.toString()}',
      );
      return false;
    }
  }

  // Excluded apps management using SharedPreferences
  Future<void> _loadExcludedApps() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final loaded = prefs.getStringList(_excludedAppsKey)?.toSet() ?? {};

      // Always ensure self packages are excluded (critical for preventing loops)
      final selfPackages = {'in.appkari.notihub', 'in.appkari.notihub.dev'};

      if (loaded.isEmpty) {
        _excludedApps = _defaultExcludedApps.toSet();
        await prefs.setStringList(_excludedAppsKey, _defaultExcludedApps);
        debugPrint(
          'NotificationService: Set default excluded apps: $_excludedApps',
        );
      } else {
        _excludedApps = loaded;
        // Always add self packages even if not in saved preferences
        _excludedApps.addAll(selfPackages);
        // Update SharedPreferences to include self packages
        await prefs.setStringList(_excludedAppsKey, _excludedApps.toList());
      }
    } catch (e) {
      debugPrint('NotificationService: Error loading excluded apps: $e');
      // Fallback: at minimum exclude self packages
      _excludedApps = {'in.appkari.notihub', 'in.appkari.notihub.dev'};
    }
  }

  /// Excluded apps and channels are also needed on the Android side, which
  /// removes notifications from the tray. Without this it removed excluded
  /// apps' notifications too, even though the app never saved them.
  Future<void> _syncExclusionsToNative() async {
    try {
      await _notificationChannel.invokeMethod('updateExclusions', {
        'apps': _excludedApps.toList(),
        'channels': _excludedChannels.toList(),
      });
    } catch (e) {
      debugPrint('NotificationService: Failed to sync exclusions: $e');
    }
  }

  /// The enabled hide rules are also needed on the Android side, which takes a
  /// notification out of the shade while the app is closed, but only when the
  /// app would keep it. Sent at every start and every rule change. The native
  /// side removes nothing on its own until it has rules it can read.
  /// Returns whether the native side read the rules. False (or an error, which
  /// is swallowed) means its copy is not up to date: the caller must try again.
  Future<bool> syncIgnoreRulesToNative(Iterable<StoredRule> rules) async {
    try {
      final ok = await _notificationChannel.invokeMethod<bool>(
        'updateIgnoreRules',
        {'rules': mirroredIgnoreRulesJson(rules)},
      );
      return ok == true;
    } catch (e) {
      debugPrint('NotificationService: Failed to sync rules: $e');
      return false;
    }
  }

  /// Tells the native side the rules are about to change. Until the next
  /// successful [syncIgnoreRulesToNative] it removes nothing on its own. Sent
  /// before the change is saved, on the same channel, so it is never later than
  /// the rules that follow.
  Future<void> markIgnoreRulesPending() async {
    try {
      await _notificationChannel.invokeMethod('markIgnoreRulesPending');
    } catch (e) {
      debugPrint('NotificationService: Failed to mark rules pending: $e');
    }
  }

  /// What [syncIgnoreRulesToNative] sends: the enabled hide rules, as stored
  /// rules (see `StoredRule.toJson`). Other rules never decide whether the app
  /// keeps a notification.
  @visibleForTesting
  static String mirroredIgnoreRulesJson(Iterable<StoredRule> rules) =>
      jsonEncode([
        for (final r in rules)
          if (r.enabled && r.rule.action == RuleAction.ignore) r.toJson(),
      ]);

  Future<void> _saveExcludedApps() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_excludedAppsKey, _excludedApps.toList());
      await _syncExclusionsToNative();
    } catch (e) {
      debugPrint('NotificationService: Error saving excluded apps: $e');
    }
  }

  Future<void> _loadExcludedChannels() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _excludedChannels =
          prefs.getStringList(_excludedChannelsKey)?.toSet() ?? <String>{};
      _excludedChannelsLoaded = true;
    } catch (e) {
      debugPrint('NotificationService: Error loading excluded channels: $e');
      _excludedChannels = <String>{};
      _excludedChannelsLoaded = true;
    }
  }

  /// Saves the excluded channels. Throws when they cannot be saved, so the
  /// caller can tell the user and undo the change.
  Future<void> _saveExcludedChannels() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _excludedChannelsKey,
      _excludedChannels.toList()..sort(),
    );
    await _syncExclusionsToNative();
  }

  /// Changes the excluded channels and saves them; puts the change back and
  /// rethrows when saving fails.
  Future<bool> _changeExcludedChannel(
    String key, {
    required bool exclude,
  }) async {
    final changed =
        exclude ? _excludedChannels.add(key) : _excludedChannels.remove(key);
    if (!changed) return false;
    try {
      await _saveExcludedChannels();
    } catch (e) {
      exclude ? _excludedChannels.remove(key) : _excludedChannels.add(key);
      debugPrint('NotificationService: Error saving excluded channels: $e');
      rethrow;
    }
    return true;
  }

  Future<Set<String>> getExcludedApps() async {
    // Only load if not already loaded or empty
    if (_excludedApps.isEmpty) {
      await _loadExcludedApps();
    }
    // Return a defensive copy so callers cannot mutate internal state,
    // which would silently bypass persistence in excludeApp/includeApp.
    return Set<String>.from(_excludedApps);
  }

  Future<bool> isAppExcluded(String packageName) async {
    // Only load if not already loaded or empty
    if (_excludedApps.isEmpty) {
      await _loadExcludedApps();
    }
    return _excludedApps.contains(packageName);
  }

  Future<void> excludeApp(String packageName) async {
    if (_excludedApps.add(packageName)) {
      // Add returns true if the element was not already in the set
      await _saveExcludedApps();
      debugPrint('NotificationService: Excluded app: $packageName');
    }
  }

  Future<void> includeApp(String packageName) async {
    if (_excludedApps.remove(packageName)) {
      // Remove returns true if the element was in the set
      await _saveExcludedApps();
      debugPrint('NotificationService: Included app: $packageName');
    }
  }

  String excludedChannelKey(String packageName, String channelId) {
    return _channelPreferenceKey(packageName, channelId);
  }

  Future<Set<String>> getExcludedChannelKeys() async {
    if (!_excludedChannelsLoaded) {
      await _loadExcludedChannels();
    }
    // Defensive copy — same reason as getExcludedApps.
    return Set<String>.from(_excludedChannels);
  }

  Future<bool> isChannelExcluded(String packageName, String channelId) async {
    if (!_excludedChannelsLoaded) {
      await _loadExcludedChannels();
    }
    return _excludedChannels.contains(
      _channelPreferenceKey(packageName, channelId),
    );
  }

  Future<void> excludeChannel(String packageName, String channelId) async {
    if (await _changeExcludedChannel(
      _channelPreferenceKey(packageName, channelId),
      exclude: true,
    )) {
      debugPrint(
        'NotificationService: Excluded channel: $packageName / $channelId',
      );
    }
  }

  Future<void> includeChannel(String packageName, String channelId) async {
    if (await _changeExcludedChannel(
      _channelPreferenceKey(packageName, channelId),
      exclude: false,
    )) {
      debugPrint(
        'NotificationService: Included channel: $packageName / $channelId',
      );
    }
  }

  String _channelPreferenceKey(String packageName, String channelId) {
    return '$packageName|$channelId';
  }

  // Send a test notification (Platform level)
  Future<void> sendTestNotification({
    String title = 'Test Notification',
    String body = 'This is a test notification',
  }) async {
    debugPrint('NotificationService: Attempting to send test notification...');
    debugPrint('NotificationService: Title: $title, Body: $body');
    try {
      final bool? result = await _notificationChannel.invokeMethod(
        'sendTestNotification',
        <String, dynamic>{'title': title, 'body': body},
      );
      if (result == true) {
        debugPrint('NotificationService: Test notification sent successfully.');
      } else {
        debugPrint(
          'NotificationService: Test notification failed: Method returned false.',
        );
        throw Exception('Test notification failed: Method returned false');
      }
    } on PlatformException catch (e) {
      debugPrint(
        'NotificationService: Failed to send test notification: ${e.message}',
      );
      debugPrint('NotificationService: Error code: ${e.code}');
      rethrow;
    } catch (e) {
      debugPrint(
        'NotificationService: Unexpected error sending test notification: $e',
      );
      rethrow;
    }
  }

  // No longer needed as persistence is handled by Provider/Drift
  // Future<void> _saveNotification(AppNotification notification) async { ... }
  // Future<List<AppNotification>> getNotifications() async { ... }
  // Future<void> clearAllStoredNotifications() async { ... }
  // Future<void> clearAppNotifications(String packageName) async { ... }
  // Future<void> removeNotification(String id) async { ... }

  // Send the remove system tray notification setting to the native side
  Future<void> updateRemoveSystemTraySetting(bool remove) async {
    // Set before the call: turning the setting on makes the native side queue
    // the shade at once, and those events must already see the new value.
    final previous = _removeSystemTrayNotification;
    _removeSystemTrayNotification = remove;
    try {
      await _notificationChannel.invokeMethod('updateRemoveSystemTraySetting', {
        'remove': remove,
      });
      debugPrint(
        'Sent removeSystemTrayNotification setting to native: $remove',
      );
      // Sweeping the tray is decided natively: only a change from off to on does
      // it, and it saves each notification in the app first. Sending the same
      // value again (every app start) never touches the tray.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('removeSystemTrayNotification', remove);
    } on PlatformException catch (e) {
      _removeSystemTrayNotification = previous;
      debugPrint(
        'Failed to send removeSystemTrayNotification setting: ${e.message}',
      );
    }
  }

  /// Stores the keepalive setting and tells the Android side, which starts or
  /// stops the foreground service to match (and uses it after a reboot). Sending
  /// the same value again at every start is harmless.
  Future<void> updateKeepaliveSetting(bool enabled) async {
    final previous = _keepaliveEnabled;
    _keepaliveEnabled = enabled;
    try {
      await _notificationChannel.invokeMethod('updateKeepaliveSetting', {
        'enabled': enabled,
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(keepaliveKey, enabled);
    } on PlatformException catch (e) {
      _keepaliveEnabled = previous;
      debugPrint('Failed to send the keepalive setting: ${e.message}');
    }
  }

  // This is a singleton: its broadcast controller must outlive any provider,
  // or a provider created later would get a closed stream.
  void dispose() {
    debugPrint('NotificationService: Disposed.');
  }

  Future<void> clearAllNotifications() async {
    try {
      await _notificationChannel.invokeMethod('clearAllNotifications');
    } catch (e) {
      debugPrint(
        'NotificationService: Failed to clear all notifications: \\${e.toString()}',
      );
    }
  }

  /// Channel method names. They must match the handlers in MainActivity.kt;
  /// a test checks this.
  static const String getActiveMethod = 'getActiveNotifications';
  static const String snoozeActiveMethod = 'snoozeActiveNotifications';
  static const String unsnoozeMethod = 'unsnoozeNotification';

  /// What is in the notification bar right now. Read-only: nothing is dismissed.
  Future<TraySnapshot> getTraySnapshot() async {
    try {
      final raw = await _notificationChannel
          .invokeMethod<Map<dynamic, dynamic>>(getActiveMethod);
      if (raw == null) return TraySnapshot.failed('No answer from Android');
      return TraySnapshot.fromMap(raw);
    } catch (e) {
      debugPrint(
        'NotificationService: Failed to read active notifications: $e',
      );
      return TraySnapshot.failed(e.toString());
    }
  }

  /// Asks Android to snooze notifications that cannot be removed. Returns the
  /// keys Android accepted; read the notification bar again to see whether
  /// they really went away.
  Future<Set<String>> snoozeActive(
    Iterable<String> keys, {
    Duration duration = const Duration(days: 7),
  }) async {
    final list = keys.toList();
    if (list.isEmpty) return {};
    try {
      final accepted = await _notificationChannel.invokeMethod<List<dynamic>>(
        snoozeActiveMethod,
        {'keys': list, 'durationMs': duration.inMilliseconds},
      );
      return (accepted ?? const []).map((e) => e.toString()).toSet();
    } catch (e) {
      debugPrint('NotificationService: Failed to snooze notifications: $e');
      return {};
    }
  }

  /// Asks Android to bring a snoozed notification back now. Android has no
  /// call for this and may ignore the request, so true only means it was asked:
  /// read the notification bar to see whether it came back.
  Future<bool> unsnooze(String key) async {
    try {
      return await _notificationChannel.invokeMethod<bool>(unsnoozeMethod, {
            'key': key,
          }) ??
          false;
    } catch (e) {
      debugPrint('NotificationService: Failed to unsnooze: $e');
      return false;
    }
  }

  static const String _snoozedKey = 'snoozedOngoing';

  Future<List<SnoozedNotification>> loadSnoozed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_snoozedKey);
      if (raw == null) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .map(SnoozedNotification.fromJson)
          .whereType<SnoozedNotification>()
          .toList();
    } catch (e) {
      debugPrint('NotificationService: Failed to load snoozed: $e');
      return [];
    }
  }

  /// Saves the app's record of what it snoozed. Entries with no return time
  /// (ones Android reported but the app did not snooze) are not kept.
  Future<void> saveSnoozed(List<SnoozedNotification> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _snoozedKey,
      jsonEncode(
        items.where((e) => e.until != null).map((e) => e.toJson()).toList(),
      ),
    );
  }

  /// Android takes a 32-bit id, and row ids are microsecond timestamps. The low
  /// 31 bits keep it non-negative, which the native receiver requires.
  static int _reminderId(int rowId) => rowId & 0x7fffffff;

  /// Asks Android to post a reminder at [at], also when the app is closed.
  Future<void> scheduleSnoozeReminder(
    int rowId,
    DateTime at,
    String appName,
  ) async {
    try {
      await _notificationChannel.invokeMethod('scheduleSnoozeReminder', {
        'id': _reminderId(rowId),
        'at': at.millisecondsSinceEpoch,
        'appName': appName,
      });
    } catch (e) {
      debugPrint('NotificationService: Failed to schedule a reminder: $e');
    }
  }

  Future<void> cancelSnoozeReminder(int rowId) async {
    try {
      await _notificationChannel.invokeMethod('cancelSnoozeReminder', {
        'id': _reminderId(rowId),
      });
    } catch (e) {
      debugPrint('NotificationService: Failed to cancel a reminder: $e');
    }
  }

  /// The tab a tapped reminder asked for, once; see [openTabRequests].
  Future<String?> takeLaunchTab() async {
    try {
      return await _notificationChannel.invokeMethod<String>('takeLaunchTab');
    } catch (e) {
      return null;
    }
  }

  /// Set when a reminder is tapped while the app is running.
  final ValueNotifier<int> openTabRequests = ValueNotifier(0);

  /// Takes a notification out of the shade after the app stored it. The native
  /// side keeps the stored tap action and ignores one that is gone or that
  /// Android does not let us remove.
  Future<void> removeSavedFromSystemTray(String? key) async {
    if (key == null) return;
    try {
      await _notificationChannel.invokeMethod('removeSavedNotification', {
        'key': key,
      });
    } catch (e) {
      debugPrint(
        'NotificationService: Failed to remove saved notification: \\$e',
      );
    }
  }

  Future<void> removeNotificationFromSystemTray(String? key) async {
    if (key == null) return;
    try {
      await _notificationChannel.invokeMethod('removeNotification', {
        'key': key,
      });
    } catch (e) {
      debugPrint('NotificationService: Failed to remove notification: \\$e');
    }
  }

  /// Updates the single persistent notification (app icons and the saved
  /// count). It is the same notification that keeps the listener alive.
  Future<void> updateSummaryNotification({
    required int count,
    required List<String> packages,
  }) async {
    try {
      if (!_legacySummaryCancelled) {
        _legacySummaryCancelled = true;
        await _initializeLocalNotifications();
        await _localNotificationsPlugin.cancel(9999);
      }
      await _notificationChannel.invokeMethod('updateSummary', {
        'count': count,
        'packages': packages,
      });
    } catch (e) {
      debugPrint('NotificationService: Failed to update summary: $e');
    }
  }

  bool _legacySummaryCancelled = false;

  // Launch the app that created the notification
  Future<bool> launchApp(String packageName) async {
    try {
      final bool? success = await _notificationChannel.invokeMethod(
        'launchApp',
        {'packageName': packageName},
      );
      debugPrint(
        'NotificationService: Launch app $packageName result: $success',
      );
      return success ?? false;
    } on PlatformException catch (e) {
      debugPrint(
        'NotificationService: Failed to launch app $packageName: ${e.message}',
      );
      return false;
    }
  }

  /// Opens an http(s) link in the browser or a tel: number in the dialer.
  /// Returns false for anything else or when nothing can handle it.
  Future<bool> openUri(String uri) async {
    final parsed = Uri.tryParse(uri);
    const allowed = {'http', 'https', 'tel'};
    if (parsed == null || !allowed.contains(parsed.scheme.toLowerCase())) {
      return false;
    }
    try {
      final bool? success = await _notificationChannel.invokeMethod('openUri', {
        'uri': uri,
      });
      return success ?? false;
    } on PlatformException catch (e) {
      debugPrint('NotificationService: Failed to open uri: ${e.message}');
      return false;
    }
  }

  Future<bool> openAppInfo(String packageName) async {
    try {
      final bool? success = await _notificationChannel.invokeMethod(
        'openAppInfo',
        {'packageName': packageName},
      );
      return success ?? false;
    } on PlatformException catch (e) {
      debugPrint(
        'NotificationService: Failed to open app info for $packageName: ${e.message}',
      );
      return false;
    }
  }

  Future<bool> openAppNotificationSettings(String packageName) async {
    try {
      final bool? success = await _notificationChannel.invokeMethod(
        'openAppNotificationSettings',
        {'packageName': packageName},
      );
      return success ?? false;
    } on PlatformException catch (e) {
      debugPrint(
        'NotificationService: Failed to open notification settings for $packageName: ${e.message}',
      );
      return false;
    }
  }

  Future<bool> openChannelNotificationSettings({
    required String packageName,
    required String channelId,
  }) async {
    try {
      final bool? success = await _notificationChannel.invokeMethod(
        'openChannelNotificationSettings',
        {'packageName': packageName, 'channelId': channelId},
      );
      return success ?? false;
    } on PlatformException catch (e) {
      debugPrint(
        'NotificationService: Failed to open channel settings for $packageName/$channelId: ${e.message}',
      );
      return false;
    }
  }

  // Execute the original notification action (PendingIntent)
  Future<bool> executeNotificationAction(String? key) async {
    if (key == null) return false;
    try {
      final bool? success = await _notificationChannel.invokeMethod(
        'executeNotificationAction',
        {'key': key},
      );
      debugPrint(
        'NotificationService: Execute notification action $key result: $success',
      );
      return success ?? false;
    } on PlatformException catch (e) {
      debugPrint(
        'NotificationService: Failed to execute notification action $key: ${e.message}',
      );
      return false;
    }
  }
}

// Extension for string capitalization
extension StringExtension on String {
  String capitalize() {
    return isEmpty ? this : '${this[0].toUpperCase()}${substring(1)}';
  }
}

/// Result of one native queue drain.
class PendingDrain {
  const PendingDrain({
    this.count = 0,
    this.upToSeq,
    this.ready = true,
    this.seqs = const [],
    this.marked = const {},
  });

  /// Events whose notification the listener already removed from the shade,
  /// as sequence number to package name. Their text exists only in the queue.
  final Map<int, String> marked;

  /// Sequence numbers of every event the native side sent, including ones not
  /// replayed because they were too old.
  final List<int> seqs;

  /// Events handed to the live path.
  final int count;

  /// Highest native sequence number seen, to acknowledge.
  final int? upToSeq;

  /// False when more events were queued meanwhile and another drain is needed.
  final bool ready;
}
