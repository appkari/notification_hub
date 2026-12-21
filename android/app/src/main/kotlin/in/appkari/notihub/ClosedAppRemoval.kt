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
 *  - the mirrored hide rules were read and none matches ([ignored] is false; null
 *    means the rules are missing or unreadable or the text cannot be judged).
 * Excluded apps and channels, and notifications Android does not let a listener
 * remove, are checked by the caller before it gets here.
 */
object ClosedAppRemoval {
    fun shouldRemove(removeSetting: Boolean?, delivery: Delivery, ignored: Boolean?): Boolean =
        removeSetting == true && delivery == Delivery.QUEUED_DURABLY && ignored == false

    /**
     * Whether the notification now in the shade under a key is the very post that
     * was queued. When the source app updated it meanwhile, the newer text is not
     * queued yet, so it must stay; it is removed when its own post is handled.
     */
    fun isSamePost(queuedPostTime: Long, activePostTime: Long?): Boolean =
        activePostTime != null && activePostTime == queuedPostTime
}
