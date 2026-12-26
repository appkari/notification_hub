import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/notification_provider.dart';
import '../../theme/app_theme.dart' show AppSpace;
import '../../models/notification_model.dart' show AppNotification;
import '../../utils/notification_search.dart'
    show BodyMasked, bodyMaskedWith, filterGroupedNotifications;
import '../privacy/privacy_lock_gate.dart' show PrivacyScope;
import '../../utils/notification_selection.dart' show NotificationSelection;
import '../empty_state.dart' show EmptyState;
import '../../utils/notification_search.dart' show notificationMatches;
import '../../utils/quiet_hours.dart' show summarizeDigest;
import 'digest_card.dart' show DigestCard;
import 'notification_search_field.dart' show NotificationSearchField;
import 'app_notification_card.dart';
import '../motion.dart' show FadeSlideIn, SweepOut;
import 'notification_bar_view.dart';

final _never = ValueNotifier<bool>(false);

class NotificationListView extends StatefulWidget {
  const NotificationListView({super.key, this.sweep, this.selection});

  /// Bulk-selection state shared with the home screen app bar.
  final NotificationSelection? selection;

  /// Runs 0 to 1 to slide the saved groups away before they are cleared.
  final Animation<double>? sweep;

  @override
  State<NotificationListView> createState() => NotificationListViewState();
}

class NotificationListViewState extends State<NotificationListView> {
  final _bar = GlobalKey<NotificationBarViewState>();
  final _searchController = TextEditingController();
  String _query = '';

  bool get _searching => _query.trim().isNotEmpty;

  BodyMasked? _bodyMasked(BuildContext context) =>
      bodyMaskedWith(PrivacyScope.maybeOf(context)?.isMasked);

  /// The notifications the list shows right now (all of them, or the search
  /// matches), which is what "select all" applies to.
  List<AppNotification> visibleNotifications() {
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    return filterGroupedNotifications(
      provider.getNotificationsByApp(),
      _query,
      bodyMasked: _bodyMasked(context),
    ).values.expand((e) => e).toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<NotificationProvider>(
      builder: (context, provider, child) {
        // getNotificationsByApp() returns every loaded notification, so a
        // search covers all of them, not just the first page.
        final groupedNotifications = filterGroupedNotifications(
          provider.getNotificationsByApp(),
          _query,
          bodyMasked: _bodyMasked(context),
        );
        final appEntries =
            groupedNotifications.entries
                .where((entry) => entry.value.isNotEmpty)
                .toList();

        // getNotificationsByApp() already sorts each group descending, so
        // [0] is the newest notification — no need to fold across all items.
        appEntries.sort(
          (a, b) => b.value.first.timestamp.compareTo(a.value.first.timestamp),
        );

        // Quiet hours: one digest card on top. While searching it lists only
        // the held items that match, so a held notification can be found.
        final allHeld = provider.heldNotifications;
        final held =
            _searching
                ? allHeld
                    .where(
                      (n) => notificationMatches(
                        n,
                        _query,
                        bodyMasked: _bodyMasked(context),
                      ),
                    )
                    .toList()
                : allHeld;
        final showDigest = held.isNotEmpty;
        final lead = showDigest ? 1 : 0;

        return RefreshIndicator(
          onRefresh: () async {
            await provider.refreshNotifications();
            await _bar.currentState?.refresh();
          },
          child: Column(
            children: [
              // The search is locked while selecting: changing the filter would
              // change which rows the selection applies to.
              ListenableBuilder(
                listenable: widget.selection ?? _never,
                builder:
                    (context, child) => IgnorePointer(
                      ignoring: widget.selection?.isActive ?? false,
                      child: Opacity(
                        opacity:
                            (widget.selection?.isActive ?? false) ? 0.5 : 1,
                        child: child,
                      ),
                    ),
                child: NotificationSearchField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value),
                  onClear: () {
                    _searchController.clear();
                    setState(() => _query = '');
                  },
                ),
              ),
              Expanded(
                child: ListView.builder(
                  // Lets pull-to-refresh work when the list is shorter than the screen.
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 96),
                  itemCount:
                      lead +
                      (_searching
                          ? (appEntries.isEmpty
                              ? (showDigest ? 0 : 1)
                              : appEntries.length)
                          : appEntries.length + (appEntries.isEmpty ? 2 : 1)),
                  addAutomaticKeepAlives: false,
                  addRepaintBoundaries: true,
                  // A card keeps its State (and an open sheet its context)
                  // when a new post moves it.
                  findChildIndexCallback: (key) {
                    if (key is! ValueKey<String>) return null;
                    final i = appEntries.indexWhere(
                      (e) => 'in-${e.key}' == key.value,
                    );
                    return i < 0 ? null : i + lead;
                  },
                  itemBuilder: (context, rawIndex) {
                    if (showDigest && rawIndex == 0) {
                      return DigestCard(
                        held: held,
                        summary: summarizeDigest(held),
                        releaseAt: provider.digestReleaseAt,
                        onRelease: provider.releaseHeld,
                        forceExpanded: _searching,
                      );
                    }
                    final index = rawIndex - lead;
                    if (_searching && appEntries.isEmpty) {
                      return EmptyState(
                        icon: Icons.search_off,
                        title: 'No matches',
                        message: 'Nothing found for "${_query.trim()}".',
                      );
                    }
                    // Below the saved notifications, like the Silent section
                    // of the notification shade.
                    if (appEntries.isEmpty && index == 0) {
                      final theme = Theme.of(context);
                      return FadeSlideIn(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpace.m,
                            AppSpace.l,
                            AppSpace.m,
                            0,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'All clear!',
                                style: theme.textTheme.headlineMedium,
                              ),
                              const SizedBox(height: AppSpace.s),
                              Text(
                                'No notifications yet. Notifications will appear here as they arrive.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    if (!_searching &&
                        index ==
                            appEntries.length + (appEntries.isEmpty ? 1 : 0)) {
                      return NotificationBarView(
                        key: _bar,
                        part: NotificationBarPart.live,
                      );
                    }
                    final packageName = appEntries[index].key;
                    // Already sorted descending by getNotificationsByApp().
                    final appNotifications = appEntries[index].value;
                    if (appNotifications.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return FadeSlideIn(
                      key: ValueKey('in-$packageName'),
                      index: index,
                      child: SweepOut(
                        sweep: widget.sweep,
                        index: index,
                        child: AppNotificationCard(
                          key: ValueKey(packageName),
                          packageName: packageName,
                          appNotifications: appNotifications,
                          // Swiping clears the whole app, not only the matches.
                          dismissible: !_searching,
                          selection: widget.selection,
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (provider.isLoadingMore)
                const Padding(
                  padding: EdgeInsets.all(16.0),
                  child: CircularProgressIndicator(),
                ),
            ],
          ),
        );
      },
    );
  }
}
