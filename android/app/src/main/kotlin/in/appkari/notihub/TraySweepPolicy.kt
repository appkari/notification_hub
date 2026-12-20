package `in`.appkari.notihub

/**
 * When the "remove notifications from the shade" setting may sweep the tray.
 *
 * The app sends the setting on every start, so only a real change from off to
 * on counts. Re-sending the same value, or the first value ever stored, must
 * not touch the tray: anything posted while the listener was unbound or the
 * process was dead would be removed without ever being saved. A sweep also
 * needs capture to be running and the listener to be connected.
 */
object TraySweepPolicy {
    /** [previous] is the stored value, or null when none was stored yet. */
    fun shouldSweep(
        previous: Boolean?,
        requested: Boolean,
        capturing: Boolean,
        listenerConnected: Boolean,
    ): Boolean = requested && previous == false && capturing && listenerConnected
}
