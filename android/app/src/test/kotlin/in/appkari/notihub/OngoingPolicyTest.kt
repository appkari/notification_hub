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

    @Test fun ongoingOrNoClearWithoutServiceFlagIsOngoingOnEveryVersion() {
        for (sdk in listOf(26, 30, 33, 34, 36)) {
            assertTrue(OngoingPolicy.isOngoing(ongoing, sdk))
            assertTrue(OngoingPolicy.isOngoing(noClear, sdk))
        }
    }

    @Test fun foregroundServiceIsOngoingBeforeAndroid14() {
        assertTrue(OngoingPolicy.isOngoing(fgs, 33))
        assertTrue(OngoingPolicy.isOngoing(fgs or ongoing, 33))
        assertTrue(OngoingPolicy.isOngoing(fgs or ongoing or noClear, 26))
    }

    @Test fun foregroundServiceIsDismissableFromAndroid14EvenWhenMarkedOngoing() {
        assertFalse(OngoingPolicy.isOngoing(fgs, 34))
        assertFalse(OngoingPolicy.isOngoing(fgs, 36))
        assertFalse(OngoingPolicy.isOngoing(fgs or ongoing, 34))
        assertFalse(OngoingPolicy.isOngoing(fgs or noClear, 36))
        assertFalse(OngoingPolicy.isOngoing(fgs or ongoing or noClear, 34))
    }

    @Test fun callsAndMediaStayOngoingOnAndroid14() {
        assertTrue(OngoingPolicy.isOngoing(fgs or ongoing, 34, staysUndismissable = true))
        assertTrue(OngoingPolicy.isOngoing(fgs, 36, staysUndismissable = true))
    }

    @Test fun exemptionOnlyMattersForForegroundServiceNotifications() {
        assertFalse(OngoingPolicy.isOngoing(0, 34, staysUndismissable = true))
    }

    @Test fun unrelatedFlagBitsDoNotMatter() {
        assertFalse(OngoingPolicy.isOngoing(0x1 or 0x10 or 0x80, 34))
    }
}
