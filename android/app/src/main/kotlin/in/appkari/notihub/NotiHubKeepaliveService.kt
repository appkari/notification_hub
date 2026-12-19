package `in`.appkari.notihub

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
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
 */
class NotiHubKeepaliveService : Service() {

    companion object {
        private const val TAG = "NotiHubKeepalive"
        private const val CHANNEL_ID = "notihub_keepalive_channel"
        private const val NOTIFICATION_ID = 9998
        private const val PREFS_NAME = "notihub_prefs"
        private const val PREF_LISTENING_ENABLED = "pref_listening_enabled"
        private const val PREF_SAVED_COUNT = "pref_saved_count"
        private const val PREF_SAVED_PACKAGES = "pref_saved_packages"

        private const val MAX_ICONS = 8
        private const val ICON_PX = 72

        @Volatile private var savedCount = 0
        @Volatile private var savedPackages: List<String> = emptyList()
        @Volatile private var running = false
        @Volatile private var summaryLoaded = false

        /**
         * The count and icons are kept in memory and in preferences. After the app
         * process is killed or the device reboots this service can start before
         * Flutter runs, so it reads the last values instead of showing 0 and no icons.
         */
        private fun loadSummaryIfNeeded(context: Context) {
            if (summaryLoaded) return
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            savedCount = prefs.getInt(PREF_SAVED_COUNT, 0)
            savedPackages = prefs.getString(PREF_SAVED_PACKAGES, "")
                .orEmpty()
                .split(",")
                .filter { it.isNotBlank() }
            summaryLoaded = true
        }

        /** Updates the saved-count summary shown in the persistent notification. */
        fun updateSummary(context: Context, count: Int, packages: List<String>) {
            savedCount = count
            savedPackages = packages
            summaryLoaded = true
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putInt(PREF_SAVED_COUNT, count)
                .putString(PREF_SAVED_PACKAGES, packages.take(MAX_ICONS).joinToString(","))
                .apply()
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

            loadSummaryIfNeeded(context)
            val count = savedCount
            val text = when (count) {
                0 -> "Listening for notifications"
                1 -> "1 notification saved."
                else -> "$count notifications saved."
            }

            val view = RemoteViews(context.packageName, R.layout.notification_summary)
            view.setTextViewText(R.id.summary_text, text)
            view.removeAllViews(R.id.summary_icons)
            for (pkg in savedPackages.take(MAX_ICONS)) {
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
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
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

        fun wasListeningEnabled(context: Context): Boolean {
            return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(PREF_LISTENING_ENABLED, false)
        }
    }

    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "Keepalive service created")
        startForegroundWithNotification()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Re-post the foreground notification in case the service is restarted
        startForegroundWithNotification()
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        running = false
        Log.d(TAG, "Keepalive service destroyed")
        super.onDestroy()
    }

    private fun startForegroundWithNotification() {
        ensureChannel()
        running = true
        startForeground(NOTIFICATION_ID, buildNotification(this))
        Log.d(TAG, "Foreground notification posted")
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
