import 'dart:developer' as developer;
import 'package:material_ui/material_ui.dart'
    show
        BuildContext,
        MaterialApp,
        StatefulWidget,
        Widget,
        WidgetsFlutterBinding,
        debugPrint,
        runApp,
        Builder,
        SizedBox,
        State,
        ModalRoute;
// runApp is a top-level function and doesn't need to be shown explicitly.
import 'package:provider/provider.dart'
    show ChangeNotifierProvider, MultiProvider, Provider;
import 'package:flutter/foundation.dart' show FlutterError, kReleaseMode;
import 'package:flutter/services.dart' show DeviceOrientation, SystemChrome;
import 'package:notification_listener_service/notification_listener_service.dart'
    show NotificationListenerService;

import 'providers/notification_provider.dart' show NotificationProvider;
import 'providers/subscription_provider.dart' show SubscriptionProvider;
import 'screens/home_screen.dart' show HomeScreen;
import 'screens/settings_screen.dart' show SettingsScreen;
import 'screens/dashboard_screen.dart' show DashboardScreen;
import 'screens/app_management_screen.dart' show AppManagementScreen;
import 'screens/subscription_screen.dart' show SubscriptionScreen;
import 'screens/blocked_log_screen.dart' show BlockedLogScreen;
import 'screens/rule_editor_screen.dart' show RuleEditorScreen;
import 'screens/rules_screen.dart' show RulesScreen;
import 'services/rule_engine.dart' show StoredRule;
import 'screens/saved_notifications_screen.dart' show SavedNotificationsScreen;
import 'providers/theme_provider.dart';
import 'theme/app_theme.dart' show AppTheme;
import 'flavors.dart';
import 'services/privacy_lock_service.dart'
    show LocalAuthAuthenticator, PrivacyController;
import 'widgets/privacy/privacy_lock_gate.dart' show PrivacyLockGate;

void main() async {
  // debugPrint is not stripped in release: keep titles and bodies out of logcat.
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
    // The default error report prints through debugPrint, which is now silent:
    // keep errors and stack traces (no notification text) in the log.
    FlutterError.onError = (details) {
      developer.log(
        details.exceptionAsString(),
        name: 'FlutterError',
        error: details.exception,
        stackTrace: details.stack,
      );
    };
  }
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Initialize notification listener service
  try {
    // Check if permission is granted
    final hasPermission =
        await NotificationListenerService.isPermissionGranted();
    if (!hasPermission) {
      // This will be handled in the NotificationService class
      // but we pre-check here to ensure early initialization
    }
  } catch (e) {
    debugPrint('Error initializing notification listener service: $e');
  }

  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  /// Replace the lock controller, for tests.
  final PrivacyController? privacy;

  const MyApp({super.key, this.privacy});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final PrivacyController _privacy =
      widget.privacy ??
      (PrivacyController(authenticator: LocalAuthAuthenticator())..load());

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => NotificationProvider()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider(
          create: (_) => SubscriptionProvider()..initialize(),
        ),
      ],
      child: Builder(
        builder: (context) {
          final themeProvider = Provider.of<ThemeProvider>(context);
          return MaterialApp(
            title: FlavorConfig.title,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: themeProvider.themeMode,
            builder:
                (context, child) => PrivacyLockGate(
                  controller: _privacy,
                  child: child ?? const SizedBox.shrink(),
                ),
            initialRoute: '/',
            routes: {
              '/': (context) => const HomeScreen(),
              '/settings': (context) => const SettingsScreen(),
              '/dashboard': (context) => const DashboardScreen(),
              '/apps': (context) => const AppManagementScreen(),
              '/subscription': (context) => const SubscriptionScreen(),
              '/rules': (context) => const RulesScreen(),
              '/blocked': (context) => const BlockedLogScreen(),
              '/rules/edit': (context) {
                final arg = ModalRoute.of(context)?.settings.arguments;
                return RuleEditorScreen(
                  existing: arg is StoredRule ? arg : null,
                );
              },
              '/saved': (context) => const SavedNotificationsScreen(),
            },
          );
        },
      ),
    );
  }
}
