import 'dart:async' show Completer, StreamSubscription, Timer, unawaited;
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart'
    show ChangeNotifier, debugPrint, visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../models/notification_model.dart'
    show AppNotification, NotificationChannelInfo;
import '../services/notification_service.dart' show NotificationService;
import '../services/backup_service.dart'
    show BackupContents, BackupImportResult, BackupService;
import '../services/export_service.dart' show ExportService;
import '../services/icon_cache_service.dart' show IconCacheService;
import '../database/app_database.dart'
    show
        Notification,
        NotificationHistoryData,
        NotificationsCompanion,
        NotificationHistoryCompanion,
        legacyHeldKey,
        legacySnoozedKey;
import '../services/notification_store.dart'
    show
        DeadlineStore,
        DriftNotificationStore,
        HistoryImporter,
        MessageStore,
        NotificationStore;
import '../models/blocked_entry.dart' show BlockedEntry, BlockedReason;
import '../models/message_key.dart' show MessageKey;
import '../models/rule_model.dart' show Rule;
import '../services/blocked_log_store.dart' show BlockedLogStore;
import '../services/rule_engine.dart'
    show RuleOutcome, StoredRule, evaluateRules, firstIgnoringRule;
import '../services/rule_store.dart' show RuleStore;
import '../services/home_widget_sync.dart' show HomeWidgetSync;
import '../utils/quiet_hours.dart'
    show DigestSummary, QuietHoursConfig, quietWindowEnd, summarizeDigest;
import '../utils/widget_summary.dart' show WidgetSummary;
import '../utils/history_retention.dart'
    show
        encodeRetentionOverrides,
        historyRetentionOverridesKey,
        parseRetentionOverrides;

import '../services/rule_suggestions.dart'
    show RuleSuggestion, SuggestionEngine;
import '../services/suggestion_store.dart' show SuggestionStore;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;
import 'package:drift/drift.dart' show Value;

/// What [NotificationProvider.restoreBlocked] did.
enum RestoreResult { restored, newerExists }

/// What [NotificationProvider.turnOffRuleFor] did.
class StopBlockingResult {
  const StopBlockingResult({
    required this.ruleFound,
    this.wasEnabled = false,
    required this.othersStillMatch,
    required this.removed,
  });

  /// False when the rule no longer exists.
  final bool ruleFound;

  /// False when the rule was already off.
  final bool wasEnabled;

  /// Another enabled ignore rule would still hide the same notification.
  final bool othersStillMatch;

  /// How many log entries were removed.
  final int removed;
}

class NotificationProvider with ChangeNotifier {
  NotificationProvider({
    NotificationService? notificationService,
    IconCacheService? iconCacheService,
    NotificationStore? store,
    RuleStore? ruleStore,
    BlockedLogStore? blockedLog,
    SuggestionStore? suggestionStore,
    bool autoInitialize = true,
    bool enableSummaryNotificationUpdates = true,
    HomeWidgetSync? widgetSync,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       _widgetSync = widgetSync ?? HomeWidgetSync(),
       _notificationService = notificationService ?? NotificationService(),
       _ownsNotificationService = notificationService == null,
       _iconCacheService = iconCacheService ?? IconCacheService(),
       _store = store ?? DriftNotificationStore(),
       _ruleStore = ruleStore ?? RuleStore(),
       _blockedLog = blockedLog ?? BlockedLogStore(),
       _suggestionStore = suggestionStore ?? SuggestionStore(),
       _enableSummaryNotificationUpdates = enableSummaryNotificationUpdates {
    if (autoInitialize) {
      _initialize();
    }
  }

  final NotificationService _notificationService;
  final bool _ownsNotificationService;
  final IconCacheService _iconCacheService;
  final NotificationStore _store;
  final RuleStore _ruleStore;
  final BlockedLogStore _blockedLog;
  final SuggestionStore _suggestionStore;
  List<StoredRule> _rules = [];

  /// Time source for quiet hours. Replaced in tests.
  final DateTime Function() _clock;

  QuietHoursConfig _quiet = QuietHoursConfig.disabled;
  bool _quietUnreadable = false;
  Set<String> _lowPriorityApps = {};

  /// Notifications held by quiet hours, as "package|id" to the epoch millis
  /// when the window ends. Held items stay in [_notifications] (and in the
  /// database); they are only left out of the main list until then.
  final Map<String, int> _heldUntil = {};
  Timer? _holdTimer;
  static const _lowPriorityKey = 'quiet_hours_low_priority_apps';
  static const _heldKey = legacyHeldKey;

  /// Notifications hidden by a snooze rule, as "package|id" to epoch millis.
  final Map<String, int> _snoozedUntil = {};
  Timer? _snoozeTimer;
  static const _snoozedKey = legacySnoozedKey;
  final bool _enableSummaryNotificationUpdates;

  /// How close in time two posts must be to count as the same message.
  static const repeatWindow = Duration(seconds: 60);
  static const _collapseRepeatsKey = 'collapseRepeats';
  bool _collapseRepeats = true;

  /// Whether the same message posted again under a new id, within
  /// [repeatWindow], is folded into the row already shown. On by default.
  bool get collapseRepeats => _collapseRepeats;

  final HomeWidgetSync _widgetSync;
  bool _widgetShowItems = false;

  /// Opt-in: the home screen widget lists the latest items, not just the
  /// count. Off by default because the widget shows on the lock screen.
  bool get widgetShowItems => _widgetShowItems;

  Future<void> setWidgetShowItems(bool value) async {
    _widgetShowItems = value;
    notifyListeners();
    _updateHomeWidget();
    // Turning it off must not wait for the debounce: item text must leave the
    // widget's storage right away, even if the app is killed a moment later.
    if (!value) await _widgetSync.flush();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(HomeWidgetSync.showItemsKey, value);
    } catch (e) {
      debugPrint('NotificationProvider: could not save widgetShowItems: $e');
    }
  }

  void _updateHomeWidget() {
    _widgetSync.schedule(
      WidgetSummary.from(_visible, showItems: _widgetShowItems),
    );
  }

  /// Tray keys of earlier posts folded into a row, as "package|id" to keys.
  /// Kept in memory only: after a restart the old tray entries are not known.
  final Map<String, Set<String>> _foldedTrayKeys = {};
  List<AppNotification> _notifications = [];
  List<AppNotification> _notificationHistory = [];
  int _historyDays = 7;

  /// Per-app history retention in days (0 = forever), last read from
  /// SharedPreferences. Null until read once without error.
  Map<String, int>? _retentionOverrides;
  Future<void> _retentionWrite = Future<void>.value();
  bool _isInitialized = false;
  bool _disposed = false;
  StreamSubscription<AppNotification>? _subscription;
  StreamSubscription<Map<String, String>>? _signalSubscription;

  // Events from the listener run one after another, in arrival order, so a
  // removal can never overtake the post it belongs to. They wait for the first
  // load so the load does not overwrite them.
  Future<void> _eventQueue = Future<void>.value();
  final Completer<void> _startupGate = Completer<void>();

  /// Wait before the single automatic retry of a failed database read.
  @visibleForTesting
  static Duration loadRetryDelay = const Duration(milliseconds: 300);

  /// How long queued events wait for the first load. A seam for tests.
  static Duration startupGateTimeout = const Duration(seconds: 20);

  /// How long to wait for replayed events before giving up on acknowledging.
  static Duration replayFlushTimeout = const Duration(seconds: 30);
  String? _notificationsLoadError;
  String? _historyLoadError;

  // Throttle rapid notifyListeners() calls triggered by frequent updates
  // (e.g. ongoing progress notifications that arrive many times per second).
  Timer? _notifyThrottle;
  bool _hasPendingUiUpdate = false;
  static const _notifyDebounceDuration = Duration(milliseconds: 100);

  AppLifecycleListener? _lifecycleListener;

  // Getters
  List<AppNotification> get notifications => _visible;
  BlockedLogStore get blockedLog => _blockedLog;
  List<StoredRule> get rules => List.unmodifiable(_rules);
  List<AppNotification> get notificationHistory => _notificationHistory;
  bool get isListening => _notificationService.isListening;
  bool get isInitialized => _isInitialized;
  NotificationService get notificationService => _notificationService;

  bool _isLoadingMore = false;
  bool _hasMoreData = true; // Assuming initially there's more data to load
  int _paginationOffset = 0;
  String? _initError;

  // Rate limiting for debug logs
  DateTime? _lastLogTime;
  String? _lastLoggedNotificationId;

  bool get isLoadingMore => _isLoadingMore;
  bool get hasMoreData => _hasMoreData;
  String? get initError => _initError;

  /// Why the last database read failed (after one automatic retry), or null.
  String? get loadError => _notificationsLoadError ?? _historyLoadError;

  /// Why the last history read failed (after one retry), or null.
  String? get historyLoadError => _historyLoadError;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  /// Forgets the snoozes of [items], saving once.
  void _dropSnoozes(Iterable<AppNotification> items) {
    var changed = false;
    var heldChanged = false;
    for (final n in items) {
      changed = _snoozedUntil.remove(_snoozeKey(n)) != null || changed;
      // A quiet-hours hold on a removed row would only be left behind.
      heldChanged = _heldUntil.remove(_snoozeKey(n)) != null || heldChanged;
    }
    if (changed) _saveSnoozed();
    if (heldChanged) _saveHeld();
  }

  /// The keys of the held rows, for tests.
  @visibleForTesting
  Set<String> get heldKeysForTest => _heldUntil.keys.toSet();

  /// The folded tray keys by row key, for tests.
  @visibleForTesting
  Map<String, Set<String>> get foldedTrayKeysForTest => {
    for (final e in _foldedTrayKeys.entries) e.key: {...e.value},
  };

  /// Forgets the snooze of [n]. Returns true when there was one.
  bool _removeSnooze(AppNotification n) {
    final had = _snoozedUntil.remove(_snoozeKey(n)) != null;
    if (had) _saveSnoozed();
    return had;
  }

  /// Names one active row in the snooze, hold and tray-key maps. The row id
  /// is part of it: two rows can share a package and id (see [_liveIndex]), and
  /// a snooze on one must not hide the other.
  String _snoozeKey(AppNotification n) =>
      n.rowId == null
          ? '${n.packageName}|${n.id}'
          : '${n.packageName}|${n.id}#${n.rowId}';

  /// The last row id handed out. Ids come from the clock in microseconds, kept
  /// strictly increasing, and are raised above every stored id when the list
  /// loads, so a row never gets the id of another one, living or dismissed.
  int _lastRowId = 0;

  int _newRowId() {
    final now = DateTime.now().microsecondsSinceEpoch;
    return _lastRowId = now > _lastRowId ? now : _lastRowId + 1;
  }

  /// The same row: by row id when both have one, else by package and id.
  bool _sameRow(AppNotification a, AppNotification b) =>
      a.rowId != null && b.rowId != null
          ? a.rowId == b.rowId
          : a.packageName == b.packageName && a.id == b.id;

  /// Deletes the stored row of [n]; other rows of its package and id stay.
  Future<void> _deleteRow(AppNotification n) async {
    final rowId = n.rowId;
    if (rowId != null) await _store.deleteNotificationRow(rowId);
  }

  /// Which active row a post or a removal from the source app is about, or -1.
  ///
  /// The Android notification is told apart by package, id (the tag is part of
  /// the id) and tray key, and only a notification that is in the tray can be
  /// updated or removed by its app. Rows here are of two kinds:
  ///  - a posted row has the tray key of its post;
  ///  - a restored row (undo) has no key: it came back from history, it is not
  ///    in the tray, and its app can no longer update it.
  /// So [n] belongs to the row with the same package and id and the same key.
  /// Several rows may share package and id (an undo brings one back next to a
  /// newer message); the newest of those with this key is taken. A post without
  /// a key (only a test or an old caller sends one) falls back to the newest
  /// row with this package and id. Anything else is another message and gets a
  /// row of its own.
  int _liveIndex(AppNotification n) {
    var best = -1;
    for (var i = 0; i < _notifications.length; i++) {
      final e = _notifications[i];
      if (e.packageName != n.packageName || e.id != n.id) continue;
      if (n.key != null && e.key != n.key) continue;
      if (best == -1 || e.timestamp.isAfter(_notifications[best].timestamp)) {
        best = i;
      }
    }
    return best;
  }

  /// The saved notifications, without the ones a snooze rule is hiding and
  /// the ones quiet hours are holding for the digest.
  List<AppNotification> get _visible {
    if (_snoozedUntil.isEmpty && _heldUntil.isEmpty) return _notifications;
    final now = DateTime.now().millisecondsSinceEpoch;
    final heldNow = _clock().millisecondsSinceEpoch;
    return _notifications
        .where(
          (n) =>
              (_snoozedUntil[_snoozeKey(n)] ?? 0) <= now &&
              (_heldUntil[_snoozeKey(n)] ?? 0) <= heldNow,
        )
        .toList();
  }

  /// Quiet hours settings. Off until the user turns them on.
  QuietHoursConfig get quietHours => _quiet;

  /// True when the saved quiet hours settings could not be read or were out
  /// of range. Quiet hours then stay off and nothing is held.
  bool get quietHoursUnreadable => _quietUnreadable;

  /// Apps the user marked low priority. Only these are held.
  Set<String> get lowPriorityApps => Set.unmodifiable(_lowPriorityApps);

  bool isLowPriority(String packageName) =>
      _lowPriorityApps.contains(packageName);

  /// Notifications held right now (newest first). They are still saved,
  /// searchable and exported; the digest card shows them.
  List<AppNotification> get heldNotifications {
    if (_heldUntil.isEmpty) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    final heldNow = _clock().millisecondsSinceEpoch;
    return _notifications
        .where(
          (n) =>
              !n.isRemoved &&
              (_heldUntil[_snoozeKey(n)] ?? 0) > heldNow &&
              (_snoozedUntil[_snoozeKey(n)] ?? 0) <= now,
        )
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  /// One summary of everything held now.
  DigestSummary get digestSummary => summarizeDigest(heldNotifications);

  /// When the earliest running hold ends, or null when nothing is held.
  DateTime? get digestReleaseAt {
    final held = heldNotifications;
    if (held.isEmpty) return null;
    final ms = held
        .map((n) => _heldUntil[_snoozeKey(n)]!)
        .reduce((a, b) => a < b ? a : b);
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// The end of the window that holds [n] now, or null when [n] is not held.
  /// The time of posting decides, not the time of processing, so a post that
  /// waited in the Android queue while the app was closed is judged as of when
  /// it arrived. A window that has already ended holds nothing.
  DateTime? _holdEnd(AppNotification n, {required bool important}) {
    if (important) return null;
    if (!_quiet.hasWindow || !_lowPriorityApps.contains(n.packageName)) {
      return null;
    }
    final now = _clock();
    final at = n.timestamp.isAfter(now) ? now : n.timestamp;
    final end = quietWindowEnd(_quiet, at);
    if (end == null || !end.isAfter(now)) return null;
    return end;
  }

  Future<void> _saveHeld() => _tracked(() async {
    if (await _saveDeadlines(held: true)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_heldKey, jsonEncode(_heldUntil));
    } catch (e) {
      debugPrint('NotificationProvider: could not save held list: $e');
    }
  });

  // Snooze and hold deadlines (schema 10). With a [DeadlineStore] they are
  // columns of the message row, written in the database with the rest of the
  // message; other stores keep the schema 9 SharedPreferences maps. The row ids
  // last written, so only what changed is sent.
  final Map<int, int> _writtenSnoozed = {};
  final Map<int, int> _writtenHeld = {};
  Future<void> _deadlineTail = Future<void>.value();

  /// The entries of a deadline map that name a stored row, by row id.
  Map<int, int> _byRowId(Map<String, int> map) {
    final result = <int, int>{};
    for (final e in map.entries) {
      final at = e.key.lastIndexOf('#');
      final rowId = at < 0 ? null : int.tryParse(e.key.substring(at + 1));
      if (rowId != null) result[rowId] = e.value;
    }
    return result;
  }

  /// Writes the changes of the snooze (or hold) map to the store, one write at
  /// a time and from the map as it is when the write starts, so the latest
  /// state always wins. Returns false when the store has no deadline columns.
  Future<bool> _saveDeadlines({required bool held}) async {
    final store = _store;
    if (store is! DeadlineStore) return false;
    final deadlines = store as DeadlineStore;
    final run = _deadlineTail.then((_) async {
      final written = held ? _writtenHeld : _writtenSnoozed;
      final current = _byRowId(held ? _heldUntil : _snoozedUntil);
      final changes = <int, int?>{
        for (final e in current.entries)
          if (written[e.key] != e.value) e.key: e.value,
        for (final id in written.keys)
          if (!current.containsKey(id)) id: null,
      };
      if (changes.isEmpty) return;
      try {
        await (held
            ? deadlines.setHolds(changes)
            : deadlines.setSnoozes(changes));
        written
          ..clear()
          ..addAll(current);
      } catch (e) {
        debugPrint(
          'NotificationProvider: could not save ${held ? 'held' : 'snoozed'} '
          'list: $e',
        );
      }
    });
    _deadlineTail = run;
    await run;
    return true;
  }

  /// Takes the snooze and hold deadlines stored with [rows] into the maps (what
  /// is in memory wins), applies the quiet-hours rule that holds only mean
  /// something while a window can exist, and arms the timers.
  void _adoptDeadlines(List<Notification> rows) {
    if (_store is! DeadlineStore) return;
    for (final row in rows) {
      final key = '${row.packageName}|${row.id}#${row.rowId}';
      final snoozed = row.snoozedUntil;
      if (snoozed != null) {
        _snoozedUntil.putIfAbsent(key, () => snoozed);
        _writtenSnoozed[row.rowId] = snoozed;
      }
      final held = row.heldUntil;
      if (held != null) {
        _heldUntil.putIfAbsent(key, () => held);
        _writtenHeld[row.rowId] = held;
      }
    }
    if (!_quiet.hasWindow && _heldUntil.isNotEmpty) {
      _heldUntil.clear();
      _saveHeld();
    }
    _expireHeld(notify: false);
    _expireSnoozed();
  }

  bool _legacyDeadlineKeysChecked = false;

  /// Removes the schema 9 snooze and hold keys from SharedPreferences. Runs
  /// after the first successful database read, so the migration that moves
  /// them into the columns has run (it reads them when the database opens).
  /// Normally the migration removed them already; this covers a crash between
  /// its commit and that removal.
  Future<void> _removeLegacyDeadlineKeys() async {
    if (_legacyDeadlineKeysChecked || _store is! DeadlineStore) return;
    _legacyDeadlineKeysChecked = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_snoozedKey);
      await prefs.remove(_heldKey);
    } catch (e) {
      debugPrint('NotificationProvider: could not remove old deadlines: $e');
    }
  }

