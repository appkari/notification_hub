import 'dart:async' show Completer, StreamSubscription, Timer, unawaited;

import 'package:flutter/foundation.dart'
    show ChangeNotifier, debugPrint, visibleForTesting;

import '../models/notification_model.dart'
    show AppNotification, NotificationChannelInfo, TrayNotification;
import '../services/notification_service.dart' show NotificationService;
import '../services/backup_service.dart'
    show BackupContents, BackupImportResult;
import '../services/backup_importer.dart' show BackupImporter;
import '../services/export_service.dart' show ExportService;
import '../services/icon_cache_service.dart' show IconCacheService;
import '../services/notification_store.dart'
    show DriftNotificationStore, MessageStore, NotificationStore;
import '../models/blocked_entry.dart' show BlockedEntry;
import '../models/message_key.dart' show MessageKey;
import '../models/rule_model.dart' show Rule;
import '../services/blocked_log_store.dart' show BlockedLogStore;
import '../services/rule_engine.dart' show StoredRule;
import '../services/deadline_ledger.dart' show DeadlineLedger;
import '../services/quiet_hours_controller.dart' show QuietHoursController;
import '../services/suggestions_controller.dart' show SuggestionsController;
import '../services/rule_store.dart' show RuleStore;
import '../services/rules_controller.dart'
    show RulesController, StopBlockingResult;
import '../services/inbox_mutations.dart' show InboxMutations;
import '../services/home_widget_sync.dart' show HomeWidgetSync;
import '../services/summary_sync.dart' show SummarySync;
import '../utils/quiet_hours.dart' show DigestSummary, QuietHoursConfig;
import '../services/retention_controller.dart' show RetentionController;
import '../services/saved_messages.dart' show SavedMessages;
import '../services/shade_snoozes.dart' show ShadeSnoozes;
import '../services/snooze_reminders.dart' show SnoozeReminder, SnoozeReminders;
import '../services/notification_mapper.dart'
    show
        fromDbNotification,
        fromDbNotificationHistory,
        toDbHistory,
        toDbNotification;
import '../services/notification_queries.dart'
    show
        isNotificationAllowed,
        knownNotificationChannels,
        notificationsByApp,
        notificationsByChannel;
import '../services/notification_queries.dart'
    as queries
    show displayChannelName;
import '../services/inbox_loader.dart' show InboxLoader;
import '../services/capture_control.dart' show CaptureControl;
import '../services/native_queue_drain.dart' show NativeQueueDrain;
import '../services/startup_controller.dart' show StartupController;
import '../services/inbox_ingest.dart' show InboxIngest, RestoreResult;
import '../services/persisted_flag.dart' show PersistedFlag;
import '../services/app_lifecycle_watcher.dart' show AppLifecycleWatcher;
import '../services/exclusion_control.dart' show ExclusionControl;
import '../services/app_actions.dart' show AppActions;
import '../services/row_identity.dart' show RowIdentity;
import '../services/work_queue.dart' show WorkQueue;

import '../services/rule_suggestions.dart' show RuleSuggestion;
import '../services/suggestion_store.dart' show SuggestionStore;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

