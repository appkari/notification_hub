package `in`.appkari.notihub

/** What [NotiHubNotificationService.deliver] did with an event. */
enum class Delivery {
    /** Nothing was queued (capture is off, or the durable write failed). */
    NOT_QUEUED,

    /** Queued, and a running Dart side was told. Dart decides and removes. */
    LIVE,

    /** Queued while no Dart side ran, and the write finished before this returned. */
    QUEUED_DURABLY,

    /** Queued while no Dart side ran, but the write was not waited for. */
    QUEUED_UNCONFIRMED,
}

/**
 * When the listener itself takes a notification out of the shade because the app
 * is not running. While Dart runs it stays in charge (it removes a notification
 * after it stored it), so the two never both remove. Pure Kotlin, so it is unit
 * tested.
 *
 * The listener removes a notification only when every one of these holds, and the
 * default of each unknown is "leave it in the shade":
 *  - the setting is on (null: never stored, so off);
 *  - the event is durably in the pending queue, so the text survives;
 *  - the mirrored hide rules were read, no change of them is pending, and none
 *    matches ([ignored] is false; null means missing, unreadable, pending, or text
 *    that cannot be judged);
 *  - the queue is not backed up ([MAX_BACKLOG]).
 * Excluded apps and channels, and notifications Android does not let a listener
 * remove, are checked by the caller before it gets here.
 */
object ClosedAppRemoval {
    /**
     * The listener stops removing on its own when the queue already holds more
     * unprocessed events than this, so the queue's cap cannot be reached by
     * this path.
     */
    const val MAX_BACKLOG = 300

    /** Whether to queue a post with the "removed natively" mark and then remove it. */
    fun shouldQueueForRemoval(
        removeSetting: Boolean?,
        ignored: Boolean?,
        removable: Boolean,
        backlog: Int?,
    ): Boolean =
        removeSetting == true && ignored == false && removable && backlog != null && backlog <= MAX_BACKLOG

    /** Whether the write is waited for: no Dart side is live and the caller wants to remove. */
    fun waitsForDurableWrite(live: Boolean, confirmDurable: Boolean): Boolean = !live && confirmDurable

    /** The result of queueing an event; [written] only matters when it was waited for. */
    fun outcome(live: Boolean, confirmDurable: Boolean, written: Boolean): Delivery = when {
        live -> Delivery.LIVE
        confirmDurable -> if (written) Delivery.QUEUED_DURABLY else Delivery.NOT_QUEUED
        else -> Delivery.QUEUED_UNCONFIRMED
    }

    fun shouldRemove(removeSetting: Boolean?, delivery: Delivery, ignored: Boolean?): Boolean =
        removeSetting == true && delivery == Delivery.QUEUED_DURABLY && ignored == false

    /**
     * Whether the notification now in the shade under a key is the very post that
     * was queued. When the source app updated it meanwhile, the newer text is not
     * queued yet, so it must stay; it is removed when its own post is handled.
     */
    fun isSamePost(queuedPostTime: Long, activePostTime: Long?): Boolean =
        activePostTime != null && activePostTime == queuedPostTime

    /**
     * The local hour a replayed post is judged at: the post time, but never a time
     * in the future (the app clamps it to the replay time; [nowMs] is the queue
     * time, which is never later than that).
     */
    fun hourOfPost(postTimeMs: Long, nowMs: Long, zone: java.util.TimeZone): Int {
        val cal = java.util.Calendar.getInstance(zone)
        cal.timeInMillis = if (postTimeMs > nowMs) nowMs else postTimeMs
        return cal.get(java.util.Calendar.HOUR_OF_DAY)
    }

    /**
     * Whether the app would hide this post, judged on what the queue keeps of it:
     * strings clipped like the queue clips them. True, false, or null when it
     * cannot be judged: no usable rules, or this app's own notification (left to
     * the app).
     */
    fun isIgnored(
        rules: IgnoreRules?,
        ownPackage: String,
        packageName: String,
        appName: String,
        channelId: String?,
        channelName: String?,
        title: String,
        body: String,
        postTimeMs: Long,
        nowMs: Long,
        zone: java.util.TimeZone = java.util.TimeZone.getDefault(),
    ): Boolean? {
        if (rules == null || packageName == ownPackage) return null
        val candidate = RuleCandidate(
            packageName = PendingEventQueue.clip(packageName),
            appName = PendingEventQueue.clip(appName),
            channelId = channelId?.let { PendingEventQueue.clip(it) },
            channelName = channelName?.let { PendingEventQueue.clip(it) },
            title = PendingEventQueue.clip(title),
            body = PendingEventQueue.clip(body),
        )
        return rules.isIgnored(candidate, hourOfPost(postTimeMs, nowMs, zone))
    }
}