  /// Reads quiet hours settings. Any problem leaves quiet hours off.
  Future<void> _loadQuietHours(SharedPreferences prefs) async {
    final read = QuietHoursConfig.read(prefs);
    _quiet = read.config;
    _quietUnreadable = read.unreadable;
    try {
      _lowPriorityApps = (prefs.getStringList(_lowPriorityKey) ?? []).toSet();
      final raw = _store is DeadlineStore ? null : prefs.getString(_heldKey);
      if (raw != null) {
        final map = jsonDecode(raw);
        if (map is Map) {
          map.forEach((k, v) {
            if (k is String && v is int) _heldUntil[k] = v;
          });
        }
      }
    } catch (e) {
      // Holding nothing is the safe answer when the lists cannot be read.
      debugPrint('NotificationProvider: could not read quiet hours: $e');
      _lowPriorityApps = {};
      _heldUntil.clear();
      _quiet = QuietHoursConfig.disabled;
      _quietUnreadable = true;
    }
    // Holds only mean something while a window can exist. With unreadable,
    // invalid or switched-off settings nothing may stay hidden.
    if (!_quiet.hasWindow && _heldUntil.isNotEmpty) {
      _heldUntil.clear();
      _saveHeld();
    }
    _expireHeld(notify: false);
  }

  /// Drops finished holds and arms a timer for the next one to end. Items
  /// whose hold ended simply show in the main list again.
  void _expireHeld({bool notify = true}) {
    if (_disposed) return;
    _holdTimer?.cancel();
    _holdTimer = null;
    final now = _clock().millisecondsSinceEpoch;
    final before = _heldUntil.length;
    _heldUntil.removeWhere((_, until) => until <= now);
    if (_heldUntil.length != before) {
      _saveHeld();
      if (notify) {
        _updatePersistentSummaryNotification();
        _scheduleNotifyListeners();
      }
    }
    if (_heldUntil.isEmpty) return;
    final next = _heldUntil.values.reduce((a, b) => a < b ? a : b);
    _holdTimer = Timer(Duration(milliseconds: next - now + 50), _expireHeld);
  }

  /// Moves everything held into the main list now. Nothing is deleted.
  Future<void> releaseHeld({bool Function(String key)? only}) async {
    final before = _heldUntil.length;
    _heldUntil.removeWhere((k, _) => only == null || only(k));
    if (_heldUntil.length == before) return;
    await _saveHeld();
    _expireHeld(notify: false);
    _updatePersistentSummaryNotification();
    notifyListeners();
  }

