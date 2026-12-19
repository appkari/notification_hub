import 'dart:convert' show base64Decode;

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart' show Consumer;

import '../models/notification_model.dart' show AppNotification;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../theme/app_theme.dart';

/// Notifications per day since [first], over at least one day, so a burst in
/// the first hour does not show as a huge daily rate.
String averagePerDay(int total, DateTime first, DateTime now) {
  final days = now.difference(first).inMinutes / (24 * 60);
  return (total / (days < 1 ? 1 : days)).toStringAsFixed(1);
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Overview'),
            Tab(text: 'By App'),
            Tab(text: 'Timeline'),
          ],
        ),
      ),
      body: Consumer<NotificationProvider>(
        builder: (context, provider, child) {
          final notifications =
              provider.notifications.where((n) => !n.isRemoved).toList();

          if (notifications.isEmpty) {
            return Center(
              child: Text(
                'No notification data available to analyze',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            );
          }

          return TabBarView(
            controller: _tabController,
            children: [
              _buildOverviewTab(notifications),
              _buildByAppTab(notifications),
              _buildTimelineTab(notifications),
            ],
          );
        },
      ),
    );
  }

  Widget _buildOverviewTab(List<AppNotification> notifications) {
    // Calculate stats
    final int totalNotifications = notifications.length;
    final appSet = <String>{};
    final todayCount =
        notifications
            .where(
              (n) =>
                  !n.timestamp.isBefore(
                    // Since midnight, matching the day labels elsewhere in the app.
                    DateTime(
                      DateTime.now().year,
                      DateTime.now().month,
                      DateTime.now().day,
                    ),
                  ),
            )
            .length;

    for (final notification in notifications) {
      appSet.add(notification.appName);
    }

    // Get most active app
    final appCounts = <String, int>{};
    for (final notification in notifications) {
      appCounts[notification.appName] =
          (appCounts[notification.appName] ?? 0) + 1;
    }

    String mostActiveApp = 'None';
    int mostActiveCount = 0;

    appCounts.forEach((app, count) {
      if (count > mostActiveCount) {
        mostActiveCount = count;
        mostActiveApp = app;
      }
    });

    // Average notifications per day
    final firstNotifDate = notifications
        .map((n) => n.timestamp)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final avgPerDay = averagePerDay(
      totalNotifications,
      firstNotifDate,
      DateTime.now(),
    );

    return ListView(
      padding: const EdgeInsets.all(AppSpace.m),
      children: [
        Text(
          'Notification Summary',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: AppSpace.m),
        _buildStatRow('Total Notifications', totalNotifications.toString()),
        _buildStatRow('Apps', appSet.length.toString()),
        _buildStatRow('Today', todayCount.toString()),
        _buildStatRow('Most Active App', '$mostActiveApp ($mostActiveCount)'),
        _buildStatRow('Average Daily', avgPerDay),
      ],
    );
  }

  Widget _buildByAppTab(List<AppNotification> notifications) {
    // Group notifications by app
    final appCounts = <String, int>{};
    final appLatest = <String, DateTime>{};

    for (final notification in notifications) {
      appCounts[notification.appName] =
          (appCounts[notification.appName] ?? 0) + 1;

      final currentLatest = appLatest[notification.appName];
      if (currentLatest == null ||
          notification.timestamp.isAfter(currentLatest)) {
        appLatest[notification.appName] = notification.timestamp;
      }
    }

    // Sort apps by notification count (descending)
    final apps =
        appCounts.keys.toList()
          ..sort((a, b) => appCounts[b]!.compareTo(appCounts[a]!));

    return ListView.separated(
      itemCount: apps.length,
      separatorBuilder: (_, _) => const Divider(),
      itemBuilder: (context, index) {
        final app = apps[index];
        final count = appCounts[app]!;
        final latest = appLatest[app]!;
        final timeAgo = _getTimeAgo(latest);

        // Try to find a notification from this app that might have an icon
        String? iconData;
        for (final notification in notifications) {
          if (notification.appName == app &&
              notification.iconData != null &&
              notification.iconData!.isNotEmpty) {
            iconData = notification.iconData;
            break;
          }
        }

        final scheme = Theme.of(context).colorScheme;
        final textTheme = Theme.of(context).textTheme;
        Widget avatarWidget = Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            app.isEmpty ? '?' : app.characters.first.toUpperCase(),
            style: textTheme.titleSmall,
          ),
        );
        if (iconData != null) {
          try {
            avatarWidget = ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                base64Decode(iconData),
                width: 40,
                height: 40,
                gaplessPlayback: true,
              ),
            );
          } catch (e) {
            // Keep the letter avatar.
          }
        }

        return ListTile(
          leading: avatarWidget,
          title: Text(app, style: textTheme.titleSmall),
          subtitle: Text('Last notification: $timeAgo'),
          trailing: Text(count.toString(), style: textTheme.titleLarge),
        );
      },
    );
  }

  Widget _buildTimelineTab(List<AppNotification> notifications) {
    // Group notifications by day
    final dateFormat = DateFormat('MMMM d, yyyy');
    final groupedByDay = <String, List<AppNotification>>{};

    for (final notification in notifications) {
      final dateKey = dateFormat.format(notification.timestamp);
      if (!groupedByDay.containsKey(dateKey)) {
        groupedByDay[dateKey] = [];
      }
      groupedByDay[dateKey]!.add(notification);
    }

    // Sort dates in descending order
    final sortedDates =
        groupedByDay.keys.toList()
          ..sort((a, b) => dateFormat.parse(b).compareTo(dateFormat.parse(a)));

    return ListView.builder(
      itemCount: sortedDates.length,
      itemBuilder: (context, index) {
        final dateKey = sortedDates[index];
        final dayNotifications = groupedByDay[dateKey]!;

        return Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.m,
            AppSpace.m,
            AppSpace.m,
            AppSpace.s,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(dateKey, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpace.xs),
              Text(
                'Total: ${dayNotifications.length} notifications',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpace.s),
              _buildTimeDistributionChart(dayNotifications),
              const SizedBox(height: AppSpace.s),
              const Divider(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTimeDistributionChart(List<AppNotification> notifications) {
    // Group notifications by hour
    final hourCounts = List<int>.filled(24, 0);

    for (final notification in notifications) {
      final hour = notification.timestamp.hour;
      hourCounts[hour]++;
    }

    // Find max count for scaling
    final maxCount = hourCounts.reduce((a, b) => a > b ? a : b);

    return SizedBox(
      height: 100,
      child: Row(
        children: List.generate(24, (hour) {
          final count = hourCounts[hour];
          final height = maxCount > 0 ? (count / maxCount) * 80 : 0.0;

          return Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Container(
                  height: height,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(AppRadius.sm),
                      topRight: Radius.circular(AppRadius.sm),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                // Every third label only, in a fixed box, so 24 columns fit at
                // any width or font scale.
                SizedBox(
                  height: 16,
                  child:
                      hour % 3 == 0
                          ? FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              hour.toString().padLeft(2, '0'),
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          )
                          : null,
                ),
              ],
            ),
          );
        }),
      ),
    );
  }

  Widget _buildStatRow(String label, String value) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.m),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(child: Text(label, style: textTheme.bodyMedium)),
              const SizedBox(width: AppSpace.s),
              Flexible(
                child: Text(
                  value,
                  style: textTheme.titleLarge,
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const Divider(),
      ],
    );
  }

  String _getTimeAgo(DateTime dateTime) {
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inDays > 0) {
      return '${difference.inDays} ${difference.inDays == 1 ? 'day' : 'days'} ago';
    } else if (difference.inHours > 0) {
      return '${difference.inHours} ${difference.inHours == 1 ? 'hour' : 'hours'} ago';
    } else if (difference.inMinutes > 0) {
      return '${difference.inMinutes} ${difference.inMinutes == 1 ? 'minute' : 'minutes'} ago';
    } else {
      return 'Just now';
    }
  }
}
