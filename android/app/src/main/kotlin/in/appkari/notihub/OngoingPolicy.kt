package `in`.appkari.notihub

/**
 * Which notifications the notification bar view lists as Ongoing: the ones the
 * user cannot swipe away. Pure Kotlin on the raw flag bits, so it is unit tested.
 *
 * Android keeps the foreground-service flag set on a foreground service's
 * notification. Before Android 14 such a notification cannot be dismissed. From
 * Android 14 (API 34) the user can swipe it away unless the app also marked it
 * ongoing, so a download notification that only carries the foreground-service
 * flag is an ordinary dismissable one and must not be listed as Ongoing.
 */
object OngoingPolicy {
    // Same values as Notification.FLAG_*; plain ints keep this free of Android classes.
    const val FLAG_ONGOING_EVENT = 0x2
    const val FLAG_NO_CLEAR = 0x20
    const val FLAG_FOREGROUND_SERVICE = 0x40
    private const val ANDROID_14 = 34

    fun isOngoing(flags: Int, sdkInt: Int): Boolean {
        if (flags and (FLAG_ONGOING_EVENT or FLAG_NO_CLEAR) != 0) return true
        if (flags and FLAG_FOREGROUND_SERVICE == 0) return false
        return sdkInt < ANDROID_14
    }
}
