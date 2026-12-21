package `in`.appkari.notihub

/**
 * Decides when a posted notification goes on to Dart. Android reposts a
 * notification every time its app updates it (a download or timer does this
 * about once a second), and each repost used to wait for a quiet period before
 * it was sent, so a notification that was posted and removed within that period
 * was never saved.
 *
 * - The first post of a tray key is sent at once.
 * - Later updates of the same key are held, the newest one wins, and the caller
 *   sends it when its timer for the key fires ([onTimer]).
 * - A removal hands back the update still held for that key ([onRemoved]), so
 *   the caller can send it before the removal, whatever the reason for it.
 *
 * Pure bookkeeping with no clock and no threads: the caller owns the timers and
 * must call it from one thread (the listener callbacks run on the main thread).
 */
class PostDebouncer<T>(private val maxKnownKeys: Int = DEFAULT_MAX_KNOWN_KEYS) {
    private val held = HashMap<String, T>()

    // Keys whose first post was already sent and that were not removed since.
    // Bounded: a forgotten key only means its next post is sent at once.
    private val known = LinkedHashSet<String>()

    /**
     * Returns true when [item] is the first post of [key] and must be sent now.
     * Returns false when it was held; the caller (re)starts the timer for [key].
     */
    fun onPost(key: String, item: T): Boolean {
        if (known.contains(key)) {
            held[key] = item
            return false
        }
        remember(key)
        held.remove(key)
        return true
    }

    /** The update held for [key], if any. The caller sends it. */
    fun onTimer(key: String): T? = held.remove(key)

    /** The update held for [key], if any, to send before the removal. Forgets the key. */
    fun onRemoved(key: String): T? {
        known.remove(key)
        return held.remove(key)
    }

    /** Takes the held update because the caller is sending the notification now. */
    fun take(key: String): T? = held.remove(key)

    fun hasHeld(key: String): Boolean = held.containsKey(key)

    private fun remember(key: String) {
        known.add(key)
        while (known.size > maxKnownKeys) {
            // Only the "already sent" mark is forgotten. An update still held for
            // that key stays: its timer is running and must still deliver it.
            val eldest = known.iterator().next()
            known.remove(eldest)
        }
    }

    companion object {
        const val DEFAULT_MAX_KNOWN_KEYS = 2000
    }
}
