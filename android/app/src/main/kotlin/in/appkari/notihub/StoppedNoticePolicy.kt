package `in`.appkari.notihub

/**
 * Decides when the "service stopped" notice is shown. The system unbinds and rebinds
 * the listener during normal operation, so a stop is only reported when the listener
 * has not come back within [graceMs]. Pure logic: the caller supplies the clock and
 * does the scheduling and the posting.
 */
class StoppedNoticePolicy(private val graceMs: Long = DEFAULT_GRACE_MS) {
    companion object {
        const val DEFAULT_GRACE_MS = 60_000L
    }

    private var stoppedAtMs: Long? = null

    /** The listener service was destroyed at [nowMs] while access is still on. */
    @Synchronized
    fun onStopped(nowMs: Long) {
        // Keep the first stop: a second one must not push the deadline back.
        if (stoppedAtMs == null) stoppedAtMs = nowMs
    }

    /** The listener reconnected: the stop is forgotten. */
    @Synchronized
    fun onConnected() {
        stoppedAtMs = null
    }

    /** True when a stop is pending and the grace period has passed. */
    @Synchronized
    fun shouldShow(nowMs: Long): Boolean {
        val at = stoppedAtMs ?: return false
        return nowMs - at >= graceMs
    }

    /** The notice was shown; do not show it again for the same stop. */
    @Synchronized
    fun onShown() {
        stoppedAtMs = null
    }

    val delayMs: Long get() = graceMs
}
