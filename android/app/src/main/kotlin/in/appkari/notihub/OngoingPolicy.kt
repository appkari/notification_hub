package `in`.appkari.notihub

/**
 * Which notifications the notification bar view lists as Persistent: the ones
 * the user cannot swipe away. Pure Kotlin on the raw flag bits, so it is unit
 * tested.
 *
 * Before Android 14 an ongoing, no-clear or foreground-service notification
 * cannot be dismissed. From Android 14 (API 34) the user can swipe all of these
 * away, except for calls (CallStyle), media notifications and a few
 * system-managed ones. Android marks those it exempts with FLAG_NO_DISMISS; the
 * caller also passes [staysUndismissable] for calls and media.
 */
object OngoingPolicy {
    // Same values as Notification.FLAG_*; plain ints keep this free of Android classes.
    const val FLAG_ONGOING_EVENT = 0x2
    const val FLAG_NO_CLEAR = 0x20
    const val FLAG_FOREGROUND_SERVICE = 0x40
    // Hidden in the SDK, set by the system from Android 14.
    const val FLAG_NO_DISMISS = 0x2000
    private const val ANDROID_14 = 34

    fun isOngoing(flags: Int, sdkInt: Int, staysUndismissable: Boolean = false): Boolean {
        val marked =
            flags and (FLAG_ONGOING_EVENT or FLAG_NO_CLEAR or FLAG_FOREGROUND_SERVICE) != 0
        if (sdkInt < ANDROID_14) return marked
        return flags and FLAG_NO_DISMISS != 0 || (marked && staysUndismissable)
    }
}
