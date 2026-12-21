package `in`.appkari.notihub

/**
 * The listener's copy of the app's hide rules, and whether it can be trusted.
 *
 * The app marks the copy "pending" before it saves a rule change and clears the
 * mark only by pushing rules that were read successfully. So when a push fails or
 * never happens (the app dies in between), the listener sees "pending" and removes
 * nothing on its own until the next successful push. Loading and setting share one
 * lock, so a late first load can never overwrite a newer push. Pure Kotlin apart
 * from [Store], which the service backs with SharedPreferences.
 */
class IgnoreRulesMirror(private val store: Store) {
    interface Store {
        fun readRules(): String?
        fun readPending(): Boolean
        fun write(rulesJson: String?, pending: Boolean)
    }

    private val lock = Any()
    private var loaded = false
    private var raw: String? = null
    private var rules: IgnoreRules? = null
    private var pending = false

    private fun ensureLoaded() {
        if (loaded) return
        raw = store.readRules()
        rules = IgnoreRules.parse(raw)
        if (rules == null) raw = null
        pending = store.readPending()
        loaded = true
    }

    /** The rules to judge by, or null: never pushed, unreadable, or a push is pending. */
    fun usable(): IgnoreRules? = synchronized(lock) {
        ensureLoaded()
        if (pending) null else rules
    }

    /** The app is about to change its rules: trust nothing until the next good push. */
    fun markPending() = synchronized(lock) {
        ensureLoaded()
        pending = true
        store.write(raw, true)
    }

    /**
     * Stores pushed rules. A good push clears the pending mark. Rules that cannot
     * be read are forgotten and the mark stays. Returns whether they were readable.
     */
    fun set(json: String?): Boolean = synchronized(lock) {
        ensureLoaded()
        val parsed = IgnoreRules.parse(json)
        rules = parsed
        raw = if (parsed != null) json else null
        if (parsed != null) pending = false
        loaded = true
        store.write(raw, pending)
        parsed != null
    }
}
