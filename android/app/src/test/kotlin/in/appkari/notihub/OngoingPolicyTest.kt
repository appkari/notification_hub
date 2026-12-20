package `in`.appkari.notihub

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OngoingPolicyTest {
    private val ongoing = OngoingPolicy.FLAG_ONGOING_EVENT
    private val noClear = OngoingPolicy.FLAG_NO_CLEAR
    private val fgs = OngoingPolicy.FLAG_FOREGROUND_SERVICE

    @Test fun plainNotificationIsNotOngoing() {
        assertFalse(OngoingPolicy.isOngoing(0, 30))
        assertFalse(OngoingPolicy.isOngoing(0, 34))
    }

    @Test fun ongoingFlagIsOngoingOnEveryVersion() {
        assertTrue(OngoingPolicy.isOngoing(ongoing, 30))
        assertTrue(OngoingPolicy.isOngoing(ongoing, 34))
        assertTrue(OngoingPolicy.isOngoing(ongoing, 36))
    }

    @Test fun noClearFlagIsOngoingOnEveryVersion() {
        assertTrue(OngoingPolicy.isOngoing(noClear, 30))
        assertTrue(OngoingPolicy.isOngoing(noClear, 34))
    }

    @Test fun foregroundServiceOnlyIsOngoingBeforeAndroid14() {
        assertTrue(OngoingPolicy.isOngoing(fgs, 33))
        assertTrue(OngoingPolicy.isOngoing(fgs, 26))
    }

    @Test fun foregroundServiceOnlyIsDismissableFromAndroid14() {
        assertFalse(OngoingPolicy.isOngoing(fgs, 34))
        assertFalse(OngoingPolicy.isOngoing(fgs, 36))
    }

    @Test fun foregroundServiceWithOngoingOrNoClearStaysOngoingOnAndroid14() {
        assertTrue(OngoingPolicy.isOngoing(fgs or ongoing, 34))
        assertTrue(OngoingPolicy.isOngoing(fgs or noClear, 34))
    }

    @Test fun unrelatedFlagBitsDoNotMatter() {
        assertFalse(OngoingPolicy.isOngoing(0x1 or 0x10 or 0x80, 34))
    }
}
