package `in`.appkari.notihub

/**
 * Which notifications the notification bar view lists as Ongoing: the ones the
 * user cannot swipe away. Pure Kotlin on the raw flag bits, so it is unit tested.
 *
 * Before Android 14 a foreground service's notification cannot be dismissed.
 * From Android 14 (API 34) the user can swipe it away even when the app marked
 * it ongoing, except for calls (CallStyle), media notifications and a few
 * system-managed ones; the caller passes [staysUndismissable] for those. Without
 * the foreground-service flag, an ongoing or no-clear notification stays
 * undismissable on every version.
 */
object OngoingPolicy {
    // Same values as Notification.FLAG_*; plain ints keep this free of Android classes.
    const val FLAG_ONGOING_EVENT = 0x2
    const val FLAG_NO_CLEAR = 0x20
    const val FLAG_FOREGROUND_SERVICE = 0x40
    private const val ANDROID_14 = 34

    fun isOngoing(flags: Int, sdkInt: Int, staysUndismissable: Boolean = false): Boolean {
        if (flags and FLAG_FOREGROUND_SERVICE != 0 && sdkInt >= ANDROID_14 && !staysUndismissable) {
            return false
        }
        return flags and (FLAG_ONGOING_EVENT or FLAG_NO_CLEAR or FLAG_FOREGROUND_SERVICE) != 0
    }
}
