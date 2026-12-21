package `in`.appkari.notihub

/**
 * Whether a notification is left alone (not saved, not removed) because of the
 * user's exclusions. This app's own notifications are always excluded, so the
 * status notification cannot start a loop, except the one "Send test notification"
 * posts, which carries the test extra and must reach the app. The test is
 * decided here, not by the apps list, which always contains this app.
 */
object ExclusionPolicy {
    const val TEST_EXTRA = "is_test_notification"

    fun isExcluded(
        packageName: String,
        channelId: String?,
        isTestNotification: Boolean,
        ownPackage: String?,
        excludedApps: Set<String>,
        excludedChannels: Set<String>,
    ): Boolean {
        if (ownPackage != null && packageName == ownPackage) return !isTestNotification
        if (excludedApps.contains(packageName)) return true
        return channelId != null && excludedChannels.contains("$packageName|$channelId")
    }
}
