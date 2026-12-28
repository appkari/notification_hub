package `in`.appkari.notihub

import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import android.util.Log
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build.VERSION_CODES

class NotiHubNotificationService : NotificationListenerService() {
    companion object {
        @Volatile var channel: MethodChannel? = null
        // True only while a live Dart handler is attached. The activity clears it
        // when its engine goes away; Dart sets it by calling drainPendingEvents.
        @Volatile var dartReady: Boolean = false
        private val queueLock = Any()
        private var queue: PendingEventQueue? = null

        fun pendingQueue(context: Context): PendingEventQueue = synchronized(queueLock) {
            queue ?: PendingEventQueue(
                java.io.File(context.applicationContext.filesDir, PendingEventQueue.FILE_NAME),
                onDropped = { n -> Log.w("NotiHubService", "Pending queue is full: dropped $n queued events") },
            ).also { queue = it }
        }

        /** Which icons the current Dart side already has (it keeps its own cache per package). */
        val iconsSent = IconSendPolicy()

        // Label, icon and channel lookups run here, not on the main thread. One
        // thread handles posts and removals in the order they arrive, so the events
        // of a tray key stay in order.
        private val worker: Handler by lazy {
            val thread = android.os.HandlerThread("notihub-capture")
            thread.start()
            Handler(thread.looper)
        }

        private fun isLive(): Boolean = channel != null && dartReady

        /**
         * Stores the event first (it gets its seq), then tells a live Dart side to
         * fetch it. Dart acknowledges only after it saved the event, so nothing is
         * lost between the listener and the database: what was not acknowledged is
         * sent again when Dart next starts. The queue keeps no icons, so an icon
         * (put in the event only when [iconsSent] asked for it) goes along with the
         * signal.
         *
         * With [confirmDurable], and no live Dart side, the call waits until the
         * event is in the queue file, and the result says whether it is (see
         * [Delivery]). Only for a caller that removes the notification next; it
         * blocks, so call it from the capture worker.
         */
        fun deliver(
            context: Context,
            method: String,
            data: Map<String, Any?>,
            confirmDurable: Boolean = false,
        ): Delivery {
            // Work that was waiting on the worker when capture was stopped must not
            // reach the queue the stop just cleared.
            if (!isListening) return Delivery.NOT_QUEUED
            val ch = channel
            val live = ch != null && dartReady
            val event = HashMap<String, Any?>(data)
            event["live"] = live
            val queue = pendingQueue(context)
            if (ClosedAppRemoval.waitsForDurableWrite(live, confirmDurable)) {
                // Marked removedNatively: the caller removes the notification next, so
                // the queue keeps this line until the app acknowledges it.
                val written = queue.appendAndWait(event, method, removedNatively = true)
                return ClosedAppRemoval.outcome(live, confirmDurable, written)
            }
            queue.append(event, method)
            if (!live || ch == null) return ClosedAppRemoval.outcome(false, confirmDurable, false)
            var sentIcon: String? = null
            var args: Map<String, Any?>? = null
            if (method == PendingEventQueue.POST_METHOD) {
                val pkg = data["packageName"] as? String
                val icon = data["iconData"] as? String
                val version = data["iconVersion"] as? String
                if (pkg != null && icon != null && version != null) {
                    iconsSent.markSent(pkg, version)
                    sentIcon = pkg
                    args = mapOf("icons" to mapOf(pkg to icon))
                }
            }
            // Flutter channel calls belong on the platform (main) thread, and this
            // runs on the capture worker.
            Handler(Looper.getMainLooper()).post {
                try {
                    ch.invokeMethod("pendingEventsAvailable", args)
                } catch (e: Exception) {
                    // The event is queued; the next drain finds it.
                    sentIcon?.let { iconsSent.forget(it) }
                    Log.w("NotiHubService", "Could not signal Dart: ${e.message}")
                }
            }
            return Delivery.LIVE
        }
        var instance: NotiHubNotificationService? = null
        // The "remove from the shade" setting. While the app runs it decides what to
        // remove: it asks for a removal (removeSavedFromTray) after it stored a
        // notification. While the app is closed the listener removes what the app
        // would keep, once it is durably queued (see ClosedAppRemoval). The value is
        // also used to tell a real change from off to on from the app re-sending the
        // same value at every start. Until a value was ever stored there is none, and
        // that counts as off.
        private const val TRAY_PREFS = "notihub_tray"
        private const val TRAY_KEY = "removeFromTray"

        /** The stored setting, or null when the app never sent one (treated as off). */
        fun removeFromTraySetting(context: Context): Boolean? {
            val prefs = context.getSharedPreferences(TRAY_PREFS, Context.MODE_PRIVATE)
            return if (prefs.contains(TRAY_KEY)) prefs.getBoolean(TRAY_KEY, false) else null
        }

        // The user's enabled hide rules, mirrored by the app at every start and every
        // rule change, so the listener can tell what the app would keep while the app
        // is closed (see ClosedAppRemoval). Null means missing or unreadable: then
        // nothing is removed on the listener's own.
        private const val RULES_PREFS = "notihub_rules"
        private const val RULES_KEY = "ignoreRules"
        private const val RULES_PENDING_KEY = "rulesPending"
        @Volatile private var rulesMirror: IgnoreRulesMirror? = null

        private fun ignoreRulesMirror(context: Context): IgnoreRulesMirror {
            rulesMirror?.let { return it }
            return synchronized(queueLock) {
                rulesMirror ?: IgnoreRulesMirror(object : IgnoreRulesMirror.Store {
                    private val prefs = context.applicationContext
                        .getSharedPreferences(RULES_PREFS, Context.MODE_PRIVATE)

                    override fun readRules(): String? = prefs.getString(RULES_KEY, null)
                    override fun readPending(): Boolean = prefs.getBoolean(RULES_PENDING_KEY, false)
                    override fun write(rulesJson: String?, pending: Boolean) {
                        val edit = prefs.edit().putBoolean(RULES_PENDING_KEY, pending)
                        if (rulesJson == null) edit.remove(RULES_KEY) else edit.putString(RULES_KEY, rulesJson)
                        edit.apply()
                    }
                }).also { rulesMirror = it }
            }
        }

        /**
         * Stores the mirrored rules (a JSON array, see [IgnoreRules.parse]). Returns
         * false when they cannot be read; they are then forgotten and nothing is
         * removed on the listener's own until a good push.
         */
        fun setIgnoreRules(context: Context, json: String?): Boolean =
            ignoreRulesMirror(context).set(json)

        /** The app is about to change its rules; see [IgnoreRulesMirror.markPending]. */
        fun markIgnoreRulesPending(context: Context) = ignoreRulesMirror(context).markPending()

        /**
         * Stores the setting. Only a change from off to on sweeps the tray: every
         * notification in it is queued for the app, which saves them and then
         * removes the ones it kept. Returns true when a sweep ran.
         */
        fun setRemoveFromTray(context: Context, remove: Boolean): Boolean {
            val prefs = context.getSharedPreferences(TRAY_PREFS, Context.MODE_PRIVATE)
            val previous = if (prefs.contains(TRAY_KEY)) prefs.getBoolean(TRAY_KEY, false) else null
            prefs.edit().putBoolean(TRAY_KEY, remove).apply()
            val service = instance
            val sweep = TraySweepPolicy.shouldSweep(previous, remove, isListening, service != null)
            // Off the main thread: the sweep waits on the capture worker for every
            // notification in the shade, and a full shade could reach the ANR limit.
            if (sweep && service != null) {
                sweepExecutor.execute {
                    try {
                        service.sweepTrayIntoApp()
                    } catch (e: Exception) {
                        Log.e("NotiHubService", "Tray sweep failed: ${e.message}")
                    }
                }
            }
            return sweep
        }
        // The "stopped" notice waits for the listener to stay away for a while. The policy
        // runs on SystemClock.elapsedRealtime() on purpose: unlike uptimeMillis, which
        // Handler.postDelayed uses and which pauses in deep sleep, it keeps counting, and a
        // wall-clock change cannot make it forget a stop. Because elapsed time is never less
        // than uptime, the policy has always waited at least as long as the delayed runnable
        // when it fires, so the notice cannot be missed. A process kill inside the wait
        // loses the notice (the state is in memory), as a kill never ran onDestroy before.
        // The handler and policy live here, not on the instance, because the system
        // destroys the service and a new instance reconnects.
        private val stoppedNoticePolicy = StoppedNoticePolicy()
        private val noticeHandler = Handler(Looper.getMainLooper())
        private var stoppedNoticeRunnable: Runnable? = null
        private const val STOPPED_NOTICE_ID = 1001

        private fun cancelStoppedNotice() {
            stoppedNoticePolicy.onConnected()
            stoppedNoticeRunnable?.let { noticeHandler.removeCallbacks(it) }
            stoppedNoticeRunnable = null
        }

        private fun scheduleStoppedNotice(context: Context) {
            val appContext = context.applicationContext
            stoppedNoticePolicy.onStopped(SystemClock.elapsedRealtime())
            stoppedNoticeRunnable?.let { noticeHandler.removeCallbacks(it) }
            val runnable = Runnable {
                stoppedNoticeRunnable = null
                // Access may have been turned off during the wait.
                if (stoppedNoticePolicy.shouldShow(SystemClock.elapsedRealtime()) &&
                    ListenerAccess.isEnabled(appContext)
                ) {
                    stoppedNoticePolicy.onShown()
                    postStoppedNotice(appContext)
                } else {
                    stoppedNoticePolicy.onConnected()
                }
            }
            stoppedNoticeRunnable = runnable
            noticeHandler.postDelayed(runnable, stoppedNoticePolicy.delayMs)
        }

        private fun postStoppedNotice(context: Context) {
            try {
                val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                val channelId = "notihub_service_channel"
                val channelName = context.getString(R.string.service_channel_name)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val channel = NotificationChannel(channelId, channelName, NotificationManager.IMPORTANCE_DEFAULT)
                    notificationManager.createNotificationChannel(channel)
                }
                val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Notification.Builder(context, channelId)
                } else {
                    Notification.Builder(context)
                }
                builder.setContentTitle(context.getString(R.string.service_stopped_title))
                    .setContentText(context.getString(R.string.service_stopped_message))
                    .setSmallIcon(android.R.drawable.ic_dialog_alert) // Use a generic system icon for now
                    .setAutoCancel(true)
                notificationManager.notify(STOPPED_NOTICE_ID, builder.build())
            } catch (e: Exception) {
                Log.e("NotiHubService", "Could not post the stopped notice: ${e.message}")
            }
        }

        @Volatile var isListening: Boolean = false // Controls forwarding to Flutter
        // Removals this service starts. See ProgrammaticRemovals for why a key is only
        // tracked when the notification can really be removed, and why it expires.
        private val programmaticRemovals = ProgrammaticRemovals()
        // Store PendingIntents by notification key for later execution
        // Used from the main thread and the capture worker.
        private val pendingIntents: MutableMap<String, android.app.PendingIntent?> =
            java.util.Collections.synchronizedMap(LinkedHashMap())

        // Debounce support. The first post of a tray key is sent at once; later
        // updates of it wait for a timer and the newest one is sent. See PostDebouncer.
        private val debounceHandler = Handler(Looper.getMainLooper())
        private val pendingRunnables = mutableMapOf<String, Runnable>()
        private val debouncer = PostDebouncer<StatusBarNotification>()
        private const val DEBOUNCE_MS = 300L
        private const val UNSNOOZE_MS = 1L
        private const val MAX_PENDING_INTENTS = 300
        private const val WORKER_WAIT_MS = 5000L
        // One sweep at a time, never on the main thread.
        private val sweepExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()
        private const val ICON_PX = 96

        // Apps and channels the user excluded. Their notifications are never saved,
        // so they must also be left alone in the system tray. Kept in preferences
        // so it still holds after a reboot, before the app has been opened.
        @Volatile private var excludedApps: Set<String> = emptySet()
        @Volatile private var excludedChannels: Set<String> = emptySet()
        @Volatile private var exclusionsLoaded = false
        private const val EXCLUSIONS_PREFS = "notihub_exclusions"

        fun setExclusions(context: Context, apps: Set<String>, channels: Set<String>) {
            excludedApps = apps
            excludedChannels = channels
            exclusionsLoaded = true
            context.getSharedPreferences(EXCLUSIONS_PREFS, Context.MODE_PRIVATE).edit()
                .putStringSet("apps", apps)
                .putStringSet("channels", channels)
                .apply()
        }

        private fun loadExclusions(context: Context) {
            if (exclusionsLoaded) return
            val prefs = context.getSharedPreferences(EXCLUSIONS_PREFS, Context.MODE_PRIVATE)
            excludedApps = prefs.getStringSet("apps", emptySet())?.toSet() ?: emptySet()
            excludedChannels = prefs.getStringSet("channels", emptySet())?.toSet() ?: emptySet()
            exclusionsLoaded = true
        }

        private fun isTestNotification(sbn: StatusBarNotification): Boolean = try {
            sbn.notification.extras?.getBoolean(ExclusionPolicy.TEST_EXTRA, false) == true
        } catch (e: Exception) {
            false
        }

        private fun isExcluded(sbn: StatusBarNotification): Boolean {
            val channelId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                sbn.notification.channelId
            } else {
                null
            }
            // Only the "Send test notification" one of this app gets through.
            val isTest = isTestNotification(sbn)
            return ExclusionPolicy.isExcluded(
                sbn.packageName, channelId, isTest, instance?.packageName, excludedApps, excludedChannels,
            )
        }

        // Summaries the app asked to remove while their group still had members.
        private val waitingSummaries: MutableSet<String> =
            java.util.Collections.newSetFromMap(java.util.concurrent.ConcurrentHashMap<String, Boolean>())

        private fun groupEntry(sbn: StatusBarNotification) = GroupSummaryPolicy.Entry(
            sbn.key,
            sbn.groupKey,
            (sbn.notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0,
        )

        /** True when removing [sbn] would take other notifications with it. */
        private fun holdsGroup(sbn: StatusBarNotification): Boolean {
            val active = try {
                instance?.activeNotifications?.map { groupEntry(it) }
            } catch (e: Exception) {
                null
            } ?: return false
            val waits = GroupSummaryPolicy.mustWait(groupEntry(sbn), active)
            if (waits) waitingSummaries.add(sbn.key)
            return waits
        }

        /** Removes waiting summaries whose last group member has now gone. */
        private fun releaseWaitingSummaries(removed: StatusBarNotification) {
            waitingSummaries.remove(removed.key)
            if (waitingSummaries.isEmpty()) return
            val active = try {
                instance?.activeNotifications ?: return
            } catch (e: Exception) {
                return
            }
            for (sbn in active) {
                if (sbn.groupKey != removed.groupKey || sbn.key == removed.key) continue
                if (sbn.key !in waitingSummaries) continue
                val others = active.filter { it.key != removed.key }.map { groupEntry(it) }
                if (!GroupSummaryPolicy.mustWait(groupEntry(sbn), others)) {
                    waitingSummaries.remove(sbn.key)
                    removeSavedFromTray(sbn.key)
                }
            }
        }

        /**
         * Tracks [key] as removed by us only when it is in the tray and Android lets a
         * listener remove it. Returns whether it was tracked; when false, do not cancel
         * (no removal callback would come). [known] is the notification when the caller
         * already has it.
         */
        private fun markProgrammatic(key: String, known: StatusBarNotification? = null): Boolean {
            val sbn = known ?: try {
                instance?.activeNotifications?.firstOrNull { it.key == key }
            } catch (e: Exception) {
                null
            }
            val removable = sbn != null && sbn.isClearable && instance?.canRemove(sbn) == true
            return programmaticRemovals.markIfRemovable(key, removable)
        }

        /**
         * Removes a notification from the tray after the app saved it. Unlike
         * [removeNotificationByKey] it keeps the stored tap action (tapping the saved
         * item still opens the source app), and it does nothing for a notification
         * that is no longer in the tray or that Android does not let us remove, so no
         * key is left marked as removed by us. Returns whether it was removed.
         */
        fun removeSavedFromTray(key: String, queuedPostTime: Long? = null): Boolean {
            val service = instance ?: return false
            val sbn = try {
                service.activeNotifications?.firstOrNull { it.key == key }
            } catch (e: Exception) {
                null
            } ?: return false
            // With [queuedPostTime], only the post that was queued: a newer version
            // of the key is not stored yet and must stay.
            if (queuedPostTime != null && !ClosedAppRemoval.isSamePost(queuedPostTime, sbn.postTime)) {
                return false
            }
            if (holdsGroup(sbn)) return false
            if (!markProgrammatic(key, sbn)) return false
            try {
                service.cancelNotification(key)
            } catch (e: Exception) {
                programmaticRemovals.unmark(key)
                return false
            }
            return true
        }

        fun removeNotificationByKey(key: String) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                // A notification Android will not let us remove stays, with its tap action.
                val summary = try {
                    instance?.activeNotifications?.firstOrNull { it.key == key }
                } catch (e: Exception) {
                    null
                }
                if (summary != null && holdsGroup(summary)) return
                if (markProgrammatic(key)) {
                    pendingIntents.remove(key)
                    try {
                        instance?.cancelNotification(key)
                    } catch (e: Exception) {
                        programmaticRemovals.unmark(key)
                    }
                }
            }
        }

        // Execute the original notification's PendingIntent
        fun executeNotificationAction(key: String): Boolean {
            Log.d("NotiHubService", "Attempting to execute notification action for key: $key")
            val pendingIntent = pendingIntents[key]
            return if (pendingIntent != null) {
                try {
                    Log.d("NotiHubService", "PendingIntent found, executing...")
                    // Android 14+ blocks an activity start from a PendingIntent sent
                    // by a background app unless the sender opts in. The user just
                    // tapped a saved notification, so opening the source app is wanted.
                    val sender = instance?.applicationContext
                    if (sender != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        val options = android.app.ActivityOptions.makeBasic()
                            .setPendingIntentBackgroundActivityStartMode(
                                android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED,
                            )
                        pendingIntent.send(sender, 0, null, null, null, null, options.toBundle())
                    } else {
                        pendingIntent.send()
                    }
                    Log.d("NotiHubService", "PendingIntent executed successfully for key: $key")
                    true
                } catch (e: Exception) {
                    if (e is android.app.PendingIntent.CanceledException) pendingIntents.remove(key)
                    Log.e("NotiHubService", "Failed to execute notification action for key $key: ${e.message}")
                    Log.e("NotiHubService", "Exception details: ${e.stackTraceToString()}")
                    false
                }
            } else {
                Log.w("NotiHubService", "No PendingIntent found for notification key: $key")
                Log.d("NotiHubService", "Available keys in pendingIntents: ${pendingIntents.keys}")
                false
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        Log.d("NotiHubService", "Service created")
        instance = this
        // After a reboot or a process restart the Flutter side has not run yet, so
        // restore the saved choice instead of dropping everything until the app opens.
        if (!isListening) {
            isListening = NotiHubKeepaliveService.wasListeningEnabled(applicationContext)
        }
        // Do NOT start as a foreground service. Let the system manage this service.
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        NotiHubKeepaliveService.ensureRunning(applicationContext)
        // Access is on and working, so any "stopped" notice is out of date.
        cancelStoppedNotice()
        try {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(STOPPED_NOTICE_ID)
        } catch (e: Exception) {
            Log.e("NotiHubService", "Could not clear the stopped notice: ${e.message}")
        }
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        // The system dropped the binding (task killers, access toggled). Ask for it
        // back. If access was turned off this does nothing.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            try {
                requestRebind(ComponentName(this, NotiHubNotificationService::class.java))
            } catch (e: Exception) {
                Log.e("NotiHubService", "Rebind request failed: ${e.message}")
            }
        }
    }

    override fun onDestroy() {
        Log.d("NotiHubService", "Service destroyed")
        super.onDestroy()
        if (instance == this) {
            instance = null
        }
        // Only warn when access is still on, which means the system killed the
        // service. If the user turned access off, or the app was updated, this
        // was not a failure and no notice is shown.
        val stillEnabled = ListenerAccess.isEnabled(this)
        if (!stillEnabled) return
        // A normal unbind and rebind is not a failure: the notice is shown only if
        // the listener has not reconnected within the grace period.
        scheduleStoppedNotice(this)
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        Log.d("NotiHubService", "=== NOTIFICATION RECEIVED ===")
        Log.d("NotiHubService", "Package: ${sbn.packageName}")
        Log.d("NotiHubService", "ID: ${sbn.id}, Tag: ${sbn.tag}, Key: ${sbn.key}")
        Log.d("NotiHubService", "Time: ${System.currentTimeMillis()}")
        if (channel == null) {
            Log.d("NotiHubService", "MethodChannel is null, cannot send to Flutter")
        } else {
            Log.d("NotiHubService", "MethodChannel is set, sending to Flutter")
        }
        if (!isListening) {
            Log.d("NotiHubService", "isListening is false, not forwarding notification to Flutter")
            return
        }
        // Retries a start that was refused or a service stopped since the listener connected.
        NotiHubKeepaliveService.ensureRunning(applicationContext)
        loadExclusions(applicationContext)
        if (isExcluded(sbn)) {
            // Excluded by the user: not saved, and not removed from the tray either.
            Log.d("NotiHubService", "Excluded app or channel, leaving it alone: ${sbn.packageName}")
            return
        }

        // The first post of a key is sent at once, so an app that posts and removes
        // a notification within the debounce window (an OTP or call app) is still
        // saved. Later updates of the same key are debounced and the newest wins.
        // This keeps rapid-fire updates (e.g. download/install progress) from
        // flooding the Flutter side and causing UI jank.
        val notifKey = sbn.key
        pendingRunnables.remove(notifKey)?.let { debounceHandler.removeCallbacks(it) }
        if (debouncer.onPost(notifKey, sbn)) {
            forwardSafely(sbn)
        } else {
            val runnable = Runnable {
                pendingRunnables.remove(notifKey)
                val latestSbn = debouncer.onTimer(notifKey) ?: return@Runnable
                forwardSafely(latestSbn)
            }
            pendingRunnables[notifKey] = runnable
            debounceHandler.postDelayed(runnable, DEBOUNCE_MS)
        }

        // The notification stays in the tray here. A running app removes it (when the
        // setting is on) after it stored it; with the app closed, the capture worker
        // removes it once it is queued (forwardPostedNotification). One a rule hides is
        // not saved and stays in the tray either way.
    }

    private fun forwardSafely(sbn: StatusBarNotification) {
        worker.post {
            try {
                forwardPostedNotification(sbn, allowClosedAppRemoval = true)
            } catch (e: Exception) {
                Log.e("NotiHubService", "Could not forward a notification: ${e.message}")
            }
        }
    }

    // Runs [block] on the capture worker, after everything posted to it before, and
    // waits for it. For callers that must know the notification was queued before
    // they remove it. Returns false when it failed or took too long.
    private fun runOnWorkerAndWait(timeoutMs: Long, block: () -> Unit): Boolean {
        val done = java.util.concurrent.CountDownLatch(1)
        var ok = false
        worker.post {
            try {
                block()
                ok = true
            } catch (e: Exception) {
                Log.e("NotiHubService", "Capture work failed: ${e.message}")
            } finally {
                done.countDown()
            }
        }
        return try {
            done.await(timeoutMs, java.util.concurrent.TimeUnit.MILLISECONDS) && ok
        } catch (e: InterruptedException) {
            false
        }
    }

    // Title and body with fallbacks. Many apps (for example ones that use
    // big-text, inbox or messaging styles) leave EXTRA_TITLE / EXTRA_TEXT empty
    // and put the content elsewhere. The usual fields are tried first, so
    // notifications that already worked are unchanged.
    private fun notificationTitle(n: Notification): String {
        val extras = n.extras
        val candidates = listOf(
            extras?.getCharSequence(Notification.EXTRA_TITLE),
            extras?.getCharSequence(Notification.EXTRA_TITLE_BIG),
            extras?.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE),
            n.tickerText
        )
        return candidates.firstOrNull { !it.isNullOrBlank() }?.toString() ?: ""
    }

    private fun notificationText(n: Notification): String {
        val extras = n.extras ?: return n.tickerText?.toString() ?: ""
        extras.getCharSequence(Notification.EXTRA_TEXT)?.takeIf { it.isNotBlank() }?.let { return it.toString() }
        extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.takeIf { it.isNotBlank() }?.let { return it.toString() }
        extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
            ?.filter { !it.isNullOrBlank() }
            ?.takeIf { it.isNotEmpty() }
            ?.let { return it.joinToString("\n") }
        try {
            @Suppress("DEPRECATION")
            val messages = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
            val last = messages?.lastOrNull() as? android.os.Bundle
            last?.getCharSequence("text")?.takeIf { it.isNotBlank() }?.let { return it.toString() }
        } catch (e: Exception) {
            Log.w("NotiHubService", "Could not read messages: ${e.message}")
        }
        extras.getCharSequence(Notification.EXTRA_SUB_TEXT)?.takeIf { it.isNotBlank() }?.let { return it.toString() }
        extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.takeIf { it.isNotBlank() }?.let { return it.toString() }
        return n.tickerText?.toString() ?: ""
    }

    // Effective importance from the ranking, which includes any per-channel
    // override the user set in system settings. Null when unknown.
    private fun importanceOf(sbn: StatusBarNotification): Int? {
        if (Build.VERSION.SDK_INT >= VERSION_CODES.N) {
            try {
                val ranking = Ranking()
                if (currentRanking.getRanking(sbn.key, ranking)) {
                    return ranking.importance
                }
            } catch (e: Exception) {
                Log.w("NotiHubService", "Could not read ranking for ${sbn.key}: ${e.message}")
            }
        }
        return null
    }

    // Android does not let a listener remove ongoing or foreground-service
    // notifications.
    private fun canRemove(sbn: StatusBarNotification): Boolean {
        val blocked = Notification.FLAG_ONGOING_EVENT or Notification.FLAG_FOREGROUND_SERVICE
        return (sbn.notification.flags and blocked) == 0
    }

    // What the notification bar view lists as Ongoing: not swipeable by the user.
    // Not the same as canRemove: from Android 14 a foreground-service notification
    // can be swiped away even though a listener still cannot cancel it.
    private fun isOngoing(sbn: StatusBarNotification): Boolean =
        OngoingPolicy.isOngoing(
            sbn.notification.flags,
            Build.VERSION.SDK_INT,
            staysUndismissable = isCallOrMedia(sbn.notification),
        )

    // Android 14 still does not let the user dismiss these foreground-service
    // notifications: calls (CallStyle) and media notifications.
    private fun isCallOrMedia(n: Notification): Boolean {
        if (n.category == Notification.CATEGORY_CALL) return true
        val extras = n.extras ?: return false
        val template = extras.getString(Notification.EXTRA_TEMPLATE) ?: ""
        if (template.endsWith("\$CallStyle") || template.endsWith("\$MediaStyle")) return true
        return extras.containsKey(Notification.EXTRA_MEDIA_SESSION)
    }

    // Snapshot of what is in the notification bar right now. Does not touch the tray.
    fun activeNotificationsResult(): Map<String, Any?> {
        val active = try {
            activeNotifications
        } catch (e: Exception) {
            Log.w("NotiHubService", "Could not read active notifications: ${e.message}")
            return mapOf(
                "connected" to false,
                "error" to (e.message ?: e.javaClass.simpleName),
                "items" to emptyList<Map<String, Any?>>()
            )
        }
        if (active == null) {
            return mapOf(
                "connected" to false,
                "error" to "The notification listener is not connected yet",
                "items" to emptyList<Map<String, Any?>>()
            )
        }
        return mapOf(
            "connected" to true,
            "error" to null,
            "items" to snapshotOf(active),
            "snoozed" to snoozedSnapshot(),
        )
    }

    // What Android really has snoozed right now, or null when it cannot be read
    // (before Android 8, or the call failed). Null means "unknown", not "none".
    private fun snoozedSnapshot(): List<Map<String, Any?>>? {
        if (Build.VERSION.SDK_INT < VERSION_CODES.O) return null
        return try {
            val snoozed = snoozedNotifications ?: return null
            snapshotOf(snoozed)
        } catch (e: Exception) {
            Log.w("NotiHubService", "Could not read snoozed notifications: ${e.message}")
            null
        }
    }

    private fun snapshotOf(active: Array<StatusBarNotification>): List<Map<String, Any?>> {
        val pm = applicationContext.packageManager
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return active.map { sbn ->
            val appName = try {
                pm.getApplicationLabel(pm.getApplicationInfo(sbn.packageName, 0)).toString()
            } catch (e: Exception) {
                sbn.packageName
            }
            val channelId = if (Build.VERSION.SDK_INT >= VERSION_CODES.O) sbn.notification.channelId else null
            val channelName = if (Build.VERSION.SDK_INT >= VERSION_CODES.O && channelId != null) {
                manager.getNotificationChannel(channelId)?.name?.toString()
            } else {
                null
            }
            mapOf(
                "key" to sbn.key,
                "id" to sbn.id,
                "packageName" to sbn.packageName,
                "appName" to appName,
                "title" to notificationTitle(sbn.notification),
                "body" to notificationText(sbn.notification),
                "channelId" to channelId,
                "channelName" to channelName,
                "timestamp" to sbn.postTime,
                "importance" to importanceOf(sbn),
                "canRemove" to canRemove(sbn),
                "isOngoing" to isOngoing(sbn)
            )
        }
    }

    // The debounce state belongs to the main thread. The tray sweep runs on its own
    // thread, so it hops to the main thread for this and waits for it.
    private fun dropPendingPost(key: String) {
        val drop = {
            pendingRunnables.remove(key)?.let { debounceHandler.removeCallbacks(it) }
            debouncer.take(key)
            Unit
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            drop()
            return
        }
        val done = java.util.concurrent.CountDownLatch(1)
        debounceHandler.post {
            try {
                drop()
            } finally {
                done.countDown()
            }
        }
        done.await(1, java.util.concurrent.TimeUnit.SECONDS)
    }

    // Queues the notifications with the given keys for the app. With [cancel] it
    // also removes each from the bar once it is queued (durably, see deliver).
    private fun forwardActive(keys: List<String>, cancel: Boolean): List<String> {
        val wanted = keys.toSet()
        val moved = mutableListOf<String>()
        val active = try {
            activeNotifications ?: emptyArray()
        } catch (e: Exception) {
            emptyArray()
        }
        loadExclusions(applicationContext)
        // One budget for the whole call: this runs on the main thread, and a long
        // list must not add up to an ANR. What is left over is not moved this time.
        val deadline = android.os.SystemClock.uptimeMillis() + WORKER_WAIT_MS
        for (sbn in active) {
            if (sbn.key !in wanted || !canRemove(sbn)) continue
            // Dart drops excluded sources, so cancelling here would lose the text.
            if (isExcluded(sbn)) continue
            // An update still waiting for its debounce would be forwarded a second
            // time later. This call saves the notification now.
            dropPendingPost(sbn.key)
            // On the worker, behind the posts already waiting there, so the order of
            // a key holds; this call waits because it removes the notification next.
            val left = deadline - android.os.SystemClock.uptimeMillis()
            if (left <= 0 || !runOnWorkerAndWait(left) { forwardPostedNotification(sbn, allowClosedAppRemoval = false) }) {
                // One bad notification must not stop the rest, and it is not removed
                // because it was not queued.
                Log.e("NotiHubService", "Could not queue ${sbn.key}")
                continue
            }
            if (cancel && !holdsGroup(sbn) && markProgrammatic(sbn.key, sbn)) {
                cancelNotification(sbn.key)
            }
            moved.add(sbn.key)
        }
        return moved
    }

    // Queues everything in the notification bar for the app. Used when the user
    // turns the setting on. Nothing is cancelled here: the app saves what it keeps
    // and removes exactly those (a notification a rule hides stays in the bar).
    fun sweepTrayIntoApp(): List<String> {
        val keys = try {
            activeNotifications?.map { it.key } ?: emptyList()
        } catch (e: Exception) {
            emptyList()
        }
        return forwardActive(keys, cancel = false)
    }

    // Asks Android to snooze notifications that cannot be cancelled (ongoing
    // and foreground-service ones). They come back after the duration. Nothing
    // is saved in the app. Returns the keys Android accepted; the caller must
    // re-read the notification bar to see whether they really went away.
    fun snooze(keys: List<String>, durationMs: Long): List<String> {
        val accepted = mutableListOf<String>()
        if (Build.VERSION.SDK_INT < VERSION_CODES.O) return accepted
        val active = try {
            activeNotifications?.associateBy { it.key } ?: emptyMap()
        } catch (e: Exception) {
            emptyMap<String, StatusBarNotification>()
        }
        for (key in keys) {
            // Nothing to snooze, and marking it would hide its next real removal.
            val sbn = active[key] ?: continue
            // A summary goes on its own once its members have.
            if (holdsGroup(sbn)) continue
            // Snoozing is how ongoing notifications are hidden, so they count as
            // removable here; the entry expires if Android never reports it.
            programmaticRemovals.markIfRemovable(key, true)
            try {
                snoozeNotification(key, durationMs)
                accepted.add(key)
            } catch (e: Exception) {
                programmaticRemovals.unmark(key)
                Log.e("NotiHubService", "snooze failed for $key: ${e.message}")
            }
        }
        return accepted
    }

    // Android gives a listener no "unsnooze". Snoozing the same key again for a
    // moment may replace the pending return time, so it comes back at once.
    // Android may ignore this: the caller must look at the bar to find out. No
    // programmatic mark: nothing is being removed.
    fun unsnooze(key: String): Boolean {
        if (Build.VERSION.SDK_INT < VERSION_CODES.O) return false
        return try {
            snoozeNotification(key, UNSNOOZE_MS)
            true
        } catch (e: Exception) {
            Log.e("NotiHubService", "unsnooze failed for $key: ${e.message}")
            false
        }
    }

    // With [allowClosedAppRemoval], a notification the app would keep also leaves the
    // shade here when no Dart side is running (see ClosedAppRemoval). The tray sweep
    // passes false: the app removes what it keeps once it has stored the rows.
    private fun forwardPostedNotification(sbn: StatusBarNotification, allowClosedAppRemoval: Boolean) {
        val packageManager = applicationContext.packageManager
        val appName = try {
            val applicationInfo = packageManager.getApplicationInfo(sbn.packageName, 0)
            packageManager.getApplicationLabel(applicationInfo).toString()
        } catch (e: Exception) {
            sbn.packageName
        }

        val title = notificationTitle(sbn.notification)
        val text = notificationText(sbn.notification)
        val channelId = if (Build.VERSION.SDK_INT >= VERSION_CODES.O) {
            sbn.notification.channelId
        } else {
            null
        }
        val channelName = if (Build.VERSION.SDK_INT >= VERSION_CODES.O && channelId != null) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.getNotificationChannel(channelId)?.name?.toString()
        } else {
            null
        }

        val contentIntent = sbn.notification.contentIntent
        pendingIntents[sbn.key] = contentIntent
        // Bounded: drop the oldest saved tap actions so the map cannot grow forever.
        synchronized(pendingIntents) {
            while (pendingIntents.size > MAX_PENDING_INTENTS) {
                pendingIntents.remove(pendingIntents.keys.first())
            }
        }

        // Dart keeps the icon per package, so it is drawn and sent only when Dart is
        // attached and has not got this version of it (the package's update time).
        var iconData: String? = null
        var iconVersion: String? = null
        try {
            if (isLive()) {
                val version = packageManager.getPackageInfo(sbn.packageName, 0).lastUpdateTime.toString()
                if (iconsSent.needsIcon(sbn.packageName, version)) {
                    iconData = renderIcon(packageManager, sbn.packageName)
                    if (iconData != null) iconVersion = version
                }
            }
        } catch (e: Exception) {
            Log.e("NotiHubService", "Error getting app icon: " + e.message)
        }

        val notificationData = mutableMapOf<String, Any?>(
            "packageName" to sbn.packageName,
            "appName" to appName,
            "title" to title,
            "body" to text,
            "id" to sbn.id,
            "tag" to sbn.tag,
            "key" to sbn.key,
            "postTime" to sbn.postTime,
            "iconData" to iconData,
            "iconVersion" to iconVersion,
            "hasContentIntent" to (contentIntent != null),
            "channelId" to channelId,
            "channelName" to channelName
        )
        // The one extra Dart reads: it lets this app's own test notification through.
        if (isTestNotification(sbn)) notificationData["isTestNotification"] = true

        // With the app closed, a notification the app would keep is removed from the
        // shade once its event is durably queued (see ClosedAppRemoval). Everything
        // is judged first, so nothing is removed and decided later.
        val setting = if (allowClosedAppRemoval) removeFromTraySetting(applicationContext) else null
        var ignored: Boolean? = null
        var plan = false
        // With Dart not running this also decides whether the status notification
        // counts the post.
        if (setting == true || !isLive()) {
            ignored = try {
                ClosedAppRemoval.isIgnored(
                    ignoreRulesMirror(applicationContext).usable(),
                    packageName, sbn.packageName, appName, channelId, channelName, title, text,
                    sbn.postTime, System.currentTimeMillis(),
                )
            } catch (e: Exception) {
                null
            }
        }
        if (setting == true) {
            val removable = sbn.isClearable && canRemove(sbn)
            plan = ClosedAppRemoval.shouldQueueForRemoval(
                setting, ignored, removable, pendingQueue(applicationContext).size(),
            )
        }
        val delivery = deliver(
            applicationContext,
            "onNotificationReceived",
            notificationData,
            confirmDurable = plan,
        )
        if (plan && ClosedAppRemoval.shouldRemove(setting, delivery, ignored)) {
            removeSavedFromTray(sbn.key, queuedPostTime = sbn.postTime)
        }
        // The app counts what it saves, but it is not running: count the queued post
        // here, unless a rule hides it or it is this app's own.
        if ((delivery == Delivery.QUEUED_DURABLY || delivery == Delivery.QUEUED_UNCONFIRMED) &&
            ignored != true &&
            (sbn.packageName != packageName || isTestNotification(sbn))
        ) {
            NotiHubKeepaliveService.addPendingPost(applicationContext, sbn.packageName, sbn.key)
        }
    }

    // The app icon as a small base64 PNG, or null when it cannot be drawn.
    private fun renderIcon(packageManager: android.content.pm.PackageManager, packageName: String): String? {
        return try {
            val appInfo = packageManager.getApplicationInfo(packageName, 0)
            val drawable = appInfo.loadIcon(packageManager)
            // Fixed small size: full-size adaptive icons are hundreds of KB as PNG, and
            // some drawables report no intrinsic size at all.
            val bitmap = Bitmap.createBitmap(ICON_PX, ICON_PX, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            drawable.setBounds(0, 0, canvas.width, canvas.height)
            drawable.draw(canvas)
            val stream = java.io.ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
            android.util.Base64.encodeToString(stream.toByteArray(), android.util.Base64.NO_WRAP)
        } catch (e: Exception) {
            Log.e("NotiHubService", "Error getting app icon: " + e.message)
            null
        }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        try {
            handleNotificationRemoved(sbn)
            releaseWaitingSummaries(sbn)
        } catch (e: Exception) {
            Log.e("NotiHubService", "Could not handle a removal: ${e.message}")
        }
    }

    private fun handleNotificationRemoved(sbn: StatusBarNotification) {
        // Note: onNotificationRemoved is called for both user and programmatic removals.
        // Dart ignores a removal that carries the "programmatic" flag, set below from ProgrammaticRemovals.
        Log.d("NotiHubService", "Notification removed: \\${sbn.key}")

        // An update still waiting for its debounce is forwarded first, whoever
        // removed the notification (the user, the source app or this service), so
        // the last state is saved and a stale "new" post never follows the removal.
        val key = sbn.key
        pendingRunnables.remove(key)?.let { debounceHandler.removeCallbacks(it) }
        val pendingPost = debouncer.onRemoved(key)
        if (pendingPost != null && isListening) {
            forwardSafely(pendingPost)
        }

        if (!isListening) {
            Log.d("NotiHubService", "isListening is false, not forwarding removal to Flutter")
            // Still clean up programmatic tracking to keep state consistent
            programmaticRemovals.unmark(key)
            worker.post { pendingIntents.remove(key) }
            return
        }
        loadExclusions(applicationContext)
        if (isExcluded(sbn)) {
            // Excluded by the user: its text is not queued or sent, as when posted.
            programmaticRemovals.unmark(key)
            worker.post { pendingIntents.remove(key) }
            return
        }
        // Decided here, in the order the removals arrive. The rest (label, channel
        // name) runs on the worker behind the posts of this key that are waiting
        // there, so a removal never overtakes the post it follows.
        val programmatic = programmaticRemovals.consume(key)
        worker.post {
            try {
                forwardRemoval(sbn, programmatic)
            } catch (e: Exception) {
                Log.e("NotiHubService", "Could not forward a removal: ${e.message}")
            }
        }
    }

    private fun forwardRemoval(sbn: StatusBarNotification, programmatic: Boolean) {
        val key = sbn.key
        val packageManager = applicationContext.packageManager
        val appName = try {
            val applicationInfo = packageManager.getApplicationInfo(sbn.packageName, 0)
            packageManager.getApplicationLabel(applicationInfo).toString()
        } catch (e: Exception) {
            sbn.packageName
        }
        val title = notificationTitle(sbn.notification)
        val text = notificationText(sbn.notification)
        val channelId = if (Build.VERSION.SDK_INT >= VERSION_CODES.O) {
            sbn.notification.channelId
        } else {
            null
        }
        val channelName = if (Build.VERSION.SDK_INT >= VERSION_CODES.O && channelId != null) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.getNotificationChannel(channelId)?.name?.toString()
        } else {
            null
        }
        // Skip icon encoding on removal — the Flutter side already has the
        // icon cached from onNotificationPosted and does not use it from
        // removal events. Encoding a full-resolution PNG here is pure waste.
        val notificationData = mutableMapOf<String, Any?>(
            "packageName" to sbn.packageName,
            "appName" to appName,
            "title" to title,
            "body" to text,
            "id" to sbn.id,
            "tag" to sbn.tag,
            "key" to key,
            "iconData" to null,
            "channelId" to channelId,
            "channelName" to channelName
        )
        // Keep the tap action when this service removed the notification from the
        // tray itself (it is saved in the app and tapping it should still open
        // the source app). Only a removal by the user or the source app drops it.
        if (programmatic) {
            notificationData["programmatic"] = true
        } else {
            pendingIntents.remove(key)
        }
        deliver(applicationContext, "onNotificationRemoved", notificationData)
    }
}      