  /// Saves new quiet hours settings. Held items are released first, so a
  /// change (including turning the feature off) never leaves anything hidden.
  Future<void> setQuietHours(QuietHoursConfig config) async {
    if (!config.isValid) return;
    _quiet = config;
    _quietUnreadable = false;
    final release = releaseHeld();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await config.write(prefs);
    } catch (e) {
      debugPrint('NotificationProvider: could not save quiet hours: $e');
    }
    await release;
  }

  /// Marks or unmarks an app as low priority. Unmarking releases what is held
  /// from that app.
  Future<void> setLowPriority(String packageName, bool value) async {
    final next = {..._lowPriorityApps};
    if (value ? !next.add(packageName) : !next.remove(packageName)) return;
    _lowPriorityApps = next;
    notifyListeners();
    if (!value) {
      await releaseHeld(only: (k) => k.startsWith('$packageName|'));
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_lowPriorityKey, next.toList()..sort());
    } catch (e) {
      debugPrint('NotificationProvider: could not save low priority: $e');
    }
  }

  /// True when an enabled "important" rule matches [n].
  bool isImportant(AppNotification n) =>
      evaluateRules(_rules, n, DateTime.now()).important;

  /// Names of the apps seen so far, sent to the AI to help it match app names.
  List<String> get knownAppNames {
    final names = <String>{
      for (final n in _notifications) n.appName,
      for (final n in _notificationHistory) n.appName,
    }..removeWhere((e) => e.isEmpty);
    return names.take(50).toList();
  }

  @visibleForTesting
  Future<void> loadRulesForTest() => _loadRules();

  Future<void> _loadRules() async {
    // Read inside the queue so a stale read cannot overwrite a change.
    await _ruleQueue(() async => _rules = await _ruleStore.load());
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = _store is DeadlineStore ? null : prefs.getString(_snoozedKey);
      if (raw != null) {
        final map = jsonDecode(raw);
        if (map is Map) {
          map.forEach((k, v) {
            if (k is String && v is int) _snoozedUntil[k] = v;
          });
        }
      }
    } catch (e) {
      debugPrint('NotificationProvider: could not read snoozed list: $e');
    }
    _expireSnoozed();
  }

  Future<void> _saveSnoozed() => _tracked(() async {
    if (await _saveDeadlines(held: false)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_snoozedKey, jsonEncode(_snoozedUntil));
    } catch (e) {
      debugPrint('NotificationProvider: could not save snoozed list: $e');
    }
  });

  /// Drops finished snoozes and arms a timer for the next one to end.
  void _expireSnoozed() {
    if (_disposed) return;
    _snoozeTimer?.cancel();
    _snoozeTimer = null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final before = _snoozedUntil.length;
    _snoozedUntil.removeWhere((_, until) => until <= now);
    if (_snoozedUntil.length != before) {
      _saveSnoozed();
      _updatePersistentSummaryNotification();
      _scheduleNotifyListeners();
    }
    if (_snoozedUntil.isEmpty) return;
    final next = _snoozedUntil.values.reduce((a, b) => a < b ? a : b);
    _snoozeTimer = Timer(
      Duration(milliseconds: next - now + 50),
      _expireSnoozed,
    );
  }

  Future<void> _ruleTail = Future<void>.value();

  /// Runs rule changes one at a time. Each task reads the current rules when
  /// it starts, saves, and only then assigns, so no change is lost to another
  /// one that ran while a save was waiting. A failed task does not stop the
  /// queue.
  Future<T> _ruleQueue<T>(Future<T> Function() task) {
    final run = _ruleTail.then((_) => task());
    _ruleTail = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  /// Saves [next], then makes it the current list. Memory is untouched when
  /// the save throws.
  Future<void> _commitRules(List<StoredRule> next) async {
    await _ruleStore.save(next);
    _rules = next;
    notifyListeners();
  }

  /// Adds a rule. Returns false when the limit is reached (extra rules would be
  /// dropped from disk on the next start).
  Future<bool> addRule(Rule rule) => _ruleQueue(() async {
    if (_rules.length >= RuleStore.maxRules) return false;
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    await _commitRules([StoredRule(id: id, rule: rule), ..._rules]);
    return true;
  });

  /// Replaces the rule with [id], keeping its place in the list and its
  /// enabled switch. Returns false when no rule has that id.
  Future<bool> updateRule(String id, Rule rule) => _ruleQueue(() async {
    if (!_rules.any((r) => r.id == id)) return false;
    await _commitRules([
      for (final r in _rules)
        r.id == id ? StoredRule(id: id, rule: rule, enabled: r.enabled) : r,
    ]);
    return true;
  });

  /// Rules worth offering, worked out on this phone from the archived history.
  /// Read-only: it changes nothing, and any failure gives an empty list.
  Future<List<RuleSuggestion>> loadSuggestions({DateTime? now}) async {
    try {
      final at = now ?? DateTime.now();
      final excluded = await _notificationService.getExcludedApps();
      final dismissed = await _suggestionStore.activeDismissed(at);
      return SuggestionEngine.suggest(
        history: List.of(_notificationHistory),
        rules: _rules,
        now: at,
        dismissedIds: dismissed,
        excludedPackages: excluded,
      );
    } catch (e) {
      debugPrint('NotificationProvider: could not load suggestions: $e');
      return const [];
    }
  }

  /// "Not now": hides the suggestion for 30 days. A failed write is ignored.
  Future<void> dismissSuggestion(String id, {DateTime? now}) async {
    try {
      await _suggestionStore.dismiss(id, now ?? DateTime.now());
    } catch (e) {
      debugPrint('NotificationProvider: could not save dismissal: $e');
    }
  }

  Future<void> removeRule(String id) =>
      _ruleQueue(() => _commitRules(_rules.where((r) => r.id != id).toList()));

  Future<void> setRuleEnabled(String id, bool enabled) => _ruleQueue(
    () => _commitRules([
      for (final r in _rules) r.id == id ? r.copyWith(enabled: enabled) : r,
    ]),
  );

  void _scheduleNotifyListeners() {
    if (_disposed) return;
    _hasPendingUiUpdate = true;
    if (_notifyThrottle != null) {
      return;
    }
    _notifyThrottle = Timer(_notifyDebounceDuration, () {
      _notifyThrottle = null;
      if (!_hasPendingUiUpdate) {
        return;
      }
      _hasPendingUiUpdate = false;
      notifyListeners();
    });
  }

  @visibleForTesting
  Future<void> testInitialize() => _initialize();

  /// Starts again after a failed start. Safe to call more than once.
  Future<void> retryInitialize() {
    _initError = null;
    notifyListeners();
    return _initialize();
  }

  // Initialize the provider
  /// Set when the user switches capture off in Settings; the app then never
  /// starts listening by itself (launch or resume) until they switch it on.
  static const _userPausedKey = 'captureUserPaused';

  Future<bool> _isUserPaused() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_userPausedKey) ?? false;
    } catch (e) {
      debugPrint('NotificationProvider: could not read paused flag: $e');
      return false;
    }
  }

  Future<void> _setUserPaused(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_userPausedKey, value);
    } catch (e) {
      debugPrint('NotificationProvider: could not save paused flag: $e');
    }
  }

  Future<void> _initialize() async {
    if (_disposed) return;
    debugPrint('NotificationProvider: Initializing...');
    // Subscribe first, so nothing posted while the rest starts is missed.
    // Events wait in the queue until the first load is done.
    _startListeningToNotifications();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed) return;
      _historyDays = prefs.getInt('historyDays') ?? 7;
      _collapseRepeats = prefs.getBool(_collapseRepeatsKey) ?? true;
      _widgetShowItems = prefs.getBool(HomeWidgetSync.showItemsKey) ?? false;
      await _loadQuietHours(prefs);
      await _loadRules();
      if (_disposed) return;
      await _notificationService.initialize();
      if (_disposed) return;
      final hasPermission = await _notificationService.isPermissionGranted();
      if (_disposed) return;
      if (hasPermission && !await _isUserPaused()) {
        await _notificationService.startListening();
      }
      if (_disposed) return;
      await _loadNotifications(merge: true);
      await loadHistory();
      if (_disposed) return;
      _setupLifecycleListener();
      _isInitialized = true;
      _initError = null;
      debugPrint(
        'NotificationProvider: Initialization complete. isInitialized: $_isInitialized',
      );
    } catch (e, stack) {
      debugPrint('NotificationProvider: Initialization failed: $e\n$stack');
      if (_disposed) return;
      _isInitialized = true; // Unblock the UI so it doesn't spin forever
      _initError = e.toString();
    } finally {
      // The first load is done (or failed): events may be processed now.
      if (!_startupGate.isCompleted) _startupGate.complete();
    }
    notifyListeners();
    // Replay what the Android side queued while the app was closed, even
    // after a failed start, so the native side learns that Dart is ready.
    // This runs after the gate opened, so the UI is not kept waiting.
    if (!_disposed) await _drainNativeQueue();
  }

  bool _nativeQueueDrained = false;
  bool _draining = false;
  bool _drainAgain = false;

  /// App icons the native side sent with its signals. The queue keeps no icons,
  /// so an event without one gets the icon its app sent earlier in this session.
  final Map<String, String> _liveIcons = {};

  /// Replays notifications queued natively. Needs the subscription made at the
  /// start of [_initialize]; runs once per provider at start. Events are
  /// acknowledged only after the serial queue has processed them, and the
  /// drain repeats until the native side reports it has caught up. After that
  /// the native side signals every new event and [_onPendingSignal] drains again.
  Future<void> _drainNativeQueue() async {
    if (_nativeQueueDrained || _disposed) return;
    _nativeQueueDrained = true;
    await _runDrain();
  }

  /// A live event was queued natively. Signals that come while a drain runs, or
  /// before the first drain has started, are covered by another pass.
  void _onPendingSignal(Map<String, String> icons) {
    if (_disposed) return;
    _liveIcons.addAll(icons);
    if (!_nativeQueueDrained) return;
    if (_draining) {
      _drainAgain = true;
      return;
    }
    unawaited(_runDrain());
  }

  Future<void> _runDrain() async {
    _draining = true;
    try {
      do {
        _drainAgain = false;
        await _drainRounds();
      } while (_drainAgain && !_disposed);
    } finally {
      _draining = false;
    }
  }

  Future<void> _drainRounds() async {
    try {
      const maxRounds = 10;
      for (var round = 0; round < maxRounds && !_disposed; round++) {
        // The last round makes the native side switch to live events.
        final drain = await _notificationService.drainPendingEvents(
          force: round == maxRounds - 1,
        );
        final upTo = drain.upToSeq;
        if (upTo != null) {
          // The stream delivers in a microtask: let every replayed event reach
          // the serial queue, then wait until they are stored.
          await Future<void>.delayed(Duration.zero);
          var flushed = false;
          await _serial(() async {
            flushed = true;
          }).timeout(replayFlushTimeout, onTimeout: () {});
          // Without a finished flush the events may be unprocessed: keep them.
          // A disposed provider dropped them unstored, so keep those too.
          if (flushed && !_disposed) {
            await _notificationService.ackPendingEvents(upTo);
          }
        }
        if (drain.ready) break;
      }
    } catch (e, stack) {
      debugPrint(
        'NotificationProvider: Draining queued events failed: $e\n$stack',
      );
    }
  }

  // Make method public
  Future<void> loadNotifications() => _loadNotifications();

  /// With [merge], items already in memory (for example new ones from the
  /// listener) that are not in the database yet are kept.
  Future<void> _loadNotifications({bool merge = false}) async {
    debugPrint('NotificationProvider: Loading notifications from database...');
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final dbNotifs = await _store.getAllNotifications();
        final exclusionSets = await Future.wait<Set<String>>([
          _notificationService.getExcludedApps(),
          _notificationService.getExcludedChannelKeys(),
        ]);
        if (_disposed) return;
        for (final row in dbNotifs) {
          if (row.rowId > _lastRowId) _lastRowId = row.rowId;
        }
        _adoptDeadlines(dbNotifs);
        unawaited(_removeLegacyDeadlineKeys());
        final excludedApps = exclusionSets[0];
        final excludedChannels = exclusionSets[1];
        final loaded =
            dbNotifs
                .map(_fromDbNotification)
                .where(
                  (n) =>
                      _isNotificationAllowed(n, excludedApps, excludedChannels),
                )
                .toList();
        if (merge) {
          final loadedKeys = {for (final n in loaded) _snoozeKey(n)};
          // The in-memory copy of an item is at least as new as the stored one.
          final inMemory = {for (final n in _notifications) _snoozeKey(n): n};
          _notifications = [
            for (final n in loaded) inMemory[_snoozeKey(n)] ?? n,
            for (final n in _notifications)
              if (!loadedKeys.contains(_snoozeKey(n))) n,
          ];
        } else {
          _notifications = loaded;
        }
        _paginationOffset = dbNotifs.length;
        _notifications.sort((a, b) => b.timestamp.compareTo(a.timestamp));
        _notificationsLoadError = null;
        debugPrint(
          'NotificationProvider: Loaded ${_notifications.length} notifications from database (${dbNotifs.length - _notifications.length} filtered by exclusion).',
        );
        break;
      } catch (e) {
        // A failed read (locked or busy database) must not delete saved data.
        // Keep what is in memory, try once more, then report the error.
        debugPrint('NotificationProvider: Error loading notifications: $e');
        if (attempt == 0) {
          await Future<void>.delayed(loadRetryDelay);
          if (_disposed) return;
        } else {
          _notificationsLoadError = 'Could not load notifications: $e';
        }
      }
    }
    _updatePersistentSummaryNotification();
    notifyListeners();
  }

  /// When history was last pruned and with which retention settings. Pruning
  /// deletes rows in the database, so it runs once per app start, at most once
  /// an hour after that, and at once when a retention setting changed. Reading
  /// history (settings screens, import, restore) does not prune every time.
  DateTime? _lastPruneAt;
  String? _lastPruneKey;
  static const _pruneInterval = Duration(hours: 1);

  /// When history was last read through [loadHistory] (which prunes when due).
  /// An archive reloads once this is older than [_pruneInterval], so a process
  /// that stays alive for days still prunes about once an hour. A retention
  /// change clears it, so the next archive applies the change.
  DateTime? _lastHistoryLoadAt;

  @visibleForTesting
  set debugLastHistoryLoadAt(DateTime? value) => _lastHistoryLoadAt = value;

  Future<void> _loadHistoryIfStale() async {
    final last = _lastHistoryLoadAt;
    if (_disposed) return;
    if (last == null || DateTime.now().difference(last) >= _pruneInterval) {
      await loadHistory();
    }
  }

  bool _pruneDue(String key) {
    final last = _lastPruneAt;
    return last == null ||
        key != _lastPruneKey ||
        DateTime.now().difference(last) >= _pruneInterval;
  }

  Future<void> loadHistory() async {
    debugPrint('NotificationProvider: Loading history from database...');
    _lastHistoryLoadAt = DateTime.now();
    // Re-read the retention settings so changes from the settings screens
    // take effect without restarting the app.
    try {
      final prefs = await SharedPreferences.getInstance();
      _historyDays = prefs.getInt('historyDays') ?? _historyDays;
      final overrides = parseRetentionOverrides(
        prefs.getString(historyRetentionOverridesKey),
      );
      if (overrides == null) {
        debugPrint(
          'NotificationProvider: Per-app retention setting is unreadable, '
          '${_retentionOverrides == null ? 'skipping pruning' : 'using the last good value'}.',
        );
      } else {
        _retentionOverrides = overrides;
      }
    } catch (e) {
      debugPrint(
        'NotificationProvider: Failed to read retention preferences, using existing values ($_historyDays): $e',
      );
    }
    if (_disposed) return;

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        // Without the per-app settings we cannot tell which apps the user
        // wanted kept longer, so nothing is deleted this time.
        final overrides = _retentionOverrides;
        final pruneKey =
            '$_historyDays|${encodeRetentionOverrides(overrides ?? const {})}';
        if (overrides != null && _pruneDue(pruneKey)) {
          final now = DateTime.now();
          DateTime? cutoffFor(int days) =>
              days > 0 ? now.subtract(Duration(days: days)) : null;
          final defaultCutoff = cutoffFor(_historyDays);
          final overrideCutoffs = {
            for (final e in overrides.entries) e.key: cutoffFor(e.value),
          };
          if (defaultCutoff != null ||
              overrideCutoffs.values.any((c) => c != null)) {
            await _store.pruneHistory(
              defaultCutoff: defaultCutoff,
              overrideCutoffs: overrideCutoffs,
            );
          }
          _lastPruneAt = now;
          _lastPruneKey = pruneKey;
        }
        // "Forever" (0), globally or for one app, is never pruned.
        final rows = await _store.getAllHistory();
        if (_disposed) return;
        // Newest archived first: the order they were deleted in.
        rows.sort(
          (a, b) => (b.archivedAt ?? b.timestamp).compareTo(
            a.archivedAt ?? a.timestamp,
          ),
        );
        for (final row in rows) {
          // Archived rows share the id space of active ones: never hand out
          // an id that a history row holds (a restore brings the row back).
          if (row.rowId > _lastRowId) _lastRowId = row.rowId;
        }
        _notificationHistory = rows.map(_fromDbNotificationHistory).toList();
        _historyLoadError = null;
        debugPrint(
          'NotificationProvider: Loaded ${_notificationHistory.length} history entries from database.',
        );
        break;
      } catch (e) {
        // Keep the saved history; a failed read must not delete it.
        debugPrint('NotificationProvider: Error loading history: $e');
        if (attempt == 0) {
          await Future<void>.delayed(loadRetryDelay);
          if (_disposed) return;
        } else {
          _historyLoadError = 'Could not load history: $e';
        }
      }
    }
    notifyListeners();
  }

  /// How many days history is kept for apps without their own setting.
  /// 0 means forever.
  int get historyDays => _historyDays;

  /// Per-app history retention in days, by package name. 0 means forever.
  /// Apps without an entry use the global setting.
  Future<Map<String, int>> getHistoryRetentionOverrides() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return parseRetentionOverrides(
            prefs.getString(historyRetentionOverridesKey),
          ) ??
          <String, int>{};
    } catch (e) {
      debugPrint('NotificationProvider: Could not read retention: $e');
      return <String, int>{};
    }
  }

  /// Sets how long history of one app is kept; [days] 0 means forever and
  /// null removes the override, so the global setting applies again.
  ///
  /// Nothing is deleted here. Older entries go at the next history cleanup
  /// ([loadHistory]), which skips saved entries.
  Future<void> setHistoryRetention(String packageName, int? days) {
    if (packageName.trim().isEmpty) {
      throw ArgumentError.value(
        packageName,
        'packageName',
        'must not be blank',
      );
    }
    if (days != null && days < 0) {
      throw ArgumentError.value(days, 'days', 'must not be negative');
    }
    return _retentionSerial(() async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(historyRetentionOverridesKey);
      final current = parseRetentionOverrides(raw);
      if (current == null) {
        // Never overwrite a value we cannot read: it may hold other apps. Only
        // [resetHistoryRetentionOverrides] replaces it.
        throw StateError('Stored retention settings are unreadable');
      }
      if (days == null) {
        current.remove(packageName);
      } else {
        current[packageName] = days;
      }
      final saved = await prefs.setString(
        historyRetentionOverridesKey,
        encodeRetentionOverrides(current),
      );
      if (!saved) throw StateError('Could not save retention settings');
      _retentionOverrides = current;
      // The next archive reads history again, which prunes with the new setting.
      _lastHistoryLoadAt = null;
    });
  }

  /// Runs [task] after the earlier retention writes. Writes run one after
  /// another so two quick changes do not lose one.
  Future<T> _retentionSerial<T>(Future<T> Function() task) {
    final done = Completer<T>();
    _retentionWrite = _retentionWrite.then((_) async {
      try {
        done.complete(await task());
      } catch (e, stack) {
        done.completeError(e, stack);
      }
    });
    return done.future;
  }

  /// True when the stored per-app settings cannot be read. History cleanup is
  /// paused until [resetHistoryRetentionOverrides] clears them.
  Future<bool> retentionSettingsUnreadable() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return parseRetentionOverrides(
            prefs.getString(historyRetentionOverridesKey),
          ) ==
          null;
    } catch (e) {
      debugPrint('NotificationProvider: Could not read retention: $e');
      return false;
    }
  }

  /// Removes every per-app setting, so all apps use the default retention, and
  /// runs the history cleanup that was paused while they were unreadable. The
  /// only way to replace an unreadable stored value.
  Future<void> resetHistoryRetentionOverrides() async {
    await _retentionSerial(() async {
      final prefs = await SharedPreferences.getInstance();
      final removed = await prefs.remove(historyRetentionOverridesKey);
      if (!removed) throw StateError('Could not reset retention settings');
      _retentionOverrides = <String, int>{};
    });
    await loadHistory();
  }

  /// Adds [incoming] settings for apps without a local one, skipping any that
  /// would keep history for less time than the default. Returns how many
  /// were added; [unreadable] is true when the stored value cannot be read, in
  /// which case it is left untouched.
  Future<({int applied, bool unreadable})> _mergeRetention(
    Map<String, int> incoming,
  ) => _retentionSerial(() async {
    final prefs = await SharedPreferences.getInstance();
    final current = parseRetentionOverrides(
      prefs.getString(historyRetentionOverridesKey),
    );
    if (current == null) return (applied: 0, unreadable: true);
    final defaultDays = prefs.getInt('historyDays') ?? _historyDays;
    var applied = 0;
    for (final e in incoming.entries) {
      if (e.key.trim().isEmpty || e.value < 0) continue;
      if (current.containsKey(e.key)) continue; // the local choice wins
      // An import may only keep history longer than this phone's default,
      // never shorten it, because the next cleanup would delete the older rows.
      final keepsAtLeastDefault =
          e.value == 0 || (defaultDays != 0 && e.value >= defaultDays);
      if (!keepsAtLeastDefault) continue;
      current[e.key] = e.value;
      applied++;
    }
    if (applied == 0) return (applied: 0, unreadable: false);
    final saved = await prefs.setString(
      historyRetentionOverridesKey,
      encodeRetentionOverrides(current),
    );
    if (!saved) throw StateError('Could not save retention settings');
    _retentionOverrides = current;
    return (applied: applied, unreadable: false);
  });

  /// Retries both database reads, for the Retry button.
  Future<void> reloadAll() async {
    await loadNotifications();
    await loadHistory();
  }

  /// Turns repeat suppression on or off and remembers the choice.
  Future<void> setCollapseRepeats(bool value) async {
    _collapseRepeats = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_collapseRepeatsKey, value);
    } catch (e) {
      debugPrint('NotificationProvider: could not save collapseRepeats: $e');
    }
  }

  /// The newest active row that [n] repeats: same app, channel, title and
  /// text, a different id, posted within [repeatWindow]. Null when off, when
  /// the text is empty, or when nothing matches.
  int _repeatIndex(AppNotification n) {
    if (!_collapseRepeats || (n.title.isEmpty && n.body.isEmpty)) return -1;
    var best = -1;
    for (var i = 0; i < _notifications.length; i++) {
      final e = _notifications[i];
      if (e.isRemoved ||
          e.packageName != n.packageName ||
          e.id == n.id ||
          e.channelId != n.channelId ||
          e.title != n.title ||
          e.body != n.body) {
        continue;
      }
      if (n.timestamp.difference(e.timestamp).abs() > repeatWindow) continue;
      if (best == -1 || e.timestamp.isAfter(_notifications[best].timestamp)) {
        best = i;
      }
    }
    return best;
  }

  /// Removes [n] from the tray, and the earlier posts folded into it.
  Future<void> _removeFromTray(AppNotification n) async {
    final folded = _foldedTrayKeys.remove(_snoozeKey(n));
    await _notificationService.removeNotificationFromSystemTray(n.key);
    for (final key in folded ?? const <String>{}) {
      if (key != n.key) {
        await _notificationService.removeNotificationFromSystemTray(key);
      }
    }
  }

  /// A tray key that is posted again is live again, so it must no longer be
  /// cancelled together with the row it was once folded into: apps reuse ids
  /// for unrelated messages.
  void _forgetFoldedTrayKey(String? key) {
    if (key == null || _foldedTrayKeys.isEmpty) return;
    _foldedTrayKeys.removeWhere((_, keys) {
      keys.remove(key);
      return keys.isEmpty;
    });
  }

  /// The time a rule's hours are judged at. A replayed event (from the Android
  /// queue) is judged at the time it was posted, never in the future; a live
  /// one at now.
  DateTime _ruleTime(AppNotification n) {
    final now = _clock();
    if (!n.fromQueue) return now;
    return n.timestamp.isAfter(now) ? now : n.timestamp;
  }

  /// Saves one new or updated notification, after the rules had their say.
  /// Returns whether the app now holds it (a row stored, updated or folded);
  /// false when a rule ignored it, so the caller leaves it in the tray.
  Future<bool> _ingestSaved(
    AppNotification notification,
    bool shouldLog, {
    bool applyRules = true,
  }) async {
    _forgetFoldedTrayKey(notification.key);
    // The row this post updates, if it is the live update of one (see
    // [_liveIndex]); any other post is a new message and gets a row of its own.
    final existingIdx = _liveIndex(notification);
    final isUpdate = existingIdx != -1;
    // Updates are checked too: the new text may match a rule the old one did
    // not. With no rules there is nothing to check, which keeps rapid progress
    // updates cheap.
    final outcome =
        !applyRules || _rules.isEmpty
            ? RuleOutcome.none
            : evaluateRules(_rules, notification, _ruleTime(notification));
    if (outcome.ignore) {
      // A rule says not to keep this one. Note it in the blocked log.
      _logBlockedByRule(notification);
      if (shouldLog) {
        debugPrint(
          'NotificationProvider: Notification \\${notification.id} ignored by a rule.',
        );
      }
      if (isUpdate) {
        // The stored version must not stay once the new text is ignored.
        final gone = _notifications[existingIdx];
        _notifications.removeWhere((n) => _sameRow(n, gone));
        _removeSnooze(gone);
        if (_heldUntil.remove(_snoozeKey(gone)) != null) _saveHeld();
        await _deleteRow(gone);
      }
      return false;
    }

    // The same message under a new id: fold it into the row already shown.
    final repeatIdx = isUpdate ? -1 : _repeatIndex(notification);
    AppNotification? folded;
    int? carriedSnooze;
    if (repeatIdx != -1) {
      final existing = _notifications[repeatIdx];
      if (notification.timestamp.isBefore(existing.timestamp)) {
        // A late, older copy: nothing to show, but its tray entry must still
        // go when the row is dismissed.
        final k = notification.key;
        if (k != null) {
          (_foldedTrayKeys[_snoozeKey(existing)] ??= <String>{}).add(k);
        }
        return true;
      }
      folded = existing;
      carriedSnooze = _snoozedUntil[_snoozeKey(existing)];
    }

    // The row this post is stored in. A folded post takes over the row of the
    // earlier one (same row id, new text and id), so its snooze, hold and tray
    // keys stay with it; a new message gets a row id of its own.
    late final AppNotification stored;
    if (folded != null) {
      final oldKey = _snoozeKey(folded);
      final keys = _foldedTrayKeys.remove(oldKey) ?? <String>{};
      final oldTrayKey = folded.key;
      if (oldTrayKey != null) keys.add(oldTrayKey);
      stored = notification.copyWith(
        iconData: notification.iconData ?? folded.iconData,
        saved: folded.saved,
        rowId: folded.rowId ?? _newRowId(),
      );
      // The key names the id too, so the row's entries move to the new key:
      // the original snooze deadline is kept (not restarted), the hold is
      // judged again below, and no entry stays behind under the old key.
      final newKey = _snoozeKey(stored);
      if (keys.isNotEmpty) _foldedTrayKeys[newKey] = keys;
      if (newKey != oldKey) {
        final snoozed = _snoozedUntil.remove(oldKey);
        if (snoozed != null) {
          _snoozedUntil[newKey] = snoozed;
          _saveSnoozed();
        }
        if (_heldUntil.remove(oldKey) != null) _saveHeld();
      }
      _notifications[repeatIdx] = stored;
      if (shouldLog) {
        debugPrint(
          'NotificationProvider: Notification \${notification.id} repeats \${folded.id}, folded into it.',
        );
      }
    } else if (isUpdate) {
      final existing = _notifications[existingIdx];
      // A replayed post older than the stored one must not overwrite it.
      if (notification.fromQueue &&
          notification.timestamp.isBefore(existing.timestamp)) {
        return true;
      }
      // Ongoing notification updated in place (e.g. download/install progress).
      // A replayed post has no icon; keep the one already known.
      // The incoming post never carries the user's bookmark, so keep it.
      stored = notification.copyWith(
        iconData: notification.iconData ?? existing.iconData,
        saved: existing.saved,
        rowId: existing.rowId ?? _newRowId(),
      );
      _notifications[existingIdx] = stored;
      if (shouldLog) {
        debugPrint(
          'NotificationProvider: Updated existing notification \\${notification.id} in place.',
        );
      }
    } else {
      // New notification - insert at top
      stored = notification.copyWith(rowId: _newRowId());
      _notifications.insert(0, stored);
      if (shouldLog) {
        debugPrint(
          'NotificationProvider: Inserting new notification \\${notification.id} into database...',
        );
      }
    }

    final snooze = outcome.snoozeMinutes;
    if (snooze == null) {
      // An older snooze on this row must not hide the new post.
      _removeSnooze(stored);
    } else {
      final key = _snoozeKey(stored);
      final now = DateTime.now().millisecondsSinceEpoch;
      final running = _snoozedUntil[key];
      // A running snooze is not pushed back by each update of the same item.
      if ((!isUpdate && folded == null) || running == null || running <= now) {
        _snoozedUntil[key] =
            DateTime.now()
                .add(Duration(minutes: snooze))
                .millisecondsSinceEpoch;
        _saveSnoozed();
        _expireSnoozed();
      }
    }
    // Quiet hours: judged on every post, so an older hold for the same app and
    // id never outlives the window it was made for.
    final holdEnd = _holdEnd(notification, important: outcome.important);
    final holdKey = _snoozeKey(stored);
    if (holdEnd == null) {
      if (_heldUntil.remove(holdKey) != null) _saveHeld();
    } else {
      _heldUntil[holdKey] = holdEnd.millisecondsSinceEpoch;
      _saveHeld();
      _expireHeld(notify: false);
    }
    // One write: a new row, or the same row id rewritten (an update, or a fold
    // that gives the row its new id). Nothing else needs deleting.
    await _store.insertNotification(_toDbNotification(stored));
    if (folded != null && carriedSnooze != null) _saveSnoozed();
    if (shouldLog) {
      debugPrint(
        'NotificationProvider: Notification \\${notification.id} saved to database.',
      );
    }
    return true;
  }

  /// Notes a rule-ignored notification in the blocked log. It does not wait for
  /// the write and never throws: the log is best effort and must not slow or
  /// stop capture.
  void _logBlockedByRule(AppNotification notification) {
    final now = DateTime.now();
    // Judged at the same time as the decision to ignore it: a replayed post
    // matched its rule's hours at the time it was posted.
    final stored = firstIgnoringRule(
      _rules,
      notification,
      _ruleTime(notification),
    );
    // No matching rule to name: nothing honest to log.
    if (stored == null) return;
    try {
      unawaited(
        _tracked(
          () => _blockedLog
              .add(
                BlockedEntry.fromNotification(
                  notification,
                  reason: BlockedReason.rule,
                  blockedAt: now,
                  ruleId: stored.id,
                  ruleName: stored.rule.name,
                ),
                now: now,
              )
              .catchError((Object e) {
                debugPrint(
                  'NotificationProvider: could not write blocked log: $e',
                );
              }),
        ),
      );
    } catch (e) {
      debugPrint('NotificationProvider: could not write blocked log: $e');
    }
  }

  /// Puts a blocked notification back among the visible ones. It is saved like
  /// any other notification; rules are not applied again, or the rule that hid
  /// it would hide it again. A visible notification of the same app and id that
  /// is newer than the entry is not overwritten: the result is
  /// [RestoreResult.newerExists] and the log entry stays.
  Future<RestoreResult> restoreBlocked(BlockedEntry entry) => _serial(() async {
    final notification = entry.toNotification();
    final hasNewer = _notifications.any(
      (n) =>
          n.id == notification.id &&
          n.packageName == notification.packageName &&
          n.timestamp.isAfter(notification.timestamp),
    );
    if (hasNewer) return RestoreResult.newerExists;
    await _ingestSaved(notification, false, applyRules: false);
    _notifications.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    await _blockedLog.removeWhere((e) => e.identity == entry.identity);
    _updatePersistentSummaryNotification();
    notifyListeners();
    return RestoreResult.restored;
  });

  /// Turns off the rule that hid [entry], so the change can be undone from the
  /// Rules screen, then removes every log entry of that rule.
  Future<StopBlockingResult> turnOffRuleFor(BlockedEntry entry) async {
    final ruleId = entry.ruleId;
    final now = DateTime.now();
    StoredRule? rule;
    for (final r in _rules) {
      if (r.id == ruleId) rule = r;
    }
    if (rule == null) {
      final removed = await _blockedLog.removeWhere((e) => e.ruleId == ruleId);
      return StopBlockingResult(
        ruleFound: false,
        othersStillMatch: false,
        removed: removed,
      );
    }
    final wasEnabled = rule.enabled;
    if (wasEnabled) await setRuleEnabled(rule.id, false);
    final othersStillMatch =
        firstIgnoringRule(
          _rules.where((r) => r.id != rule!.id),
          entry.toNotification(),
          now,
        ) !=
        null;
    final removed = await _blockedLog.removeWhere((e) => e.ruleId == ruleId);
    return StopBlockingResult(
      ruleFound: true,
      wasEnabled: wasEnabled,
      othersStillMatch: othersStillMatch,
      removed: removed,
    );
  }

  /// Runs the same path as a notification arriving from the listener.
  @visibleForTesting
  Future<void> debugIngest(AppNotification notification) =>
      _serial(() => _ingestSaved(notification, false));

  // Start listening to notification stream. Does nothing when already
  // subscribed or disposed, so a retry can call it again.
  void _startListeningToNotifications() {
    if (_disposed || _subscription != null) return;
    debugPrint(
      'NotificationProvider: Starting to listen to notification stream...',
    );
    _subscription = _notificationService.notificationsStream.listen(
      _enqueueEvent,
    );
    _signalSubscription = _notificationService.pendingEventSignals.listen(
      _onPendingSignal,
    );
  }

  void _enqueueEvent(AppNotification notification) {
    _serial(() => _handleEvent(notification)).catchError((
      Object e,
      StackTrace stack,
    ) {
      debugPrint('NotificationProvider: Error handling event: $e\n$stack');
    });
  }

  /// Writes started without anyone waiting for them (saved lists, the blocked
  /// log). Tracked so a test can wait for them; see [debugFlushEvents].
  final Set<Future<void>> _background = {};

  Future<void> _tracked(Future<void> Function() task) {
    late final Future<void> f;
    f = task().whenComplete(() => _background.remove(f));
    _background.add(f);
    return f;
  }

  /// Waits until every event already sent to the provider has been handled and
  /// every background write has finished. Events reach the queue one event-loop
  /// turn after `controller.add`, so let that turn pass first (for example with
  /// `pumpEventQueue`). Tests use this instead of sleeping.
  @visibleForTesting
  Future<void> debugFlushEvents() async {
    while (true) {
      final queue = _eventQueue;
      await queue;
      if (_background.isNotEmpty) await Future.wait(_background.toList());
      if (identical(queue, _eventQueue) && _background.isEmpty) return;
    }
  }

  /// Runs [task] after everything queued before it. The result or error goes to
  /// the caller; the queue itself never breaks. Tasks must not wait on another
  /// queued task.
  Future<T> _serial<T>(Future<T> Function() task) {
    final done = Completer<T>();
    _eventQueue = _eventQueue.then((_) async {
      try {
        done.complete(await task());
      } catch (e, stack) {
        done.completeError(e, stack);
      }
    });
    return done.future;
  }

  Future<void> _handleEvent(AppNotification notification) async {
    // A hung start must not stall the queue for ever.
    await _startupGate.future.timeout(startupGateTimeout, onTimeout: () {});
    if (_disposed) return;
    // Rate limiting for debug logs - only log once per second for the same notification
    final now = DateTime.now();
    final shouldLog =
        _lastLogTime == null ||
        _lastLoggedNotificationId != notification.id ||
        now.difference(_lastLogTime!).inSeconds >= 1;

    if (shouldLog && notification.title.isNotEmpty) {
      debugPrint(
        'Provider received notification: \\${notification.title} from \\${notification.packageName}',
      );
      _lastLogTime = now;
      _lastLoggedNotificationId = notification.id;
    }

    if (notification.isRemoved) {
      await _handleRemovalEvent(notification, shouldLog);
    } else {
      if (notification.iconData == null) {
        final known = _liveIcons[notification.packageName];
        if (known != null) {
          notification = notification.copyWith(iconData: known);
        }
      }
      if (notification.iconData != null) {
        try {
          await _iconCacheService.cacheIcon(
            notification.packageName,
            notification.iconData!,
          );
        } catch (e) {
          debugPrint('NotificationProvider: Could not cache icon: $e');
        }
        if (_disposed) return;
      }
      final kept = await _ingestSaved(notification, shouldLog);
      // The app decided to keep it and has stored it: only now does it leave the
      // shade. One a rule ignored stays there, and is in the blocked log.
      if (kept &&
          !_disposed &&
          notification.key != null &&
          _notificationService.removeSystemTrayNotification) {
        await _notificationService.removeSavedFromSystemTray(notification.key);
      }
    }
    if (_disposed) return;
    if (shouldLog) {
      debugPrint(
        'Provider notifications list now has \\${_notifications.length} items',
      );
    }
    _updatePersistentSummaryNotification();
    // Debounce UI rebuilds so rapid-fire updates (e.g. progress bars) are
    // coalesced into a single frame instead of causing continuous redraws.
    _scheduleNotifyListeners();
  }

  Future<void> _handleRemovalEvent(
    AppNotification notification,
    bool shouldLog,
  ) async {
    // Package, id and tray key name the row (see [_liveIndex]): sbn.id is not
    // unique across apps, and a restored message of the same id is not the one
    // the app just removed.
    final idx = _liveIndex(notification);
    if (idx == -1) return;
    if (!_notificationService.removeIfSourceAppRemoves) {
      if (shouldLog) {
        debugPrint(
          'NotificationProvider: Source app removed notification, but setting is off. Keeping in app.',
        );
      }
      return;
    }
    final removedNotif = _notifications[idx].copyWith(isRemoved: true);
    await addToHistory(removedNotif);
    await _deleteRow(removedNotif);
    // Other calls may have changed the list during the awaits above, so
    // remove by identity, not by the index found earlier.
    _notifications.removeWhere((n) => _sameRow(n, removedNotif));
    _removeSnooze(removedNotif);
    if (_heldUntil.remove(_snoozeKey(removedNotif)) != null) _saveHeld();
    _foldedTrayKeys.remove(_snoozeKey(removedNotif));
    if (shouldLog) {
      debugPrint(
        'NotificationProvider: Notification \\${removedNotif.id} deleted from active database due to source app removal.',
      );
    }
    notifyListeners();
  }

  /// Whether Android currently lets this app read notifications.
  Future<bool> hasNotificationAccess() =>
      _notificationService.isPermissionGranted();

  // Open notification listener settings directly
  Future<void> openNotificationSettings() async {
    await _notificationService.openNotificationSettings();
  }

  // Request notification listening permission
  Future<bool> requestPermission() async {
    final permissionGranted = await _notificationService.requestPermission();
    if (permissionGranted) {
      // Granting access starts capture, so the user's earlier pause is over.
      await _setUserPaused(false);
      await _notificationService.startListening();
      notifyListeners();
    }
    return permissionGranted;
  }

  // Start notification listening
  Future<void> startListening() async {
    await _setUserPaused(false);
    await _notificationService.startListening();
    notifyListeners();
  }

  // Stop notification listening
  Future<void> stopListening() async {
    await _setUserPaused(true);
    await _notificationService.stopListening();
    notifyListeners();
  }

  void setRemoveIfSourceAppRemoves(bool value) {
    _notificationService.setRemoveIfSourceAppRemoves(value);
    notifyListeners();
  }

  // Clear all visible notifications, returns the cleared list for undo.
  // Snoozed (hidden) ones and ones that arrive during the awaits are kept.
  Future<List<AppNotification>> clearAllNotifications() =>
      _serial(_clearAllNow);

  Future<List<AppNotification>> _clearAllNow() async {
    debugPrint('NotificationProvider: Clearing all notifications...');
    final cleared = List<AppNotification>.from(_visible);
    final clearedKeys = {for (final n in cleared) _snoozeKey(n)};
    clearedKeys.forEach(_foldedTrayKeys.remove);

    // Add the snapshot to history in the database
    await _archiveNotifications(cleared);

    // Delete only the snapshot rows, never the whole table
    for (final n in cleared) {
      await _deleteRow(n);
    }

    // Clear all notifications from the system tray
    await _notificationService.clearAllNotifications();
    if (_disposed) return cleared;

    // Remove only the snapshot items from the in-memory list
    _notifications.removeWhere((n) => clearedKeys.contains(_snoozeKey(n)));
    _updatePersistentSummaryNotification();
    notifyListeners();
    return cleared;
  }

  // Get list of excluded app package names
  Future<Set<String>> getExcludedApps() async {
    return await _notificationService.getExcludedApps();
  }

  // Check if an app is excluded
  Future<bool> isAppExcluded(String packageName) async {
    return await _notificationService.isAppExcluded(packageName);
  }

  // Exclude an app from notification capture.
  // Returns the list of removed notifications so the caller can offer undo.
  Future<List<AppNotification>> excludeApp(String packageName) async {
    await _notificationService.excludeApp(packageName);

    debugPrint(
      'NotificationProvider: Excluding app $packageName, removing existing notifications...',
    );

    // Remove existing notifications for this app from the active list
    final removed =
        _notifications.where((n) => n.packageName == packageName).toList();
    _notifications.removeWhere((n) => n.packageName == packageName);

    // Archive to history and clean up from DB / system tray
    await _archiveNotifications(removed);
    for (final notification in removed) {
      await _removeFromTray(notification);
      await _deleteRow(notification);
    }
    _dropSnoozes(removed);

    _updatePersistentSummaryNotification();
    notifyListeners();

    debugPrint(
      'NotificationProvider: Removed ${removed.length} notifications for excluded app $packageName.',
    );
    return removed;
  }

  // Include a previously excluded app
  Future<void> includeApp(String packageName) async {
    await _notificationService.includeApp(packageName);
    notifyListeners();
  }

  Future<Set<String>> getExcludedChannelKeys() async {
    return await _notificationService.getExcludedChannelKeys();
  }

  Future<bool> isChannelExcluded(String packageName, String channelId) async {
    return await _notificationService.isChannelExcluded(packageName, channelId);
  }

  Future<void> setChannelEnabled({
    required String packageName,
    required String channelId,
    required bool enabled,
  }) async {
    if (enabled) {
      await _notificationService.includeChannel(packageName, channelId);
    } else {
      await _notificationService.excludeChannel(packageName, channelId);
      await clearChannelNotifications(
        packageName: packageName,
        channelId: channelId,
      );
    }
    notifyListeners();
  }

  // Add pagination support
  Future<List<AppNotification>> getPaginatedNotifications(
    int page,
    int pageSize,
  ) async {
    // final allNotifications = await _notificationService.getNotifications(); // Remove this line
    // Use the database to get paginated notifications instead
    final newNotifications = await _store.getPaginatedNotifications(
      page * pageSize, // Offset
      pageSize, // Limit
    );
    return newNotifications
        .map(_fromDbNotification)
        .toList(); // Map DB results to AppNotification
  }

  // Clear notifications for a specific app, returns the cleared list for undo
  Future<List<AppNotification>> clearAppNotifications(
    String packageName,
  ) async {
    debugPrint(
      'NotificationProvider: Clearing notifications for app: $packageName...',
    );
    // Find all notifications for this app
    final appNotifications =
        _notifications.where((n) => n.packageName == packageName).toList();

    // Remove from in-memory list first to avoid intermediate rebuilds
    // while the dismissed Dismissible is still in the tree.
    _notifications.removeWhere((n) => n.packageName == packageName);
    _updatePersistentSummaryNotification();
    notifyListeners();

    // Archive to history and clean up system tray / DB
    await _archiveNotifications(appNotifications);
    for (final notification in appNotifications) {
      await _removeFromTray(notification);
      await _deleteRow(notification);
    }
    _dropSnoozes(appNotifications);

    return appNotifications;
  }

  /// Queued with the other changes, so a post that arrives meanwhile is
  /// handled before or after it, never in between.
  Future<void> clearChannelNotifications({
    required String packageName,
    required String channelId,
  }) => _serial(() => _clearChannelNow(packageName, channelId));

  Future<void> _clearChannelNow(String packageName, String channelId) async {
    final channelNotifications =
        _notifications
            .where(
              (n) => n.packageName == packageName && n.channelId == channelId,
            )
            .toList();
    // Only these rows go from memory: others may arrive during the awaits.
    final clearedKeys = {for (final n in channelNotifications) _snoozeKey(n)};

    await _archiveNotifications(channelNotifications);
    for (final notification in channelNotifications) {
      await _removeFromTray(notification);
      await _deleteRow(notification);
    }

    _notifications.removeWhere((n) => clearedKeys.contains(_snoozeKey(n)));
    _dropSnoozes(channelNotifications);
    _updatePersistentSummaryNotification();
    notifyListeners();
  }

  /// Dismisses one notification. Pass [rowId] (from [AppNotification.rowId])
  /// to name the exact row; without it the newest row with this id (and
  /// package) is taken, which is the live one when an app reused an id.
  Future<void> removeNotification(
    String id, {
    String? packageName,
    int? rowId,
  }) => _serial(() => _removeNow(id, packageName, rowId: rowId));

  Future<void> _removeNow(
    String id,
    String? packageName, {
    int? rowId,
    bool batch = false,
  }) async {
    debugPrint('NotificationProvider: Removing notification with id: $id...');
    try {
      // Without a row id the newest match is taken: the live message when an
      // app reused an id.
      var index = -1;
      for (var i = 0; i < _notifications.length; i++) {
        final n = _notifications[i];
        if (n.id != id ||
            (packageName != null && n.packageName != packageName) ||
            (rowId != null && n.rowId != rowId)) {
          continue;
        }
        if (index == -1 ||
            n.timestamp.isAfter(_notifications[index].timestamp)) {
          index = i;
        }
      }
      if (index == -1) {
        debugPrint(
          'NotificationProvider: Notification $id not found, skipping removal.',
        );
        return;
      }
      final notification = _notifications[index];

      // Persist to history DB and update in-memory history directly — avoids
      // a full DB reload (loadHistory) for every single notification removal.
      await _store.insertHistory(_toDbHistory(notification));
      // The store keeps one row per message; so does the list.
      final archivedKey = MessageKey.of(notification).dedupeKey;
      _notificationHistory.removeWhere(
        (n) => MessageKey.of(n).dedupeKey == archivedKey,
      );
      _notificationHistory.insert(0, notification);

      await _removeFromTray(notification);

      // Remove from active notifications (by identity: the list may have changed
      // during the awaits above, so the earlier index can point at another item).
      _notifications.removeWhere((n) => _sameRow(n, notification));
      _removeSnooze(notification);
      if (_heldUntil.remove(_snoozeKey(notification)) != null) _saveHeld();
      // _removeFromTray above already dropped the row's folded tray keys.
      debugPrint(
        'NotificationProvider: Deleting notification $id from active database...',
      );
      await _deleteRow(notification);
      debugPrint(
        'NotificationProvider: Notification $id deleted from active database.',
      );
      if (!batch) {
        _updatePersistentSummaryNotification();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('NotificationProvider: Error removing notification $id: $e');
    }
  }

  /// Dismisses the notifications with these package + id pairs, the same way
  /// as swiping one away (history, tray, database, snooze). An app that reuses
  /// an id can have several rows with one pair; all of them go. To dismiss
  /// chosen rows only, use [dismissItems]. Returns those that were removed, for
  /// undo; unknown or already removed ones are skipped.
  Future<List<AppNotification>> dismissMany(List<(String, String)> refs) =>
      _serial(() {
        final wanted = refs.toSet();
        return _dismissRows(
          _notifications
              .where((n) => wanted.contains((n.packageName, n.id)))
              .toList(),
        );
      });

  /// Like [dismissMany], for exactly these rows (matched by row id).
  Future<List<AppNotification>> dismissItems(List<AppNotification> items) =>
      _serial(
        () => _dismissRows([
          for (final n in _notifications)
            if (items.any((m) => _sameRow(m, n))) n,
        ]),
      );

  Future<List<AppNotification>> _dismissRows(
    List<AppNotification> targets,
  ) async {
    final removed = <AppNotification>[];
    for (final n in targets) {
      await _removeNow(n.id, n.packageName, rowId: n.rowId, batch: true);
      final gone = !_notifications.any((m) => _sameRow(m, n));
      if (gone) removed.add(n);
    }
    if (removed.isNotEmpty && !_disposed) {
      _updatePersistentSummaryNotification();
      notifyListeners();
    }
    return removed;
  }

  Map<String, List<AppNotification>> getNotificationsByApp({
    int page = 0,
    // The home screens show every saved notification, so the default is all of them.
    int pageSize = 1 << 30,
  }) {
    final groupedNotifications = <String, List<AppNotification>>{};
    final startIndex = page * pageSize;

    final paginatedNotifications = _visible
        .where((n) => !n.isRemoved)
        .skip(startIndex)
        .take(pageSize);

    for (final notification in paginatedNotifications) {
      groupedNotifications
          .putIfAbsent(notification.packageName, () => [])
          .add(notification);
    }

    groupedNotifications.forEach((key, list) {
      list.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    });

    return groupedNotifications;
  }

  Map<String, List<AppNotification>> getNotificationsByChannel(
    List<AppNotification> notifications,
  ) {
    final groupedNotifications = <String, List<AppNotification>>{};

    for (final notification in notifications) {
      final channelKey = notification.channelId ?? '__uncategorized__';
      groupedNotifications.putIfAbsent(channelKey, () => []).add(notification);
    }

    groupedNotifications.forEach((key, list) {
      list.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    });

    return groupedNotifications;
  }

  List<NotificationChannelInfo> getKnownNotificationChannels() {
    final channels = <String, NotificationChannelInfo>{};

    void collect(AppNotification notification) {
      final channelId = notification.channelId;
      if (channelId == null || channelId.isEmpty) {
        return;
      }

      final storageKey = '${notification.packageName}|$channelId';
      final existing = channels[storageKey];
      channels[storageKey] = NotificationChannelInfo(
        packageName: notification.packageName,
        appName: notification.appName,
        channelId: channelId,
        channelName: _displayChannelName(notification),
        notificationCount: (existing?.notificationCount ?? 0) + 1,
        iconData: existing?.iconData ?? notification.iconData,
      );
    }

    for (final notification in _notifications) {
      collect(notification);
    }
    for (final notification in _notificationHistory) {
      collect(notification);
    }

    final result =
        channels.values.toList()..sort((a, b) {
          final appCompare = a.appName.toLowerCase().compareTo(
            b.appName.toLowerCase(),
          );
          if (appCompare != 0) {
            return appCompare;
          }
          return a.channelName.toLowerCase().compareTo(
            b.channelName.toLowerCase(),
          );
        });
    return result;
  }

  void setLoadingMore(bool value) {
    _isLoadingMore = value;
    notifyListeners();
  }

  void setHasMoreData(bool value) {
    _hasMoreData = value;
    notifyListeners();
  }

  // Add load more notifications method
  Future<bool> loadMoreNotifications() async {
    if (_isLoadingMore || !_hasMoreData) return false;

    _isLoadingMore = true;
    notifyListeners();

    final pageSize = 20;
    try {
      final newNotifications = await _store.getPaginatedNotifications(
        _paginationOffset,
        pageSize,
      );
      _paginationOffset += newNotifications.length;

      final exclusionSets = await Future.wait<Set<String>>([
        _notificationService.getExcludedApps(),
        _notificationService.getExcludedChannelKeys(),
      ]);
      final excludedApps = exclusionSets[0];
      final excludedChannels = exclusionSets[1];
      final filtered =
          newNotifications
              .map(_fromDbNotification)
              .where(
                (n) =>
                    _isNotificationAllowed(n, excludedApps, excludedChannels),
              )
              .toList();
      _notifications.addAll(filtered);

      _hasMoreData =
          newNotifications.length ==
          pageSize; // Assume more data if we got a full page
      return _hasMoreData;
    } finally {
      _isLoadingMore = false;
      notifyListeners();
    }
  }

  // Send a test notification
  Future<void> sendTestNotification({
    String title = 'Test Notification',
    String body = 'This is a test notification',
  }) async {
    debugPrint('NotificationProvider: Sending test notification...');
    try {
      await _setUserPaused(false);
      await _notificationService.startListening();
      await _notificationService.sendTestNotification(title: title, body: body);
      debugPrint('NotificationProvider: Test notification sent successfully.');
    } catch (e) {
      debugPrint('NotificationProvider: Error sending test notification: $e');
      rethrow;
    }
  }

  // Launch the app that created the notification
  Future<bool> launchApp(String packageName) async {
    return await _notificationService.launchApp(packageName);
  }

  Future<bool> openAppInfo(String packageName) async {
    return await _notificationService.openAppInfo(packageName);
  }

  bool _isNotificationAllowed(
    AppNotification notification,
    Set<String> excludedApps,
    Set<String> excludedChannels,
  ) {
    // This app's own packages are always in the excluded apps, but the only own
    // notification that is ever saved is the test one, so it must stay listed.
    if (excludedApps.contains(notification.packageName) &&
        !NotificationService.ownPackages.contains(notification.packageName)) {
      return false;
    }
    final channelId = notification.channelId;
    if (channelId == null) {
      return true;
    }
    return !excludedChannels.contains(
      _notificationService.excludedChannelKey(
        notification.packageName,
        channelId,
      ),
    );
  }

  Future<bool> openAppNotificationSettings(String packageName) async {
    return await _notificationService.openAppNotificationSettings(packageName);
  }

  Future<bool> openChannelNotificationSettings({
    required String packageName,
    required String channelId,
  }) async {
    return await _notificationService.openChannelNotificationSettings(
      packageName: packageName,
      channelId: channelId,
    );
  }

  // Execute the original notification action
  Future<bool> executeNotificationAction(String? key) async {
    return await _notificationService.executeNotificationAction(key);
  }

  // Add to notification history
  //
  // The list in memory is updated in place (newest first, one entry per
  // message, like the store). Pass [reloadHistory] only to force a full read.
  Future<void> addToHistory(
    AppNotification notification, {
    bool reloadHistory = false,
  }) async {
    debugPrint(
      'NotificationProvider: Adding notification \\${notification.id} to history database...',
    );
    await _store.insertHistory(_toDbHistory(notification));
    debugPrint(
      'NotificationProvider: Notification \\${notification.id} added to history database.',
    );
    if (_disposed) return;
    if (reloadHistory) {
      await loadHistory();
    } else {
      _recordArchived(notification);
      notifyListeners();
      await _loadHistoryIfStale();
    }
  }

  /// Puts [notification] at the top of the in-memory history. It was archived
  /// just now, so it is inside any retention window. A copy of the same message
  /// (see [MessageKey]) is replaced, and keeps its bookmark, as the store does.
  void _recordArchived(AppNotification notification) {
    final key = MessageKey.of(notification).dedupeKey;
    var saved = notification.saved;
    _notificationHistory.removeWhere((n) {
      if (MessageKey.of(n).dedupeKey != key) return false;
      saved = saved || n.saved;
      return true;
    });
    _notificationHistory.insert(
      0,
      saved == notification.saved
          ? notification
          : notification.copyWith(saved: saved),
    );
  }

  // Restore a notification from history (undo)
  Future<void> restoreNotification(AppNotification notification) =>
      _serial(() => _restoreOneNow(notification));

  Future<void> _restoreOneNow(AppNotification notification) async {
    debugPrint(
      'NotificationProvider: Restoring notification ${notification.id} from history...',
    );
    await _store.restoreFromHistory([_restoredRow(notification)]);
    debugPrint(
      'NotificationProvider: Notification ${notification.id} deleted from history database.',
    );
    await loadNotifications();
    await loadHistory();
    debugPrint(
      'NotificationProvider: Notification ${notification.id} restored and lists reloaded.',
    );
  }

  /// The active row an undo brings back. It gets a row id of its own, so it
  /// never replaces a newer message under the same package and id, and no tray
  /// key: it is not in the tray any more, so its app cannot update or remove
  /// it, and its old key (which a newer post may be using) must not be used to
  /// cancel or open that other notification. See [_liveIndex].
  NotificationsCompanion _restoredRow(AppNotification n) =>
      _toDbNotification(n.copyWith(rowId: _newRowId(), clearKey: true));

  // Restore multiple notifications from history (bulk undo)
  Future<void> restoreNotifications(List<AppNotification> notifications) =>
      _serial(() => _restoreManyNow(notifications));

  Future<void> _restoreManyNow(List<AppNotification> notifications) async {
    debugPrint(
      'NotificationProvider: Restoring ${notifications.length} notifications from history...',
    );
    await _store.restoreFromHistory(notifications.map(_restoredRow).toList());
    await loadNotifications();
    await loadHistory();
    debugPrint(
      'NotificationProvider: ${notifications.length} notifications restored and lists reloaded.',
    );
  }

  /// Bookmarked messages from the active list and history, newest first. An
  /// app that reuses an id can have several messages; each is listed on its own.
  List<AppNotification> get savedNotifications {
    final seen = <String>{};
    final result = <AppNotification>[];
    for (final n in [..._notifications, ..._notificationHistory]) {
      if (n.saved && seen.add(MessageKey.of(n).dedupeKey)) result.add(n);
    }
    result.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return result;
  }

  /// Everything stored: active (including snoozed) and history, one entry per
  /// message (see [ExportService.merge]), newest first. Used for export.
  List<AppNotification> get exportableNotifications =>
      ExportService.merge(_notifications, _notificationHistory);

  /// The [MessageKey.dedupeKey]s of the messages in the active list (snoozed
  /// and held ones included). A backup records `state: active` for these.
  Set<String> get activeMessageKeys => {
    for (final n in _notifications) MessageKey.of(n).dedupeKey,
  };

  /// Adds what [contents] holds to this phone, in one queued step so it cannot
  /// interleave with captures. Nothing existing is deleted or overwritten:
  /// notifications go to history, skipped when the same message (package, id,
  /// title, body and time) is already stored, active or history; a different
  /// message under the same package + id is added as well, with its own id
  /// unchanged; a bookmark in the file is kept by switching
  /// `saved` on for the stored copy. Rules are added unless an identical rule
  /// exists or the rule limit is full. Per-app history settings in the file are
  /// added for apps without one here, before anything else is written; local
  /// settings win and an unreadable stored value is left alone. Throws when the database cannot be read,
  /// before anything is written.
  Future<BackupImportResult> importBackup(BackupContents contents) =>
      _serial(() => _importBackupNow(contents));

  Future<BackupImportResult> _importBackupNow(BackupContents contents) async {
    // One message is its package, id, title, text and time (whole seconds:
    // the database keeps seconds, a live row ms). The same message is never
    // added twice, so importing a file again adds nothing. Another message
    // under the same package and id is a different message and is added with
    // its own id unchanged.
    final stored = <String, List<AppNotification>>{};
    for (final n in await _store.getAllNotifications()) {
      final m = _fromDbNotification(n);
      (stored[MessageKey.of(m).dedupeKey] ??= []).add(m);
    }
    for (final n in await _store.getAllHistory()) {
      final m = _fromDbNotificationHistory(n);
      (stored[MessageKey.of(m).dedupeKey] ??= []).add(m);
    }

    final fresh = <AppNotification>[];
    final toBookmark = <AppNotification>[];
    var alreadyPresent = 0;
    for (final n in contents.notifications) {
      final key = MessageKey.of(n).dedupeKey;
      final existing = stored[key];
      if (existing == null) {
        stored[key] = [n];
        fresh.add(n);
      } else {
        alreadyPresent++;
        if (n.saved && !existing.any((m) => m.saved)) {
          toBookmark.add(existing.first);
        }
      }
    }

    // Before any row is inserted or any cleanup runs, so imported history of an
    // app the user keeps forever is never cleaned by the default retention.
    var retentionApplied = 0;
    var retentionUnreadable = false;
    if (contents.retention.isNotEmpty) {
      final merged = await _mergeRetention(contents.retention);
      retentionApplied = merged.applied;
      retentionUnreadable = merged.unreadable;
    }

    final now = DateTime.now();
    final rows = [
      for (final n in fresh)
        // Icons are never read from a backup; archivedAt starts the history
        // retention from the import time.
        _toDbHistory(n).copyWith(archivedAt: Value(now)),
    ];
    final store = _store;
    var added = 0;
    if (store is HistoryImporter) {
      added = await (store as HistoryImporter).importHistory(rows);
    } else {
      for (final row in rows) {
        await _store.insertHistory(row);
        added++;
      }
    }
    var bookmarks = 0;
    for (final n in toBookmark) {
      try {
        await _setStoredSaved(n, true);
        bookmarks++;
      } catch (e) {
        debugPrint('NotificationProvider: Failed to bookmark ${n.id}: $e');
      }
    }

    var rulesAdded = 0;
    var rulesPresent = 0;
    var rulesSkipped = contents.skippedRules;
    if (contents.rules.isNotEmpty) {
      await _ruleQueue(() async {
        final known = {for (final r in _rules) BackupService.ruleKey(r)};
        final ids = {for (final r in _rules) r.id};
        final newRules = <StoredRule>[];
        var next = DateTime.now().microsecondsSinceEpoch;
        for (final r in contents.rules) {
          if (!known.add(BackupService.ruleKey(r))) {
            rulesPresent++;
          } else if (_rules.length + newRules.length >= RuleStore.maxRules) {
            rulesSkipped++;
          } else {
            // Ids from another phone may clash with ours: always mint a new one.
            while (!ids.add('${++next}')) {}
            newRules.add(
              StoredRule(id: '$next', rule: r.rule, enabled: r.enabled),
            );
          }
        }
        if (newRules.isNotEmpty) {
          final updated = [...newRules.reversed, ..._rules];
          await _commitRules(updated);
          rulesAdded = newRules.length;
        }
      });
    }

    await loadNotifications();
    await loadHistory();
    return BackupImportResult(
      imported: added,
      alreadyPresent: alreadyPresent + (fresh.length - added),
      skipped: contents.skippedNotifications + contents.duplicatesInFile,
      bookmarksRestored: bookmarks,
      rulesImported: rulesAdded,
      rulesAlreadyPresent: rulesPresent,
      rulesSkipped: rulesSkipped,
      retentionApplied: retentionApplied,
      retentionUnreadable: retentionUnreadable,
    );
  }

  /// True when any message with this package and id is bookmarked. An app can
  /// reuse an id; to ask about one message use [isMessageSaved].
  bool isSaved(String packageName, String id) =>
      savedNotifications.any((n) => n.packageName == packageName && n.id == id);

  /// True when this message (see [MessageKey]) is bookmarked.
  bool isMessageSaved(AppNotification n) {
    final key = MessageKey.of(n).dedupeKey;
    return savedNotifications.any((m) => MessageKey.of(m).dedupeKey == key);
  }

  /// Saves or unsaves the message with this package and id: the active one if
  /// there is one, else the newest in history. Identity is package + id, never
  /// id alone. When an app reuses an id, use [toggleSavedMessage].
  Future<void> toggleSaved(String packageName, String id) => _serial(() {
    final target = _byPackageAndId(packageName, id);
    return target == null ? Future<void>.value() : _toggleSavedNow(target);
  });

  /// Saves or unsaves exactly this message, wherever it lives (active list or
  /// history). Another message under the same package and id is not changed.
  Future<void> toggleSavedMessage(AppNotification message) =>
      _serial(() => _toggleSavedNow(message));

  AppNotification? _byPackageAndId(String packageName, String id) {
    for (final n in [..._notifications, ..._notificationHistory]) {
      if (n.packageName == packageName && n.id == id) return n;
    }
    return null;
  }

  Future<void> _toggleSavedNow(AppNotification message) async {
    final key = MessageKey.of(message).dedupeKey;
    bool matches(AppNotification n) => MessageKey.of(n).dedupeKey == key;
    final current = [..._notifications, ..._notificationHistory].where(matches);
    if (current.isEmpty) return;
    final saved = !current.any((n) => n.saved);
    try {
      await _setStoredSaved(current.first, saved);
    } catch (e) {
      debugPrint('NotificationProvider: Failed to save ${message.id}: $e');
      return;
    }
    AppNotification mark(AppNotification n) =>
        matches(n) ? n.copyWith(saved: saved) : n;
    _notifications = _notifications.map(mark).toList();
    _notificationHistory = _notificationHistory.map(mark).toList();
    notifyListeners();
  }

  /// Writes the saved flag for one message. Stores without [MessageStore]
  /// only know package + id.
  Future<void> _setStoredSaved(AppNotification n, bool saved) {
    final store = _store;
    if (store is MessageStore) {
      return (store as MessageStore).setMessageSaved(MessageKey.of(n), saved);
    }
    return _store.setSaved(n.packageName, n.id, saved);
  }

  /// Saves or unsaves the messages with these package + id pairs: for each, the
  /// active one if there is one, else the newest in history. Returns how many
  /// were changed. When an app reuses an id, use [setSavedItems] to name the
  /// messages.
  Future<int> setSavedMany(List<(String, String)> refs, bool saved) => _serial(
    () => _setSavedNow([
      for (final ref in refs.toSet())
        if (_byPackageAndId(ref.$1, ref.$2) case final n?) n,
    ], saved),
  );

  /// Saves or unsaves exactly these messages (see [MessageKey]). Returns how
  /// many were changed.
  Future<int> setSavedItems(List<AppNotification> items, bool saved) =>
      _serial(() => _setSavedNow(items, saved));

  Future<int> _setSavedNow(List<AppNotification> targets, bool saved) async {
    final done = <String>{};
    for (final n in targets) {
      if (n.saved == saved) continue;
      final key = MessageKey.of(n).dedupeKey;
      if (done.contains(key)) continue;
      try {
        await _setStoredSaved(n, saved);
        done.add(key);
      } catch (e) {
        debugPrint('NotificationProvider: Failed to save ${n.id}: $e');
      }
    }
    if (done.isEmpty) return 0;
    AppNotification mark(AppNotification n) =>
        done.contains(MessageKey.of(n).dedupeKey)
            ? n.copyWith(saved: saved)
            : n;
    _notifications = _notifications.map(mark).toList();
    _notificationHistory = _notificationHistory.map(mark).toList();
    notifyListeners();
    return done.length;
  }

  // Helper to convert DB row to AppNotification
  AppNotification _fromDbNotification(Notification n) => AppNotification(
    id: n.id,
    packageName: n.packageName,
    appName: n.appName,
    title: n.title,
    body: n.body,
    timestamp: n.timestamp,
    iconData: n.iconData,
    isRemoved: n.isRemoved,
    key: n.key,
    hasContentIntent: n.hasContentIntent,
    channelId: n.channelId,
    channelName: n.channelName,
    saved: n.saved,
    rowId: n.rowId,
  );
  AppNotification _fromDbNotificationHistory(NotificationHistoryData n) =>
      AppNotification(
        id: n.id,
        packageName: n.packageName,
        appName: n.appName,
        title: n.title,
        body: n.body,
        timestamp: n.timestamp,
        iconData: n.iconData,
        isRemoved: n.isRemoved,
        key: n.key,
        hasContentIntent: n.hasContentIntent,
        channelId: n.channelId,
        channelName: n.channelName,
        saved: n.saved,
      );

  // Helper to convert AppNotification to NotificationsCompanion
  NotificationsCompanion _toDbNotification(AppNotification notification) {
    final rowId = notification.rowId;
    return NotificationsCompanion(
      rowId: rowId == null ? const Value.absent() : Value(rowId),
      id: Value(notification.id),
      packageName: Value(notification.packageName),
      appName: Value(notification.appName),
      title: Value(notification.title),
      body: Value(notification.body),
      timestamp: Value(notification.timestamp),
      iconData: Value(notification.iconData),
      isRemoved: Value(notification.isRemoved),
      key: Value(notification.key),
      hasContentIntent: Value(notification.hasContentIntent),
      channelId: Value(notification.channelId),
      channelName: Value(notification.channelName),
      saved: _savedValue(notification),
    );
  }

  // Absent when false: an upsert of a fresh copy of the same notification must
  // not clear a bookmark that is already stored.
  Value<bool> _savedValue(AppNotification n) =>
      n.saved ? const Value(true) : const Value.absent();

  // Helper to convert AppNotification to NotificationHistoryCompanion
  NotificationHistoryCompanion _toDbHistory(AppNotification notification) {
    final rowId = notification.rowId;
    return NotificationHistoryCompanion(
      // The active row this archives; the store changes that row's state.
      rowId: rowId == null ? const Value.absent() : Value(rowId),
      id: Value(notification.id),
      packageName: Value(notification.packageName),
      appName: Value(notification.appName),
      title: Value(notification.title),
      body: Value(notification.body),
      timestamp: Value(notification.timestamp),
      iconData: Value(notification.iconData),
      isRemoved: Value(notification.isRemoved),
      key: Value(notification.key),
      hasContentIntent: Value(notification.hasContentIntent),
      channelId: Value(notification.channelId),
      channelName: Value(notification.channelName),
      saved: _savedValue(notification),
      archivedAt: Value(DateTime.now()),
    );
  }

  String displayChannelName(AppNotification notification) {
    return _displayChannelName(notification);
  }

  String _displayChannelName(AppNotification notification) {
    final name = notification.channelName?.trim();
    if (name != null && name.isNotEmpty) {
      return name;
    }

    final id = notification.channelId?.trim();
    if (id != null && id.isNotEmpty) {
      return _prettifyChannelId(id);
    }

    return 'Uncategorized';
  }

  String _prettifyChannelId(String value) {
    final normalized =
        value
            .replaceAll(RegExp(r'[_\-.]+'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    if (normalized.isEmpty) {
      return value;
    }

    return normalized
        .split(' ')
        .map((part) {
          if (part.isEmpty) {
            return part;
          }
          if (part.length == 1) {
            return part.toUpperCase();
          }
          return '${part[0].toUpperCase()}${part.substring(1)}';
        })
        .join(' ');
  }

  void _updatePersistentSummaryNotification() {
    if (_disposed || !_enableSummaryNotificationUpdates) return;
    _updateHomeWidget();
    // Held items are left out, like in the home widget: the digest card in
    // the app is where they show until the window ends.
    final saved =
        _visible.where((n) => !n.isRemoved).toList()
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final packages = <String>[];
    for (final n in saved) {
      if (!packages.contains(n.packageName)) packages.add(n.packageName);
    }
    _notificationService.updateSummaryNotification(
      count: saved.length,
      packages: packages.take(8).toList(),
    );
  }

  void _setupLifecycleListener() {
    if (_disposed || _lifecycleListener != null) return;
    _lifecycleListener = AppLifecycleListener(
      onStateChange: _onAppLifecycleStateChange,
    );
  }

  void _onAppLifecycleStateChange(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // A timer may not have run while the app was in the background.
      _expireHeld();
      unawaited(_tracked(_recheckPermissionOnResume));
    }
  }

  Future<void> _recheckPermissionOnResume() async {
    final hasPermission = await _notificationService.isPermissionGranted();
    if (_disposed) return;
    if (hasPermission &&
        !_notificationService.isListening &&
        !await _isUserPaused()) {
      debugPrint(
        'NotificationProvider: Permission granted on resume, starting listener.',
      );
      await _notificationService.startListening();
      notifyListeners();
    } else if (!hasPermission && _notificationService.isListening) {
      debugPrint(
        'NotificationProvider: Permission revoked on resume, stopping listener.',
      );
      await _notificationService.stopListening();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (!_startupGate.isCompleted) _startupGate.complete();
    _lifecycleListener?.dispose();
    _notifyThrottle?.cancel();
    _snoozeTimer?.cancel();
    _holdTimer?.cancel();
    _widgetSync.dispose();
    _subscription?.cancel();
    _signalSubscription?.cancel();
    if (_ownsNotificationService) {
      _notificationService.dispose();
    }
    super.dispose();
  }

  Future<void> _archiveNotifications(
    List<AppNotification> notifications,
  ) async {
    for (final notification in notifications) {
      await _store.insertHistory(_toDbHistory(notification));
      if (_disposed) return;
      _recordArchived(notification);
    }
    notifyListeners();
    await _loadHistoryIfStale();
  }
}
