package `in`.appkari.notihub

/**
 * The keepalive foreground service is optional. It runs only while the user turned
 * listening on and also chose to keep the app alive with a persistent notification.
 */
object KeepalivePolicy {
    fun shouldRun(listeningEnabled: Boolean, keepaliveEnabled: Boolean): Boolean =
        listeningEnabled && keepaliveEnabled
}
