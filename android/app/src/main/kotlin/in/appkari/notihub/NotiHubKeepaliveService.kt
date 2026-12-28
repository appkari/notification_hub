package `in`.appkari.notihub

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.os.IBinder
import android.util.Log
import android.widget.RemoteViews

/**
 * A minimal foreground service whose only purpose is to keep the app process alive.
 *
 * Android can kill background processes under memory pressure. By running a foreground
 * service with a persistent (but silent, low-priority) notification, we prevent the OS
 * from terminating the process, which would otherwise also kill the
 * [NotiHubNotificationService].
 *
 * Lifecycle:
 * - Started when Flutter enables listening.
 * - Stopped when Flutter disables listening.
 * - Re-started after boot only if listening was enabled before reboot.
 * - Re-started by the listener when it reconnects or gets a post and this service is down.
 */
class NotiHubKeepaliveService : Service() {

    companion object {
        private const val TAG = "NotiHubKeepalive"
        private const val CHANNEL_ID = "notihub_keepalive_channel"
        private const val NOTIFICATION_ID = 9998
        private const val NEW_APP_CHANNEL_ID = "notihub_new_apps_channel"
        private const val NEW_APP_NOTIFICATION_BASE = 20000
        private const val PREFS_NAME = "notihub_prefs"
        private const val PREF_LISTENING_ENABLED = "pref_listening_enabled"
        private const val PREF_KEEPALIVE_ENABLED = "pref_keepalive_enabled"
        private const val PREF_SAVED_COUNT = "pref_saved_count"
        private const val PREF_SAVED_PACKAGES = "pref_saved_packages"
        private const val PREF_PENDING_POSTS = "pref_pending_posts"

        private const val MAX_ICONS = 8
        private const val ICON_PX = 72

        @Volatile private var savedCount = 0
        @Volatile private var savedPackages: List<String> = emptyList()
        @Volatile private var running = false
        @Volatile private var summaryLoaded = false
        // Posts queued while the app was closed (see SummaryContent).
        @Volatile private var pendingPosts: List<String> = emptyList()
        private val summaryLock = Any()

        /**
         * The count and icons are kept in memory and in preferences. After the app
         * process is killed or the device reboots this service can start before
         * Flutter runs, so it reads the last values instead of showing 0 and no icons.
         */
        private fun loadSummaryIfNeeded(context: Context) = synchronized(summaryLock) {
            if (summaryLoaded) return
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            savedCount = prefs.getInt(PREF_SAVED_COUNT, 0)
            savedPackages = prefs.getString(PREF_SAVED_PACKAGES, "")
                .orEmpty()
                .split(",")
                .filter { it.isNotBlank() }
            pendingPosts = prefs.getString(PREF_PENDING_POSTS, "")
                .orEmpty()
                .split(",")
                .filter { it.isNotBlank() }
            summaryLoaded = true
        }

        /**
         * The app's own count and icons of what it has saved. It replaces anything
         * the listener added while the app was closed.
         */
        fun updateSummary(context: Context, count: Int, packages: List<String>) {
            synchronized(summaryLock) {
                savedCount = count
                savedPackages = packages
                pendingPosts = emptyList()
                summaryLoaded = true
                context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .putInt(PREF_SAVED_COUNT, count)
                    .putString(PREF_SAVED_PACKAGES, packages.take(MAX_ICONS).joinToString(","))
                    .remove(PREF_PENDING_POSTS)
                    .apply()
                repost(context)
            }
        }

        /** A post queued for the app while it was not running. */
        fun addPendingPost(context: Context, packageName: String, key: String) {
            synchronized(summaryLock) {
                loadSummaryIfNeeded(context)
                val next = SummaryContent.withPost(pendingPosts, packageName, key)
                // Progress updates of the same notification change nothing shown.
                if (next == pendingPosts) return
                pendingPosts = next
                context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .putString(PREF_PENDING_POSTS, pendingPosts.joinToString(","))
                    .apply()
                repost(context)
            }
        }

        private fun repost(context: Context) {
            if (!running) return
            try {
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.notify(NOTIFICATION_ID, buildNotification(context))
            } catch (e: Exception) {
                Log.e(TAG, "Failed to update summary notification: ${e.message}")
            }
        }

        private fun iconBitmap(context: Context, packageName: String): Bitmap? {
            return try {
                val drawable = context.packageManager.getApplicationIcon(packageName)
                val bitmap = Bitmap.createBitmap(ICON_PX, ICON_PX, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bitmap)
                drawable.setBounds(0, 0, ICON_PX, ICON_PX)
                drawable.draw(canvas)
                bitmap
            } catch (e: Exception) {
                null
            }
        }

        private fun buildNotification(context: Context): Notification {
            val tapIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val pendingIntent = PendingIntent.getActivity(context, 0, tapIntent, pendingFlags)

            // Android 14 lets the user swipe away even an ongoing notification.
            // Starting the service again puts it back (see onStartCommand).
            val restoreIntent = PendingIntent.getService(
                context,
                0,
                Intent(context, NotiHubKeepaliveService::class.java),
                pendingFlags,
            )

            loadSummaryIfNeeded(context)
            val pending = pendingPosts
            val text = SummaryContent.text(SummaryContent.count(savedCount, pending))

            val view = RemoteViews(context.packageName, R.layout.notification_summary)
            view.setTextViewText(R.id.summary_text, text)
            view.removeAllViews(R.id.summary_icons)
            for (pkg in SummaryContent.packages(savedPackages, pending, MAX_ICONS)) {
                val bitmap = iconBitmap(context, pkg) ?: continue
                val iconView = RemoteViews(context.packageName, R.layout.notification_summary_icon)
                iconView.setImageViewBitmap(R.id.summary_icon, bitmap)
                view.addView(R.id.summary_icons, iconView)
            }

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }

            builder
                .setContentTitle("Notification Hub")
                .setContentText(text)
                .setSmallIcon(R.drawable.ic_stat_bell)
                .setContentIntent(pendingIntent)
                .setDeleteIntent(restoreIntent)
                .setOngoing(true)
                .setAutoCancel(false)
                .setShowWhen(true)
                .setCustomContentView(view)
                .setStyle(Notification.DecoratedCustomViewStyle())

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                builder.setVisibility(Notification.VISIBILITY_SECRET)
            }
            return builder.build()
        }

        fun start(context: Context) {
            val intent = Intent(context, NotiHubKeepaliveService::class.java)
            // Android 12+ refuses to start a foreground service from the background
            // in some cases. That must not crash the app.
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                Log.e(TAG, "Could not start the keepalive service: ${e.message}")
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, NotiHubKeepaliveService::class.java))
        }

        fun setListeningEnabled(context: Context, enabled: Boolean) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(PREF_LISTENING_ENABLED, enabled)
                .apply()
        }

        /** The optional "keep the app alive" setting. On until the user turns it off. */
        fun isKeepaliveEnabled(context: Context): Boolean {
            return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(PREF_KEEPALIVE_ENABLED, true)
        }

        /** Stores the setting and starts or stops the service to match. */
        fun setKeepaliveEnabled(context: Context, enabled: Boolean) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(PREF_KEEPALIVE_ENABLED, enabled)
                .apply()
            syncRunning(context)
        }

        /** Starts the service only when listening and the setting are both on, else stops it. */
        fun syncRunning(context: Context) {
            if (KeepalivePolicy.shouldRun(wasListeningEnabled(context), isKeepaliveEnabled(context))) {
                start(context)
            } else {
                stop(context)
            }
        }

        /**
         * Starts the service again if it is wanted but not running. Android can kill the
         * process and later reconnect only the listener, without the app being opened.
         */
        fun ensureRunning(context: Context) {
            if (KeepalivePolicy.shouldStart(
                    running,
                    wasListeningEnabled(context),
                    isKeepaliveEnabled(context),
                )
            ) {
                start(context)
            }
        }

        fun wasListeningEnabled(context: Context): Boolean {
            return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(PREF_LISTENING_ENABLED, false)
        }
    }

    private var packageAddedReceiver: BroadcastReceiver? = null

    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "Keepalive service created")
        startForegroundWithNotification()
        registerPackageAddedReceiver()
    }

    /**
     * Posts a quiet notification when a new app is installed, so the user can
     * choose in Notification Hub whether to track it. Manifest receivers do not
     * get this broadcast any more, so it is registered here while the service
     * runs. Updates of an existing app and system apps are ignored.
     */
    private fun registerPackageAddedReceiver() {
        if (packageAddedReceiver != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action != Intent.ACTION_PACKAGE_ADDED) return
                if (intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)) return
                val pkg = intent.data?.schemeSpecificPart ?: return
                if (pkg.startsWith("in.appkari.notihub")) return
                postNewAppNotification(context, pkg)
            }
        }
        val filter = IntentFilter(Intent.ACTION_PACKAGE_ADDED).apply { addDataScheme("package") }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(receiver, filter)
            }
            packageAddedReceiver = receiver
        } catch (e: Exception) {
            Log.e(TAG, "Could not register the new app receiver: ${e.message}")
        }
    }

    private fun postNewAppNotification(context: Context, pkg: String) {
        try {
            val pm = context.packageManager
            // Only apps the user can open (skips services and libraries).
            if (pm.getLaunchIntentForPackage(pkg) == null) return
            val label = pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                manager.getNotificationChannel(NEW_APP_CHANNEL_ID) == null
            ) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        NEW_APP_CHANNEL_ID,
                        "New apps",
                        NotificationManager.IMPORTANCE_LOW,
                    ).apply { description = "Asks whether to track a newly installed app" },
                )
            }
            val tap = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val pending = PendingIntent.getActivity(context, pkg.hashCode(), tap, flags)
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, NEW_APP_CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            builder
                .setContentTitle("New app: $label")
                .setContentText("Tap to choose whether Notification Hub tracks it")
                .setSmallIcon(R.drawable.ic_stat_bell)
                .setContentIntent(pending)
                .setAutoCancel(true)
            manager.notify(NEW_APP_NOTIFICATION_BASE + (pkg.hashCode() and 0xFFFF), builder.build())
        } catch (e: Exception) {
            Log.e(TAG, "Could not post the new app notification: ${e.message}")
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Re-post the foreground notification in case the service is restarted
        startForegroundWithNotification()
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        packageAddedReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (e: Exception) {
                Log.e(TAG, "Could not unregister the new app receiver: ${e.message}")
            }
        }
        packageAddedReceiver = null
        running = false
        Log.d(TAG, "Keepalive service destroyed")
        super.onDestroy()
    }

    private fun startForegroundWithNotification() {
        ensureChannel()
        try {
            startForeground(NOTIFICATION_ID, buildNotification(this))
            running = true
            Log.d(TAG, "Foreground notification posted")
        } catch (e: Exception) {
            Log.e(TAG, "Could not go to the foreground: ${e.message}")
            running = false
            stopSelf()
        }
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Notification Hub Active",
                    NotificationManager.IMPORTANCE_MIN, // Silent, no heads-up
                ).apply {
                    description = "Keeps the notification listener running in the background"
                    setShowBadge(false)
                    enableLights(false)
                    enableVibration(false)
                    setSound(null, null)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }
}
