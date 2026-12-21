package `in`.appkari.notihub

/**
 * Keys of notifications this service asked Android to remove, so the removal
 * callback that follows can be told apart from one by the user or the source app.
 *
 * A key is only tracked when the notification can really be removed (see
 * [markIfRemovable]): Android ignores a cancel of an ongoing or foreground-service
 * notification, no callback ever comes, and the key would stay and hide the next
 * real removal. An entry also expires after [ttlMs], so a callback that never
 * arrives cannot poison a later removal either. Pure Kotlin, so it is unit tested.
 */
class ProgrammaticRemovals(
    private val ttlMs: Long = DEFAULT_TTL_MS,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val marked = HashMap<String, Long>()

    /** Tracks [key] when [removable]. Returns whether it was tracked. */
    @Synchronized
    fun markIfRemovable(key: String, removable: Boolean): Boolean {
        val now = clock()
        prune(now)
        if (!removable) return false
        marked[key] = now + ttlMs
        return true
    }

    /** Stops tracking [key], e.g. when the cancel call failed. */
    @Synchronized
    fun unmark(key: String) {
        marked.remove(key)
    }

    /**
     * Called for a removal callback. True when this service started the removal
     * and the entry has not expired. The entry is used up either way.
     */
    @Synchronized
    fun consume(key: String, now: Long = clock()): Boolean {
        val expiresAt = marked.remove(key) ?: return false
        return now < expiresAt
    }

    private fun prune(now: Long) {
        val it = marked.entries.iterator()
        while (it.hasNext()) if (now >= it.next().value) it.remove()
    }

    companion object {
        const val DEFAULT_TTL_MS = 30_000L
    }
}
