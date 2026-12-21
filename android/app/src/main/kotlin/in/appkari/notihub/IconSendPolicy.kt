package `in`.appkari.notihub

/**
 * Decides when an app icon is sent to Dart. Dart keeps its own icon cache per
 * package, so an icon goes out the first time a package is seen by the current
 * Dart side, and again only when its version changes (the app was updated).
 * The version is any cheap string that changes with the icon, for example the
 * package's last update time, so nothing has to be drawn to find out.
 *
 * [needsIcon] only asks; [markSent] records that the icon really went out, so an
 * icon that was not delivered (Dart not attached, signal failed) is offered again.
 */
class IconSendPolicy {
    private val sent = HashMap<String, String>()

    @Synchronized
    fun needsIcon(packageName: String, version: String): Boolean = sent[packageName] != version

    @Synchronized
    fun markSent(packageName: String, version: String) {
        sent[packageName] = version
    }

    @Synchronized
    fun forget(packageName: String) {
        sent.remove(packageName)
    }

    /** A new Dart side has no icons: everything is sent again. */
    @Synchronized
    fun clear() {
        sent.clear()
    }
}
