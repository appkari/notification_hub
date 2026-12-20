package `in`.appkari.notihub

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TraySweepPolicyTest {
    private fun sweep(previous: Boolean?, requested: Boolean, capturing: Boolean = true, connected: Boolean = true) =
        TraySweepPolicy.shouldSweep(previous, requested, capturing, connected)

    @Test fun sweepsOnlyWhenTurnedFromOffToOn() {
        assertTrue(sweep(previous = false, requested = true))
    }

    @Test fun sameValueOnStartNeverSweeps() {
        assertFalse(sweep(previous = true, requested = true))
        assertFalse(sweep(previous = false, requested = false))
        assertFalse(sweep(previous = true, requested = false))
    }

    @Test fun firstValueEverStoredNeverSweeps() {
        assertFalse(sweep(previous = null, requested = true))
        assertFalse(sweep(previous = null, requested = false))
    }

    @Test fun noSweepWhileCaptureIsPausedOrTheListenerIsMissing() {
        assertFalse(sweep(previous = false, requested = true, capturing = false))
        assertFalse(sweep(previous = false, requested = true, connected = false))
    }
}
