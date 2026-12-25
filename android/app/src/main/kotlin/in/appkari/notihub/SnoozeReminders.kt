package `in`.appkari.notihub

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

/**
 * The reminder posted when a snooze ends. The alarm is inexact (no extra
 * permission), so Android may deliver it a few minutes late while idle. Alarms
 * are lost on reboot and app update, so each one is also kept in preferences
 * and set again then.
 */
object SnoozeReminders {
    const val EXTRA_OPEN_TAB = "open_tab"
    const val TAB_SNOOZED = "snoozed"
    private const val TAG = "NotiHubSnooze"
    private const val CHANNEL_ID = "notihub_snooze_channel"
    // Posted under a tag, so the id cannot collide with other notifications.
    private const val NOTIFICATION_TAG = "snooze"
    private const val PREFS_NAME = "notihub_snooze_reminders"
    private const val EXTRA_ID = "id"

    fun schedule(context: Context, id: Int, atMs: Long, appName: String) {
        prefs(context).edit().putString(id.toString(), "$atMs\n$appName").apply()
        setAlarm(context, id, atMs)
    }

    fun cancel(context: Context, id: Int) {
        prefs(context).edit().remove(id.toString()).apply()
        alarms(context).cancel(alarmIntent(context, id))
        manager(context).cancel(NOTIFICATION_TAG, id)
    }

    /** Sets every pending alarm again; one that is overdue fires at once. */
    fun rescheduleAll(context: Context) {
        for ((key, value) in prefs(context).all) {
            val id = key.toIntOrNull() ?: continue
            val atMs = (value as? String)?.substringBefore('\n')?.toLongOrNull() ?: continue
            setAlarm(context, id, atMs)
        }
    }

    fun post(context: Context, id: Int) {
        val stored = prefs(context).getString(id.toString(), null) ?: return
        prefs(context).edit().remove(id.toString()).apply()
        val appName = stored.substringAfter('\n', "")
        val manager = manager(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            manager.getNotificationChannel(CHANNEL_ID) == null
        ) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Snooze reminders", NotificationManager.IMPORTANCE_DEFAULT)
                    .apply { description = "Tells you when something you snoozed is back" },
            )
        }
        val tap = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_OPEN_TAB, TAB_SNOOZED)
        }
        val pending = PendingIntent.getActivity(
            context,
            id,
            tap,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        // Only the app name: the text may be private and this shows on the lock screen.
        builder
            .setContentTitle("Snooze ended")
            .setContentText(
                if (appName.isEmpty()) "A notification is back" else "A $appName notification is back",
            )
            .setSmallIcon(R.drawable.ic_stat_bell)
            .setContentIntent(pending)
            .setAutoCancel(true)
        try {
            manager.notify(NOTIFICATION_TAG, id, builder.build())
        } catch (e: Exception) {
            Log.e(TAG, "Could not post the snooze reminder: ${e.message}")
        }
    }

    private fun setAlarm(context: Context, id: Int, atMs: Long) {
        try {
            alarms(context).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMs, alarmIntent(context, id))
        } catch (e: Exception) {
            Log.e(TAG, "Could not set the snooze alarm: ${e.message}")
        }
    }

    private fun alarmIntent(context: Context, id: Int): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            id,
            Intent(context, SnoozeReminderReceiver::class.java).putExtra(EXTRA_ID, id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private fun alarms(context: Context) =
        context.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    private fun manager(context: Context) =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    fun idOf(intent: Intent): Int = intent.getIntExtra(EXTRA_ID, -1)
}

class SnoozeReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = SnoozeReminders.idOf(intent)
        if (id >= 0) SnoozeReminders.post(context, id)
    }
}