export '../services/inbox_ingest.dart' show RestoreResult;
export '../services/rules_controller.dart' show StopBlockingResult;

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
       _notificationService = notificationService ?? NotificationService(),
       _ownsNotificationService = notificationService == null,
       _iconCacheService = iconCacheService ?? IconCacheService(),
       _store = store ?? DriftNotificationStore(),
       _ruleStore = ruleStore ?? RuleStore(),
       _blockedLog = blockedLog ?? BlockedLogStore(),
       _suggestionStore = suggestionStore ?? SuggestionStore() {
    _summarySync = SummarySync(
      widgetSync: widgetSync ?? HomeWidgetSync(),
      visible: () => _visible,
      updateSummaryNotification:
          ({required count, required packages}) => _notificationService
              .updateSummaryNotification(count: count, packages: packages),
      isDisposed: () => _disposed,
      summaryNotificationEnabled: enableSummaryNotificationUpdates,
    );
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
  late final RulesController _rulesController = RulesController(
    ruleStore: _ruleStore,
    blockedLog: _blockedLog,
    clock: _clock,
    onChanged: notifyListeners,
    track: _tracked,
    mirror: (rules) => _notificationService.syncIgnoreRulesToNative(rules),
    markStale: () => unawaited(_notificationService.markIgnoreRulesPending()),
  );

  /// The live rule list (owned by [_rulesController]).
  List<StoredRule> get _rules => _rulesController.rules;

  /// Time source for quiet hours. Replaced in tests.
  final DateTime Function() _clock;

  /// Quiet hours, low priority apps and the digest.
  late final QuietHoursController _quietHours = QuietHoursController(
    ledger: _ledger,
    rules: () => _rules,
    onChanged: notifyListeners,
    onReleased: _updatePersistentSummaryNotification,
  );

  QuietHoursConfig get _quiet => _quietHours.config;
  Set<String> get _lowPriorityApps => _quietHours.lowPriorityApps;

  /// Snooze and quiet-hours hold deadlines: the maps, their timers and how
  /// they are saved. Holds are notifications held by quiet hours; held items
  /// stay in [_notifications] (and in the database), they are only left out of
  /// the main list until the window ends.
  late final DeadlineLedger _ledger = DeadlineLedger(
    store: _store,
    clock: _clock,
    wallClock: DateTime.now,
    notifications: () => _notifications,
    keyOf: _rows.snoozeKey,
    quietHasWindow: () => _quiet.hasWindow,
    isDisposed: () => _disposed,
    track: _tracked,
    onExpired: () {
      _updatePersistentSummaryNotification();
      _scheduleNotifyListeners();
    },
    onSnoozeRemoved: (key) => _reminders.cancelRunning(key, DateTime.now()),
    onSnoozeMoved: (oldKey, newKey) => _reminders.move(oldKey, newKey),
  );

  /// The snoozes the user made, for the reminder and the Snoozed tab.
  late final SnoozeReminders _reminders = SnoozeReminders(
    schedule:
        (r) => _notificationService.scheduleSnoozeReminder(
          r.rowId,
          r.until,
          r.appName,
        ),
    cancel: _notificationService.cancelSnoozeReminder,
    track: _tracked,
  );

  /// Notifications hidden by a snooze (the user's or a rule's), soonest first.
  List<AppNotification> get snoozedNotifications {
    final now = DateTime.now();
    final snoozed = [
      for (final n in _notifications)
        if (snoozedUntil(n)?.isAfter(now) ?? false) n,
    ];
    return snoozed
      ..sort((a, b) => snoozedUntil(a)!.compareTo(snoozedUntil(b)!));
  }

  DateTime? snoozedUntil(AppNotification n) {
    final ms = _ledger.snoozeDeadline(_rows.snoozeKey(n));
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// The user's snoozes that are over, the latest first.
  List<(AppNotification, SnoozeReminder)> get endedSnoozes {
    final now = DateTime.now();
    final byRow = {
      for (final n in [..._notificationHistory, ..._notifications])
        if (n.rowId != null) n.rowId!: n,
    };
    final ended = [
      for (final r in _reminders.all)
        if (r.ended(now) && byRow[r.rowId] != null) (byRow[r.rowId]!, r),
    ];
    return ended..sort((a, b) => b.$2.until.compareTo(a.$2.until));
  }

  int get unreadSnoozeCount => endedSnoozes.where((e) => !e.$2.seen).length;

  /// Hides [n] until [until], then brings it back and reminds the user.
  Future<void> snooze(AppNotification n, DateTime until) => _serial(() async {
    final rowId = n.rowId;
    if (rowId == null) return;
    final key = _rows.snoozeKey(n);
    await _reminders.add(
      SnoozeReminder(key: key, rowId: rowId, appName: n.appName, until: until),
    );
    _ledger.setSnooze(key, until.millisecondsSinceEpoch);
    await _hideFromShade(n, key, until);
    _updatePersistentSummaryNotification();
    notifyListeners();
  });

  /// The tray key of [n] and of the earlier posts folded into its row.
  Set<String> _trayKeys(AppNotification n, String key) {
    final own = n.key;
    return {if (own != null) own, ...?_foldedTrayKeys[key]};
  }

  /// Takes [n], and the earlier posts folded into it, out of the shade. Android
  /// lets no app cancel an ongoing or foreground-service notification, so ask it
  /// to snooze the ones that could not be removed.
  Future<void> _hideFromShade(
    AppNotification n,
    String key,
    DateTime until,
  ) async {
    final left = <String>[];
    for (final trayKey in _trayKeys(n, key)) {
      if (!await _notificationService.removeSavedFromSystemTray(trayKey)) {
        left.add(trayKey);
      }
    }
    await _snoozeInShade(n, left, until);
  }

  final ShadeSnoozes _shadeSnoozes = ShadeSnoozes();

  Future<void> _snoozeInShade(
    AppNotification n,
    List<String> trayKeys,
    DateTime until,
  ) async {
    final duration = until.difference(DateTime.now());
    if (trayKeys.isEmpty || duration <= Duration.zero) return;
    final accepted = await _notificationService.snoozeActive(
      trayKeys,
      duration: duration,
    );
    for (final trayKey in accepted) {
      await _shadeSnoozes.add(trayKey, n.title, n.body, until);
    }
  }

  /// Removes a stored post from the shade. One a snooze rule hides and Android
  /// will not let the app remove is snoozed there too.
  Future<void> _removeSavedOrSnooze(String? trayKey) async {
    if (await _notificationService.removeSavedFromSystemTray(trayKey)) return;
    for (final n in _notifications) {
      final until = snoozedUntil(n);
      if (n.key != trayKey || trayKey == null || until == null) continue;
      await _snoozeInShade(n, [trayKey], until);
      return;
    }
  }

  /// Asks Android to bring back what [_hideFromShade] had it snooze.
  Future<void> _returnToShade(AppNotification n) async {
    final keys = _trayKeys(n, _rows.snoozeKey(n));
    if (keys.isEmpty) return;
    final snoozed = (await _notificationService.getTraySnapshot()).snoozed;
    for (final s in snoozed ?? const <TrayNotification>[]) {
      if (!keys.contains(s.key)) continue;
      await _shadeSnoozes.end(s.key);
      await _notificationService.unsnooze(s.key);
    }
  }

  Future<void> unsnooze(AppNotification n) => _serial(() async {
    _removeSnooze(n);
    await _returnToShade(n);
    _updatePersistentSummaryNotification();
    notifyListeners();
  });

  void markSnoozesSeen() {
    if (unreadSnoozeCount == 0) return;
    _reminders.markSeen(DateTime.now());
    notifyListeners();
  }

  void forgetEndedSnooze(SnoozeReminder r) {
    _reminders.remove(r.rowId);
    notifyListeners();
  }

  /// How close in time two posts must be to count as the same message.
  static const repeatWindow = Duration(seconds: 60);
  late final PersistedFlag _collapse = PersistedFlag(
    key: 'collapseRepeats',
    label: 'collapseRepeats',
    initial: true,
    onChanged: notifyListeners,
  );

  /// Whether the same message posted again under a new id, within
  /// [repeatWindow], is folded into the row already shown. On by default.
  bool get collapseRepeats => _collapse.value;

  /// Home widget and summary notification.
  late final SummarySync _summarySync;

  /// Opt-in: the home screen widget lists the latest items, not just the
  /// count. Off by default because the widget shows on the lock screen.
  bool get widgetShowItems => _summarySync.widgetShowItems;

  late final PersistedFlag _widgetItems = PersistedFlag(
    key: HomeWidgetSync.showItemsKey,
    label: 'widgetShowItems',
    initial: false,
    onChanged: notifyListeners,
    onStore: (value) => _summarySync.widgetShowItems = value,
  );

  Future<void> setWidgetShowItems(bool value) => _widgetItems.set(
    value,
    afterNotify: () {
      _updateHomeWidget();
      // Turning it off must not wait for the debounce: item text must
      // leave the widget's storage right away, even if the app is killed
      // a moment later.
      return value ? null : _summarySync.flushWidget();
    },
  );

  void _updateHomeWidget() => _summarySync.updateHomeWidget();

  /// Tray keys of earlier posts folded into a row, as "package|id" to keys.
  /// Kept in memory only: after a restart the old tray entries are not known.
  final Map<String, Set<String>> _foldedTrayKeys = {};
  List<AppNotification> _notifications = [];
  List<AppNotification> _notificationHistory = [];

  /// History retention settings and pruning.
  late final RetentionController _retention = RetentionController(
    store: _store,
  );

  /// Bookmarks: the saved flag in the store and on the in-memory lists.
  late final SavedMessages _saved = SavedMessages(
    store: _store,
    active: () => _notifications,
    history: () => _notificationHistory,
    replaceLists: (active, history) {
      _notifications = active;
      _notificationHistory = history;
    },
    onChanged: notifyListeners,
  );

  /// Removing, clearing, excluding, archiving and restoring messages.
  late final InboxMutations _mutations = InboxMutations(
    store: _store,
    isSnoozed: (n) => snoozedUntil(n)?.isAfter(DateTime.now()) ?? false,
    foldedTrayKeys: _foldedTrayKeys,
    active: () => _notifications,
    history: () => _notificationHistory,
    visible: () => _visible,
    keyOf: _rows.snoozeKey,
    sameRow: _rows.sameRow,
    toHistoryRow: toDbHistory,
    toActiveRow: toDbNotification,
    newRowId: _rows.newRowId,
    removeFromSystemTray: _notificationService.removeNotificationFromSystemTray,
    excludeAppInService: _notificationService.excludeApp,
    dropSnoozes: _dropSnoozes,
    removeSnooze: _removeSnooze,
    removeHold: _ledger.removeHold,
    updateSummary: _updatePersistentSummaryNotification,
    onChanged: notifyListeners,
    loadHistoryIfStale: _loadHistoryIfStale,
    loadNotifications: loadNotifications,
    loadHistory: loadHistory,
    isDisposed: () => _disposed,
  );

  /// Reading the active list and history from the database, and paging.
  late final InboxLoader _loader = InboxLoader(
    store: _store,
    retention: _retention,
    fromRow: fromDbNotification,
    fromHistoryRow: fromDbNotificationHistory,
    keyOf: _rows.snoozeKey,
    isAllowed: _isNotificationAllowed,
    excludedApps: () => _notificationService.getExcludedApps(),
    excludedChannels: () => _notificationService.getExcludedChannelKeys(),
    active: () => _notifications,
    replaceActive: (active) => _notifications = active,
    replaceHistory: (history) => _notificationHistory = history,
    noteRowId: _rows.noteRowId,
    adoptStored: (rows) {
      _ledger.adopt(rows);
      unawaited(_ledger.removeLegacyKeys());
    },
    isDisposed: () => _disposed,
    retryDelay: () => loadRetryDelay,
    onActiveLoaded: _updatePersistentSummaryNotification,
    onChanged: notifyListeners,
  );

  /// The live capture path: one event from the listener, the rules, folding,
  /// snooze, hold and the writes. Runs inside the serial queue.
  late final InboxIngest _ingest = InboxIngest(
    store: _store,
    ledger: _ledger,
    foldedTrayKeys: _foldedTrayKeys,
    liveIcons: _liveIcons,
    repeatWindow: repeatWindow,
    active: () => _notifications,
    rules: () => _rules,
    collapseRepeats: () => _collapse.value,
    quiet: () => _quiet,
    lowPriorityApps: () => _lowPriorityApps,
    keyOf: _rows.snoozeKey,
    sameRow: _rows.sameRow,
    keepsSnooze: (key) => _reminders.isRunning(key, DateTime.now()),
    toActiveRow: toDbNotification,
    newRowId: _rows.newRowId,
    awaitStartup:
        () => _startupGate.future.timeout(startupGateTimeout, onTimeout: () {}),
    cacheIcon:
        (packageName, iconData) =>
            _iconCacheService.cacheIcon(packageName, iconData),
    removeIfSourceAppRemoves:
        () => _notificationService.removeIfSourceAppRemoves,
    removeSystemTrayNotification:
        () => _notificationService.removeSystemTrayNotification,
    removeSavedFromSystemTray: _removeSavedOrSnooze,
    cameBackFromShade: (n) async {
      final trayKey = n.key;
      return trayKey != null &&
          await _shadeSnoozes.takeReturn(trayKey, n.title, n.body);
    },
    logBlocked: (n) => _rulesController.logBlockedByRule(n),
    deleteRow: _deleteRow,
    addToHistory: (n) => addToHistory(n),
    removeBlocked: (test) => _blockedLog.removeWhere(test),
    updateSummary: _updatePersistentSummaryNotification,
    scheduleNotify: _scheduleNotifyListeners,
    onChanged: notifyListeners,
    isDisposed: () => _disposed,
    clock: _clock,
  );
  bool _disposed = false;
  StreamSubscription<AppNotification>? _subscription;
  StreamSubscription<Map<String, String>>? _signalSubscription;

  // Events from the listener run one after another, in arrival order, so a
  // removal can never overtake the post it belongs to. They wait for the first
  // load so the load does not overwrite them.
  final WorkQueue _queue = WorkQueue();
  final Completer<void> _startupGate = Completer<void>();

  /// Wait before the single automatic retry of a failed database read.
  @visibleForTesting
  static Duration loadRetryDelay = const Duration(milliseconds: 300);

  /// How long queued events wait for the first load. A seam for tests.
  static Duration startupGateTimeout = const Duration(seconds: 20);

  /// How long to wait for replayed events before giving up on acknowledging.
  static Duration replayFlushTimeout = const Duration(seconds: 30);

  /// How long to wait before a queued event whose handling failed is tried
  /// again. A seam for tests.
  static Duration replayRetryDelay = const Duration(seconds: 30);

  // Throttle rapid notifyListeners() calls triggered by frequent updates
  // (e.g. ongoing progress notifications that arrive many times per second).
  Timer? _notifyThrottle;
  bool _hasPendingUiUpdate = false;
  static const _notifyDebounceDuration = Duration(milliseconds: 100);

  /// Expires holds and rechecks the permission when the app comes back.
  late final AppLifecycleWatcher _lifecycle = AppLifecycleWatcher(
    isDisposed: () => _disposed,
    onResumed: () {
      // A timer may not have run while the app was in the background.
      _ledger.expireHeld();
      _ledger.expireSnoozed();
      // A hand-over of the rules to the Android side that failed is tried again.
      _rulesController.retryMirror();
      unawaited(_tracked(_capture.recheckPermissionOnResume));
    },
  );

  // Getters
  List<AppNotification> get notifications => _visible;
  BlockedLogStore get blockedLog => _blockedLog;
  List<StoredRule> get rules => List.unmodifiable(_rules);
  List<AppNotification> get notificationHistory => _notificationHistory;
  bool get isListening => _notificationService.isListening;
  bool get isInitialized => _startup.isInitialized;
  NotificationService get notificationService => _notificationService;

  bool get isLoadingMore => _loader.isLoadingMore;
  bool get hasMoreData => _loader.hasMoreData;
  String? get initError => _startup.initError;

  /// Why the last database read failed (after one automatic retry), or null.
  String? get loadError => _loader.loadError;

  /// Why the last history read failed (after one retry), or null.
  String? get historyLoadError => _loader.historyLoadError;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  /// Forgets the snoozes of [items], saving once.
  void _dropSnoozes(Iterable<AppNotification> items) =>
      _ledger.dropKeys(items.map(_rows.snoozeKey));

  /// The keys of the held rows, for tests.
  @visibleForTesting
  Set<String> get heldKeysForTest => _ledger.heldKeys;

  /// The folded tray keys by row key, for tests.
  @visibleForTesting
  Map<String, Set<String>> get foldedTrayKeysForTest => {
    for (final e in _foldedTrayKeys.entries) e.key: {...e.value},
  };

  /// Forgets the snooze of [n]. Returns true when there was one.
  bool _removeSnooze(AppNotification n) =>
      _ledger.removeSnooze(_rows.snoozeKey(n));

  final RowIdentity<AppNotification> _rows = RowIdentity(
    packageOf: (n) => n.packageName,
    idOf: (n) => n.id,
    rowIdOf: (n) => n.rowId,
  );

  /// Deletes the stored row of [n]; other rows of its package and id stay.
  Future<void> _deleteRow(AppNotification n) => _mutations.deleteRow(n);

  /// The saved notifications, without the ones a snooze rule is hiding and
  /// the ones quiet hours are holding for the digest.
  List<AppNotification> get _visible => _ledger.visible();

  /// Quiet hours settings. Off until the user turns them on.
  QuietHoursConfig get quietHours => _quietHours.config;

  /// True when the saved quiet hours settings could not be read or were out
  /// of range. Quiet hours then stay off and nothing is held.
  bool get quietHoursUnreadable => _quietHours.unreadable;

  /// Apps the user marked low priority. Only these are held.
  Set<String> get lowPriorityApps =>
      Set.unmodifiable(_quietHours.lowPriorityApps);

  bool isLowPriority(String packageName) =>
      _quietHours.isLowPriority(packageName);

  /// Notifications held right now (newest first). They are still saved,
  /// searchable and exported; the digest card shows them.
  List<AppNotification> get heldNotifications => _quietHours.heldNotifications;

  /// One summary of everything held now.
  DigestSummary get digestSummary => _quietHours.digestSummary;

  /// When the earliest running hold ends, or null when nothing is held.
  DateTime? get digestReleaseAt => _quietHours.digestReleaseAt;

  /// Reads quiet hours settings. Any problem leaves quiet hours off.
  Future<void> _loadQuietHours(SharedPreferences prefs) async {
    _quietHours.load(prefs);
  }

  /// Moves everything held into the main list now. Nothing is deleted.
  Future<void> releaseHeld({bool Function(String key)? only}) =>
      _quietHours.releaseHeld(only: only);

  /// Saves new quiet hours settings. Held items are released first, so a
  /// change (including turning the feature off) never leaves anything hidden.
  Future<void> setQuietHours(QuietHoursConfig config) =>
      _quietHours.setQuietHours(config);

  /// Marks or unmarks an app as low priority. Unmarking releases what is held
  /// from that app.
  Future<void> setLowPriority(String packageName, bool value) =>
      _quietHours.setLowPriority(packageName, value);

  /// True when an enabled "important" rule matches [n].
  bool isImportant(AppNotification n) => _quietHours.isImportant(n);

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
    await _rulesController.load();
    try {
      final prefs = await SharedPreferences.getInstance();
      _ledger.readLegacySnoozed(prefs);
    } catch (e) {
      debugPrint('NotificationProvider: could not read snoozed list: $e');
    }
    _ledger.expireSnoozed();
  }

  /// Adds a rule. Returns false when the limit is reached (extra rules would be
  /// dropped from disk on the next start).
  Future<bool> addRule(Rule rule) => _rulesController.add(rule);

  /// Replaces the rule with [id], keeping its place in the list and its
  /// enabled switch. Returns false when no rule has that id.
  Future<bool> updateRule(String id, Rule rule) =>
      _rulesController.update(id, rule);

  /// Rules worth offering, worked out on this phone from the archived history.
  /// Read-only: it changes nothing, and any failure gives an empty list.
  Future<List<RuleSuggestion>> loadSuggestions({DateTime? now}) =>
      _suggestions.load(now: now);

  /// "Not now": hides the suggestion for 30 days. A failed write is ignored.
  Future<void> dismissSuggestion(String id, {DateTime? now}) =>
      _suggestions.dismiss(id, now: now);

  late final SuggestionsController _suggestions = SuggestionsController(
    store: _suggestionStore,
    excludedApps: () => _notificationService.getExcludedApps(),
    history: () => _notificationHistory,
    rules: () => _rules,
  );

  Future<void> removeRule(String id) => _rulesController.remove(id);

  Future<void> setRuleEnabled(String id, bool enabled) =>
      _rulesController.setEnabled(id, enabled);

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
    _startup.clearError();
    notifyListeners();
    return _initialize();
  }

  /// Excluded apps and channels.
  late final ExclusionControl _exclusions = ExclusionControl(
    service: _notificationService,
    clearChannel:
        ({required packageName, required channelId}) =>
            clearChannelNotifications(
              packageName: packageName,
              channelId: channelId,
            ),
    onChanged: notifyListeners,
  );

  /// Opening other apps and screens, and the test notification.
  late final AppActions _actions = AppActions(
    service: _notificationService,
    unpauseCapture: () => _capture.setUserPaused(false),
  );

  /// Whether capture runs: the pause switch, the permission, start and stop.
  late final CaptureControl _capture = CaptureControl(
    service: _notificationService,
    isDisposed: () => _disposed,
    onChanged: notifyListeners,
  );

  /// Replay of the notifications queued natively.
  late final NativeQueueDrain _drain = NativeQueueDrain(
    service: _notificationService,
    serial: (task) => _serial(task),
    isDisposed: () => _disposed,
    flushTimeout: () => replayFlushTimeout,
    retryDelay: replayRetryDelay,
  );

  /// The order of the start and whether it worked.
  late final StartupController _startup = StartupController(
    service: _notificationService,
    capture: _capture,
    isDisposed: () => _disposed,
    subscribe: _startListeningToNotifications,
    readSettings: (prefs) {
      _retention.readHistoryDays(prefs);
      _collapse.read(prefs);
      _widgetItems.read(prefs);
      _reminders.read(prefs, DateTime.now());
    },
    loadQuietHours: (prefs) => _loadQuietHours(prefs),
    loadRules: () => _loadRules(),
    loadNotifications: () => _loadNotifications(merge: true),
    loadHistory: () => loadHistory(),
    setupLifecycle: () => _lifecycle.start(),
    openGate: () {
      if (!_startupGate.isCompleted) _startupGate.complete();
    },
    onChanged: notifyListeners,
    drainNativeQueue: () => _drain.drainNativeQueue(),
  );

  Future<void> _initialize() => _startup.initialize();

  /// App icons the native side sent with its signals (owned by [_drain]).
  Map<String, String> get _liveIcons => _drain.liveIcons;

  // Make method public
  Future<void> loadNotifications() => _loadNotifications();

  /// [loadNotifications] for the UI: waits its turn, so a post captured during
  /// the read is not lost from the list. Code already in the queue must not
  /// call this.
  Future<void> refreshNotifications() => _serial(loadNotifications);

  /// With [merge], items already in memory (for example new ones from the
  /// listener) that are not in the database yet are kept.
  Future<void> _loadNotifications({bool merge = false}) =>
      _loader.loadNotifications(merge: merge);

  @visibleForTesting
  set debugLastHistoryLoadAt(DateTime? value) =>
      _retention.lastHistoryLoadAt = value;

  Future<void> _loadHistoryIfStale() => _loader.loadHistoryIfStale(loadHistory);

  Future<void> loadHistory() => _loader.loadHistory();

  /// How many days history is kept for apps without their own setting.
  /// 0 means forever.
  int get historyDays => _retention.historyDays;

  /// Per-app history retention in days, by package name. 0 means forever.
  /// Apps without an entry use the global setting.
  Future<Map<String, int>> getHistoryRetentionOverrides() =>
      _retention.overrides();

  /// Sets how long history of one app is kept; [days] 0 means forever and
  /// null removes the override, so the global setting applies again.
  ///
  /// Nothing is deleted here. Older entries go at the next history cleanup
  /// ([loadHistory]), which skips saved entries.
  Future<void> setHistoryRetention(String packageName, int? days) =>
      _retention.setOverride(packageName, days);

  /// True when the stored per-app settings cannot be read. History cleanup is
  /// paused until [resetHistoryRetentionOverrides] clears them.
  Future<bool> retentionSettingsUnreadable() => _retention.settingsUnreadable();

  /// Removes every per-app setting, so all apps use the default retention, and
  /// runs the history cleanup that was paused while they were unreadable. The
  /// only way to replace an unreadable stored value.
  Future<void> resetHistoryRetentionOverrides() async {
    await _retention.resetOverrides();
    await loadHistory();
  }

  /// Retries both database reads, for the Retry button.
  Future<void> reloadAll() async {
    await refreshNotifications();
    await loadHistory();
  }

  /// Turns repeat suppression on or off and remembers the choice.
  Future<void> setCollapseRepeats(bool value) => _collapse.set(value);

  /// Puts a blocked notification back among the visible ones; see
  /// [InboxIngest.restoreBlocked].
  Future<RestoreResult> restoreBlocked(BlockedEntry entry) =>
      _serial(() => _ingest.restoreBlocked(entry));

  /// Turns off the rule that hid [entry], so the change can be undone from the
  /// Rules screen, then removes every log entry of that rule.
  Future<StopBlockingResult> turnOffRuleFor(BlockedEntry entry) =>
      _rulesController.turnOffRuleFor(entry);

  /// Runs the same path as a notification arriving from the listener.
  @visibleForTesting
  Future<void> debugIngest(AppNotification notification) =>
      _serial(() => _ingest.ingestSaved(notification, false));

  /// One event as the listener delivers it, removal from the shade included.
  @visibleForTesting
  Future<void> debugReceive(AppNotification notification) =>
      _serial(() => _ingest.handleEvent(notification));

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
      _drain.onPendingSignal,
    );
  }

  void _enqueueEvent(AppNotification notification) {
    final seq = notification.pendingSeq;
    // An event the native side sent again after a neighbor failed.
    if (_drain.shouldSkip(seq)) {
      _serial(() async => _drain.eventHandled(seq));
      return;
    }
    // The outcome is recorded inside the queued task, so it is known before the
    // drain's flush task runs. An event is acknowledged natively only after
    // this succeeded.
    // A retry of a failed event may be older than a row saved since: judge it
    // as a replay, so it never overwrites newer content.
    final event =
        _drain.isRetry(seq)
            ? notification.copyWith(fromQueue: true)
            : notification;
    _serial(() async {
      try {
        await _ingest.handleEvent(event);
        _drain.eventHandled(seq);
      } catch (e, stack) {
        _drain.eventFailed(seq);
        debugPrint('NotificationProvider: Error handling event: $e\n$stack');
      }
    });
  }

  Future<void> _tracked(Future<void> Function() task) => _queue.tracked(task);

  /// Waits until every event already sent to the provider has been handled and
  /// every background write has finished. Events reach the queue one event-loop
  /// turn after `controller.add`, so let that turn pass first (for example with
  /// `pumpEventQueue`). Tests use this instead of sleeping.
  @visibleForTesting
  Future<void> debugFlushEvents() => _queue.flush();

  /// Runs [task] after everything queued before it; see [WorkQueue.serial].
  Future<T> _serial<T>(Future<T> Function() task) => _queue.serial(task);

  /// Whether Android currently lets this app read notifications.
  Future<bool> hasNotificationAccess() => _capture.hasNotificationAccess();

  // Open notification listener settings directly
  Future<void> openNotificationSettings() =>
      _capture.openNotificationSettings();

  // Request notification listening permission
  Future<bool> requestPermission() => _capture.requestPermission();

  // Start notification listening
  Future<void> startListening() => _capture.startListening();

  // Stop notification listening
  Future<void> stopListening() => _capture.stopListening();

  void setRemoveIfSourceAppRemoves(bool value) =>
      _exclusions.setRemoveIfSourceAppRemoves(value);

  // Clear all visible notifications, returns the cleared list for undo.
  // Snoozed (hidden) ones and ones that arrive during the awaits are kept.
  Future<List<AppNotification>> clearAllNotifications() =>
      _serial(_clearAllNow);

  Future<List<AppNotification>> _clearAllNow() => _mutations.clearAll();

  // Get list of excluded app package names
  Future<Set<String>> getExcludedApps() => _exclusions.excludedApps();

  // Check if an app is excluded
  Future<bool> isAppExcluded(String packageName) =>
      _exclusions.isAppExcluded(packageName);

  // Exclude an app from notification capture.
  // Returns the list of removed notifications so the caller can offer undo.
  // Queued with the other changes: a post for this app that arrives meanwhile
  // is handled before or after it, never between its awaits.
  Future<List<AppNotification>> excludeApp(String packageName) =>
      _serial(() => _mutations.excludeApp(packageName));

  // Include a previously excluded app
  Future<void> includeApp(String packageName) =>
      _exclusions.includeApp(packageName);

  Future<Set<String>> getExcludedChannelKeys() =>
      _exclusions.excludedChannelKeys();

  Future<bool> isChannelExcluded(String packageName, String channelId) =>
      _exclusions.isChannelExcluded(packageName, channelId);

  Future<void> setChannelEnabled({
    required String packageName,
    required String channelId,
    required bool enabled,
  }) => _exclusions.setChannelEnabled(
    packageName: packageName,
    channelId: channelId,
    enabled: enabled,
  );

  // Add pagination support
  Future<List<AppNotification>> getPaginatedNotifications(
    int page,
    int pageSize,
  ) => _loader.getPaginatedNotifications(page, pageSize);

  // Clear notifications for a specific app, returns the cleared list for undo
  // Queued with the other changes, like [clearChannelNotifications].
  Future<List<AppNotification>> clearAppNotifications(String packageName) =>
      _serial(() => _mutations.clearApp(packageName));

  /// Queued with the other changes, so a post that arrives meanwhile is
  /// handled before or after it, never in between.
  Future<void> clearChannelNotifications({
    required String packageName,
    required String channelId,
  }) => _serial(() => _clearChannelNow(packageName, channelId));

  Future<void> _clearChannelNow(String packageName, String channelId) =>
      _mutations.clearChannel(packageName, channelId);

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
  }) => _mutations.remove(id, packageName, rowId: rowId, batch: batch);

  /// Dismisses the notifications with these package + id pairs, the same way
  /// as swiping one away (history, tray, database, snooze). An app that reuses
  /// an id can have several rows with one pair; all of them go. To dismiss
  /// chosen rows only, use [dismissItems]. Returns those that were removed, for
  /// undo; unknown or already removed ones are skipped.
  Future<List<AppNotification>> dismissMany(List<(String, String)> refs) =>
      _serial(() => _mutations.dismissMany(refs));

  /// Like [dismissMany], for exactly these rows (matched by row id).
  Future<List<AppNotification>> dismissItems(List<AppNotification> items) =>
      _serial(() => _mutations.dismissItems(items));

  Map<String, List<AppNotification>> getNotificationsByApp({
    int page = 0,
    // The home screens show every saved notification, so the default is all of them.
    int pageSize = 1 << 30,
  }) => notificationsByApp(_visible, page: page, pageSize: pageSize);

  Map<String, List<AppNotification>> getNotificationsByChannel(
    List<AppNotification> notifications,
  ) => notificationsByChannel(notifications);

  List<NotificationChannelInfo> getKnownNotificationChannels() =>
      knownNotificationChannels(_notifications, _notificationHistory);

  void setLoadingMore(bool value) {
    _loader.setLoadingMore(value);
    notifyListeners();
  }

  void setHasMoreData(bool value) {
    _loader.setHasMoreData(value);
    notifyListeners();
  }

  // Add load more notifications method
  Future<bool> loadMoreNotifications() => _loader.loadMoreNotifications();

  // Send a test notification
  Future<void> sendTestNotification({
    String title = 'Test Notification',
    String body = 'This is a test notification',
  }) => _actions.sendTestNotification(title: title, body: body);

  // Launch the app that created the notification
  Future<bool> launchApp(String packageName) => _actions.launchApp(packageName);

  Future<bool> openAppInfo(String packageName) =>
      _actions.openAppInfo(packageName);

  bool _isNotificationAllowed(
    AppNotification notification,
    Set<String> excludedApps,
    Set<String> excludedChannels,
  ) => isNotificationAllowed(
    notification,
    excludedApps,
    excludedChannels,
    ownPackages: NotificationService.ownPackages,
    excludedChannelKey: _notificationService.excludedChannelKey,
  );

  Future<bool> openAppNotificationSettings(String packageName) =>
      _actions.openAppNotificationSettings(packageName);

  Future<bool> openChannelNotificationSettings({
    required String packageName,
    required String channelId,
  }) => _actions.openChannelNotificationSettings(
    packageName: packageName,
    channelId: channelId,
  );

  // Execute the original notification action
  Future<bool> executeNotificationAction(String? key) =>
      _actions.executeNotificationAction(key);

  // Add to notification history
  //
  // The list in memory is updated in place (newest first, one entry per
  // message, like the store). Pass [reloadHistory] only to force a full read.
  Future<void> addToHistory(
    AppNotification notification, {
    bool reloadHistory = false,
  }) => _mutations.addToHistory(notification, reloadHistory: reloadHistory);

  // Restore a notification from history (undo)
  Future<void> restoreNotification(AppNotification notification) =>
      _serial(() => _restoreOneNow(notification));

  Future<void> _restoreOneNow(AppNotification notification) =>
      _mutations.restoreOne(notification);

  // Restore multiple notifications from history (bulk undo)
  Future<void> restoreNotifications(List<AppNotification> notifications) =>
      _serial(() => _restoreManyNow(notifications));

  Future<void> _restoreManyNow(List<AppNotification> notifications) =>
      _mutations.restoreMany(notifications);

  /// Bookmarked messages from the active list and history, newest first. An
  /// app that reuses an id can have several messages; each is listed on its own.
  List<AppNotification> get savedNotifications => _saved.notifications;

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

  Future<BackupImportResult> _importBackupNow(BackupContents contents) =>
      _backupImporter.run(
        contents,
        mergeRetention: _retention.merge,
        mergeRules: _rulesController.mergeBackup,
        reload: () async {
          await loadNotifications();
          await loadHistory();
        },
      );

  late final BackupImporter _backupImporter = BackupImporter(
    store: _store,
    fromActiveRow: fromDbNotification,
    fromHistoryRow: fromDbNotificationHistory,
    toHistoryRow: toDbHistory,
    setStoredSaved: _setStoredSaved,
  );

  /// True when any message with this package and id is bookmarked. An app can
  /// reuse an id; to ask about one message use [isMessageSaved].
  bool isSaved(String packageName, String id) =>
      _saved.isSaved(packageName, id);

  /// True when this message (see [MessageKey]) is bookmarked.
  bool isMessageSaved(AppNotification n) => _saved.isMessageSaved(n);

  /// Saves or unsaves the message with this package and id: the active one if
  /// there is one, else the newest in history. Identity is package + id, never
  /// id alone. When an app reuses an id, use [toggleSavedMessage].
  Future<void> toggleSaved(String packageName, String id) => _serial(() {
    final target = _saved.byPackageAndId(packageName, id);
    return target == null ? Future<void>.value() : _saved.toggle(target);
  });

  /// Saves or unsaves exactly this message, wherever it lives (active list or
  /// history). Another message under the same package and id is not changed.
  Future<void> toggleSavedMessage(AppNotification message) =>
      _serial(() => _saved.toggle(message));

  /// Writes the saved flag for one message. Stores without [MessageStore]
  /// only know package + id.
  Future<void> _setStoredSaved(AppNotification n, bool saved) =>
      _saved.setStoredSaved(n, saved);

  /// Saves or unsaves the messages with these package + id pairs: for each, the
  /// active one if there is one, else the newest in history. Returns how many
  /// were changed. When an app reuses an id, use [setSavedItems] to name the
  /// messages.
  Future<int> setSavedMany(List<(String, String)> refs, bool saved) => _serial(
    () => _saved.setMany([
      for (final ref in refs.toSet())
        if (_saved.byPackageAndId(ref.$1, ref.$2) case final n?) n,
    ], saved),
  );

  /// Saves or unsaves exactly these messages (see [MessageKey]). Returns how
  /// many were changed.
  Future<int> setSavedItems(List<AppNotification> items, bool saved) =>
      _serial(() => _saved.setMany(items, saved));

  String displayChannelName(AppNotification notification) =>
      queries.displayChannelName(notification);

  void _updatePersistentSummaryNotification() =>
      _summarySync.updatePersistentSummary();

  @override
  void dispose() {
    _disposed = true;
    if (!_startupGate.isCompleted) _startupGate.complete();
    _lifecycle.dispose();
    _rulesController.dispose();
    _notifyThrottle?.cancel();
    _ledger.dispose();
    _summarySync.dispose();
    _subscription?.cancel();
    _signalSubscription?.cancel();
    _drain.dispose();
    if (_ownsNotificationService) {
      _notificationService.dispose();
    }
    super.dispose();
  }
}
