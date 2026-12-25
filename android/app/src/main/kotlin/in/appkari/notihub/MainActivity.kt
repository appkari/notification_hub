package `in`.appkari.notihub

import `in`.appkari.notihub.NotiHubNotificationService
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.content.Intent
import android.net.Uri
import android.app.Notification
import android.app.NotificationChannel
import android.content.pm.PackageManager
import android.util.Log
import java.util.Random
import android.app.PendingIntent
import android.view.WindowManager

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "notification_capture"
    private val NOTIFICATION_LISTENER_SETTINGS = "android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS"
    private val POST_NOTIFICATIONS_REQUEST_CODE = 1001
    private var ownChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        ownChannel = channel
        NotiHubNotificationService.channel = channel
        // Dart is not listening yet. Every event is queued on disk; once Dart has
        // drained and caught up it is signalled for each new one and drains again.
        NotiHubNotificationService.dartReady = false
        // A new Dart side has no icons yet.
        NotiHubNotificationService.iconsSent.clear()
        // A new Dart side has seen nothing yet: resend what was not acknowledged.
        NotiHubNotificationService.pendingQueue(this).resetDelivered()

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "removeNotification" -> {
                    val key = call.argument<String>("key")
                    if (key != null) {
                        NotiHubNotificationService.removeNotificationByKey(key)
                        result.success(null)
                    } else {
                        result.error("INVALID_KEY", "Key is null", null)
                    }
                }
                "scheduleSnoozeReminder" -> {
                    val id = call.argument<Number>("id")?.toInt()
                    val at = call.argument<Number>("at")?.toLong()
                    if (id != null && at != null) {
                        SnoozeReminders.schedule(this, id, at, call.argument<String>("appName") ?: "")
                        result.success(true)
                    } else {
                        result.error("INVALID_ARGUMENT", "Arguments 'id' and 'at' are required", null)
                    }
                }
                "cancelSnoozeReminder" -> {
                    val id = call.argument<Number>("id")?.toInt()
                    if (id != null) SnoozeReminders.cancel(this, id)
                    result.success(true)
                }
                "takeLaunchTab" -> {
                    result.success(intent?.getStringExtra(SnoozeReminders.EXTRA_OPEN_TAB))
                    intent?.removeExtra(SnoozeReminders.EXTRA_OPEN_TAB)
                }
                "removeSavedNotification" -> {
                    // The app stored this notification: take it out of the tray.
                    val key = call.argument<String>("key")
                    if (key != null) {
                        result.success(NotiHubNotificationService.removeSavedFromTray(key))
                    } else {
                        result.error("INVALID_KEY", "Key is null", null)
                    }
                }
                "setSecureWindow" -> {
                    // FLAG_SECURE blanks the recents thumbnail and blocks screenshots.
                    val secure = call.argument<Boolean>("secure") ?: false
                    if (secure) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                }
                "getAppVersion" -> {
                    try {
                        val info = if (Build.VERSION.SDK_INT >= 33) {
                            packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
                        } else {
                            @Suppress("DEPRECATION")
                            packageManager.getPackageInfo(packageName, 0)
                        }
                        val code = if (Build.VERSION.SDK_INT >= 28) {
                            info.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            info.versionCode.toLong()
                        }
                        result.success(mapOf("versionName" to info.versionName, "versionCode" to code))
                    } catch (e: Exception) {
                        Log.e("MainActivity", "Could not read the app version: ${e.message}")
                        result.error("VERSION_ERROR", "Could not read the app version", null)
                    }
                }
                "updateExclusions" -> {
                    val apps = call.argument<List<String>>("apps") ?: emptyList()
                    val channels = call.argument<List<String>>("channels") ?: emptyList()
                    NotiHubNotificationService.setExclusions(this, apps.toSet(), channels.toSet())
                    result.success(null)
                }
                "markIgnoreRulesPending" -> {
                    // The app is about to change its rules: until the next good push of
                    // them, the listener removes nothing on its own.
                    NotiHubNotificationService.markIgnoreRulesPending(this)
                    result.success(null)
                }
                "updateIgnoreRules" -> {
                    // The enabled hide rules (JSON), so the listener can tell what the app
                    // would keep while the app is closed. Unreadable rules are forgotten.
                    val rules = call.argument<String>("rules")
                    result.success(NotiHubNotificationService.setIgnoreRules(this, rules))
                }
                "updateRemoveSystemTraySetting" -> {
                    // Allows Flutter to control whether notifications are removed from the system tray
                    val remove = call.argument<Boolean>("remove")
                    if (remove != null) {
                        // The app sends this on every start. Only a real change from off
                        // to on sweeps the tray, and the sweep saves before it removes.
                        NotiHubNotificationService.setRemoveFromTray(this, remove)
                        result.success(null)
                    } else {
                        result.error("INVALID_ARGUMENT", "Argument 'remove' is null", null)
                    }
                }
                "requestPermission" -> {
                    // Open notification listener settings if not enabled
                    if (!isNotificationServiceEnabled()) {
                        val intent = Intent(NOTIFICATION_LISTENER_SETTINGS)
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        try {
                            startActivity(intent)
                        } catch (e: Exception) {
                            Log.e("MainActivity", "Failed to open notification settings: ${e.message}")
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        // Can't know if granted immediately, return false for now
                        result.success(false)
                    } else {
                        result.success(true)
                    }
                }
                "openNotificationSettings" -> {
                    val intent = Intent(NOTIFICATION_LISTENER_SETTINGS)
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    try {
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        Log.e("MainActivity", "Failed to open notification settings: ${e.message}")
                        result.error("SETTINGS_ERROR", "Could not open notification settings", null)
                    }
                }
                "isPermissionGranted" -> {
                    result.success(isNotificationServiceEnabled())
                }
                "startListening" -> {
                    NotiHubNotificationService.isListening = true
                    try {
                        NotiHubKeepaliveService.setListeningEnabled(this, true)
                        // Starts the keepalive only when the user turned it on.
                        NotiHubKeepaliveService.syncRunning(this)
                    } catch (e: Exception) {
                        // Listening still works without the keepalive service.
                        Log.e("MainActivity", "Could not start the keepalive service: ${e.message}")
                    }
                    result.success(true)
                }
                "updateKeepaliveSetting" -> {
                    // The app sends this at every start and when the switch changes.
                    val enabled = call.argument<Boolean>("enabled")
                    if (enabled != null) {
                        try {
                            NotiHubKeepaliveService.setKeepaliveEnabled(this, enabled)
                            result.success(null)
                        } catch (e: Exception) {
                            Log.e("MainActivity", "Could not apply the keepalive setting: ${e.message}")
                            result.error("KEEPALIVE_ERROR", "Could not apply the keepalive setting", null)
                        }
                    } else {
                        result.error("INVALID_ARGUMENT", "Argument 'enabled' is null", null)
                    }
                }
                "updateSummary" -> {
                    val count = call.argument<Int>("count") ?: 0
                    val packages = call.argument<List<String>>("packages") ?: emptyList()
                    NotiHubKeepaliveService.updateSummary(this, count, packages)
                    result.success(true)
                }
                "updateWidget" -> {
                    val summary = call.argument<String>("summary")
                    if (summary != null) NotiHubWidgetProvider.store(this, summary)
                    result.success(true)
                }
                "drainPendingEvents" -> {
                    // The read runs on the queue thread; the reply and the ready
                    // flag are handled on the main thread. The flag flips only if
                    // no event was queued after this call, so nothing queued
                    // later is skipped by the live path. Otherwise Dart drains again.
                    val queue = NotiHubNotificationService.pendingQueue(this)
                    val mark = queue.appendCount
                    val callChannel = NotiHubNotificationService.channel
                    val force = call.argument<Boolean>("force") == true
                    val mainHandler = Handler(Looper.getMainLooper())
                    queue.drain { events ->
                        mainHandler.post {
                            if (events == null) {
                                // Do not leave live events queued for the whole session.
                                if (NotiHubNotificationService.channel === callChannel) {
                                    NotiHubNotificationService.dartReady = true
                                }
                                result.error("DRAIN_ERROR", "Could not read queued events", null)
                            } else {
                                val caughtUp = force || queue.appendCount == mark
                                // Only the engine that asked may go live; a newer one has its own drain.
                                if (caughtUp && callChannel != null &&
                                    NotiHubNotificationService.channel === callChannel
                                ) {
                                    NotiHubNotificationService.dartReady = true
                                }
                                result.success(mapOf("events" to events, "ready" to caughtUp))
                            }
                        }
                    }
                }
                "ackPendingEvents" -> {
                    val upTo = call.argument<Number>("upToSeq")?.toLong() ?: 0L
                    val ackQueue = NotiHubNotificationService.pendingQueue(this)
                    ackQueue.acknowledge(upTo)
                    // Events Dart failed to save stay queued; send them again on the next drain.
                    if (call.argument<Boolean>("redeliver") == true) ackQueue.resetDelivered()
                    result.success(null)
                }
                "stopListening" -> {
                    NotiHubNotificationService.isListening = false
                    NotiHubNotificationService.pendingQueue(this).clear()
                    NotiHubKeepaliveService.setListeningEnabled(this, false)
                    NotiHubKeepaliveService.stop(this)
                    result.success(true)
                }
                "sendTestNotification" -> {
                    val title = call.argument<String>("title") ?: getString(R.string.test_notification_title)
                    val body = call.argument<String>("body") ?: getString(R.string.test_notification_body)
                    try {
                        val success = sendTestNotification(title, body)
                        result.success(success)
                    } catch (e: Exception) {
                        Log.e("MainActivity", "Error sending test notification: ${e.message}")
                        result.error("NOTIFICATION_ERROR", e.message, null)
                    }
                }
                "snoozeActiveNotifications" -> {
                    val keys = call.argument<List<String>>("keys") ?: emptyList()
                    val durationMs = call.argument<Number>("durationMs")?.toLong() ?: 0L
                    val service = NotiHubNotificationService.instance
                    result.success(service?.snooze(keys, durationMs) ?: emptyList<String>())
                }
                "unsnoozeNotification" -> {
                    val key = call.argument<String>("key")
                    val service = NotiHubNotificationService.instance
                    result.success(key != null && service?.unsnooze(key) == true)
                }
                "getActiveNotifications" -> {
                    val service = NotiHubNotificationService.instance
                    if (service == null) {
                        // The listener is not running: ask Android to reconnect it
                        // so a later refresh works.
                        try {
                            android.service.notification.NotificationListenerService.requestRebind(
                                android.content.ComponentName(this, NotiHubNotificationService::class.java)
                            )
                        } catch (e: Exception) {
                            Log.w("MainActivity", "requestRebind failed: ${e.message}")
                        }
                        result.success(
                            mapOf(
                                "connected" to false,
                                "error" to "The notification listener service is not running",
                                "items" to emptyList<Map<String, Any?>>()
                            )
                        )
                    } else {
                        result.success(service.activeNotificationsResult())
                    }
                }
                "clearAllNotifications" -> {
                    NotiHubNotificationService.clearAllNotifications()
                    result.success(null)
                }
                "acknowledgeAndRemoveNotification" -> {
                    val key = call.argument<String>("key")
                    if (key != null) {
                        NotiHubNotificationService.removeNotificationByKey(key)
                        result.success(null)
                    } else {
                        result.error("INVALID_KEY", "Key is null", null)
                    }
                }
                "launchApp" -> {
                    val packageName = call.argument<String>("packageName")
                    if (packageName != null) {
                        val success = launchApp(packageName)
                        result.success(success)
                    } else {
                        result.error("INVALID_PACKAGE", "Package name is null", null)
                    }
                }
                "openUri" -> {
                    val uri = call.argument<String>("uri")
                    if (uri != null) {
                        result.success(openUri(uri))
                    } else {
                        result.error("INVALID_URI", "Uri is null", null)
                    }
                }
                "openAppInfo" -> {
                    val packageName = call.argument<String>("packageName")
                    if (packageName != null) {
                        result.success(openAppInfo(packageName))
                    } else {
                        result.error("INVALID_PACKAGE", "Package name is null", null)
                    }
                }
                "openAppNotificationSettings" -> {
                    val packageName = call.argument<String>("packageName")
                    if (packageName != null) {
                        result.success(openAppNotificationSettings(packageName))
                    } else {
                        result.error("INVALID_PACKAGE", "Package name is null", null)
                    }
                }
                "openChannelNotificationSettings" -> {
                    val packageName = call.argument<String>("packageName")
                    val channelId = call.argument<String>("channelId")
                    if (packageName != null && channelId != null) {
                        result.success(openChannelNotificationSettings(packageName, channelId))
                    } else {
                        result.error("INVALID_ARGUMENT", "Package name or channel ID is null", null)
                    }
                }
                "executeNotificationAction" -> {
                    val key = call.argument<String>("key")
                    if (key != null) {
                        val success = NotiHubNotificationService.executeNotificationAction(key)
                        result.success(success)
                    } else {
                        result.error("INVALID_KEY", "Notification key is null", null)
                    }
                }
                else -> {
                    result.notImplemented()
                }
            }
        }
    }

    private fun isNotificationServiceEnabled(): Boolean {
        return ListenerAccess.isEnabled(this)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // A newer activity may already have installed its own channel; leave it alone.
        val mine = ownChannel
        mine?.setMethodCallHandler(null)
        if (mine != null && NotiHubNotificationService.channel === mine) {
            NotiHubNotificationService.channel = null
            NotiHubNotificationService.dartReady = false
        }
        ownChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.hasExtra(SnoozeReminders.EXTRA_OPEN_TAB)) {
            flutterEngine?.dartExecutor?.binaryMessenger?.let {
                MethodChannel(it, CHANNEL).invokeMethod("openTab", null)
            }
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // Notification access is asked for in the app (a bottom sheet), so the
        // system screen is no longer opened here on every launch.
        // Request POST_NOTIFICATIONS permission for Android 13+
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), POST_NOTIFICATIONS_REQUEST_CODE)
            }
        }
        // Offer the battery setting once. Asking on every launch is a nag, and a
        // device with no such screen must not crash the app.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val prefs = getSharedPreferences("notihub_prefs", Context.MODE_PRIVATE)
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            if (!prefs.getBoolean("battery_prompted", false) && !pm.isIgnoringBatteryOptimizations(packageName)) {
                prefs.edit().putBoolean("battery_prompted", true).apply()
                try {
                    val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    intent.data = Uri.parse("package:" + packageName)
                    startActivity(intent)
                } catch (e: Exception) {
                    Log.e("MainActivity", "Battery optimization screen unavailable: ${e.message}")
                }
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        when (requestCode) {
            POST_NOTIFICATIONS_REQUEST_CODE -> {
                if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                    Log.d("MainActivity", "POST_NOTIFICATIONS permission granted")
                } else {
                    Log.w("MainActivity", "POST_NOTIFICATIONS permission denied")
                }
            }
        }
    }

    private fun launchApp(packageName: String): Boolean {
        Log.d("MainActivity", "=== LAUNCHING APP ===")
        Log.d("MainActivity", "Package name: $packageName")
        return try {
            val pm = packageManager

            // 1) Fast path: standard launcher intent
            val launchIntent = pm.getLaunchIntentForPackage(packageName)
            if (launchIntent != null) {
                launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                Log.d("MainActivity", "Starting activity via launch intent: $launchIntent")
                startActivity(launchIntent)
                Log.d("MainActivity", "Successfully launched app: $packageName")
                return true
            }

            Log.w("MainActivity", "No launch intent for $packageName — querying exported activities…")

            // 2) Fallback: find ANY exported activity in the package
            val queryIntent = Intent().apply { setPackage(packageName) }
            val activities = pm.queryIntentActivities(queryIntent, 0)
            val exported = activities.firstOrNull { it.activityInfo.exported }
            if (exported != null) {
                val fallbackIntent = Intent().apply {
                    setClassName(packageName, exported.activityInfo.name)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                Log.d("MainActivity", "Starting exported activity: ${exported.activityInfo.name}")
                startActivity(fallbackIntent)
                Log.d("MainActivity", "Successfully launched app via fallback activity: $packageName")
                return true
            }

            // 3) Last resort: open the app's Settings info page
            Log.w("MainActivity", "No exported activity for $packageName — falling back to app info page")
            try {
                val infoIntent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse("package:$packageName")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(infoIntent)
                Log.d("MainActivity", "Opened app info page for: $packageName")
                return true
            } catch (settingsEx: Exception) {
                Log.e("MainActivity", "Could not open app info page either: ${settingsEx.message}")
                return false
            }
        } catch (e: Exception) {
            Log.e("MainActivity", "Failed to launch app $packageName: ${e.message}")
            Log.e("MainActivity", "Exception details: ${e.stackTraceToString()}")
            false
        }
    }

    // Only web links and phone numbers from notification text are opened.
    private fun openUri(uriString: String): Boolean {
        return try {
            val uri = Uri.parse(uriString)
            val action = when (uri.scheme?.lowercase()) {
                "http", "https" -> Intent.ACTION_VIEW
                "tel" -> Intent.ACTION_DIAL
                else -> return false
            }
            startActivity(Intent(action, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (e: Exception) {
            Log.e("MainActivity", "Failed to open uri: ${e.message}")
            false
        }
    }

    private fun openAppInfo(packageName: String): Boolean {
        return try {
            val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (e: Exception) {
            Log.e("MainActivity", "Failed to open app info for $packageName: ${e.message}")
            false
        }
    }

    private fun openAppNotificationSettings(packageName: String): Boolean {
        return try {
            val intent = Intent().apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                action = Settings.ACTION_APP_NOTIFICATION_SETTINGS
                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                putExtra("app_package", packageName)
                putExtra("app_uid", packageManager.getApplicationInfo(packageName, 0).uid)
            }
            startActivity(intent)
            true
        } catch (e: Exception) {
            Log.e("MainActivity", "Failed to open notification settings for $packageName: ${e.message}")
            false
        }
    }

    private fun openChannelNotificationSettings(packageName: String, channelId: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val intent = Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    putExtra(Settings.EXTRA_CHANNEL_ID, channelId)
                }
                startActivity(intent)
                true
            } else {
                openAppNotificationSettings(packageName)
            }
        } catch (e: Exception) {
            Log.e("MainActivity", "Failed to open channel settings for $packageName/$channelId: ${e.message}")
            false
        }
    }

    private fun sendTestNotification(title: String, body: String): Boolean {
        Log.d("MainActivity", "=== SENDING TEST NOTIFICATION ===")
        Log.d("MainActivity", "Title: $title")
        Log.d("MainActivity", "Body: $body")
        
        // Check POST_NOTIFICATIONS permission for Android 13+
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
            Log.d("MainActivity", "POST_NOTIFICATIONS permission granted: $granted")
            if (!granted) {
                Log.e("MainActivity", "POST_NOTIFICATIONS permission not granted - cannot send notification")
                throw SecurityException("POST_NOTIFICATIONS permission not granted")
            }
        }
        
        try {
            val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            
            // Check if notification manager is available
            if (notificationManager == null) {
                Log.e("MainActivity", "NotificationManager is null")
                throw IllegalStateException("NotificationManager not available")
            }
            
            val channelId = "test_channel"
            val channelName = getString(R.string.test_channel_name)
            
            // Create notification channel for Android 8.0+
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val existingChannel = notificationManager.getNotificationChannel(channelId)
                if (existingChannel == null) {
                    val channel = NotificationChannel(channelId, channelName, NotificationManager.IMPORTANCE_HIGH)
                    channel.description = getString(R.string.test_channel_description)
                    channel.enableLights(true)
                    channel.enableVibration(true)
                    notificationManager.createNotificationChannel(channel)
                    Log.d("MainActivity", "Created notification channel: $channelId")
                } else {
                    Log.d("MainActivity", "Notification channel already exists: $channelId")
                }
            }
            
            // Create PendingIntent to open this app when notification is tapped
            val intent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("from_test_notification", true)
            }
            val pendingIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            } else {
                PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT)
            }
            
            // Build the notification with clear test identifier
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, channelId)
            } else {
                Notification.Builder(this)
            }
            
            // Ensure title has "Test" in it to pass through the filter
            val testTitle = if (!title.lowercase().contains("test")) {
                "Test: $title"
            } else {
                title
            }
            
            builder.setContentTitle(testTitle)
                .setContentText(body)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setAutoCancel(true)
                .setPriority(Notification.PRIORITY_HIGH)
                .setCategory(Notification.CATEGORY_MESSAGE) // Mark as a message to distinguish from system notifications
                .setContentIntent(pendingIntent) // Add tap action to open the app
            
            // Set additional properties for better visibility
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                builder.setVisibility(Notification.VISIBILITY_PUBLIC)
            }
            
            // Add extra data to help identify this as a test notification
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT) {
                val extras = android.os.Bundle()
                extras.putString("notification_type", "test")
                extras.putBoolean("is_test_notification", true)
                builder.setExtras(extras)
            }
            
            val notification = builder.build()
            val notificationId = System.currentTimeMillis().toInt() // Use timestamp as ID
            
            Log.d("MainActivity", "Attempting to notify with ID: $notificationId")
            Log.d("MainActivity", "Test notification title: $testTitle")
            Log.d("MainActivity", "Test notification has PendingIntent: ${pendingIntent != null}")
            notificationManager.notify(notificationId, notification)
            Log.d("MainActivity", "=== TEST NOTIFICATION SENT SUCCESSFULLY ===")
            
            return true
        } catch (e: Exception) {
            Log.e("MainActivity", "Failed to send test notification: ${e.message}")
            Log.e("MainActivity", "Exception type: ${e.javaClass.simpleName}")
            e.printStackTrace()
            throw e
        }
    }
}
