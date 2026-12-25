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

    @Test fun ongoingOrNoClearIsPersistentBeforeAndroid14Only() {
        for (sdk in listOf(26, 30, 33)) {
            assertTrue(OngoingPolicy.isOngoing(ongoing, sdk))
            assertTrue(OngoingPolicy.isOngoing(noClear, sdk))
        }
        for (sdk in listOf(34, 36)) {
            assertFalse(OngoingPolicy.isOngoing(ongoing, sdk))
            assertFalse(OngoingPolicy.isOngoing(noClear, sdk))
        }
    }

    @Test fun whatAndroidMarksNoDismissStaysPersistent() {
        val noDismiss = OngoingPolicy.FLAG_NO_DISMISS
        assertTrue(OngoingPolicy.isOngoing(ongoing or noDismiss, 34))
        assertTrue(OngoingPolicy.isOngoing(fgs or ongoing or noDismiss, 36))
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

    @Test fun exemptionNeedsAnOngoingFlag() {
        assertFalse(OngoingPolicy.isOngoing(0, 34, staysUndismissable = true))
    }

    @Test fun unrelatedFlagBitsDoNotMatter() {
        assertFalse(OngoingPolicy.isOngoing(0x1 or 0x10 or 0x80, 34))
    }
}
