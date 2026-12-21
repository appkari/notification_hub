package `in`.appkari.notihub

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StoppedNoticePolicyTest {
    @Test fun nothingPendingNeverShows() {
        assertFalse(StoppedNoticePolicy(60_000).shouldShow(1_000_000))
    }

    @Test fun notShownBeforeTheGracePeriod() {
        val p = StoppedNoticePolicy(60_000)
        p.onStopped(1_000)
        assertFalse(p.shouldShow(1_000))
        assertFalse(p.shouldShow(60_999))
    }

    @Test fun shownOnceTheGracePeriodPassedWithoutReconnect() {
        val p = StoppedNoticePolicy(60_000)
        p.onStopped(1_000)
        assertTrue(p.shouldShow(61_000))
        assertTrue(p.shouldShow(500_000))
    }

    @Test fun reconnectCancelsThePendingNotice() {
        val p = StoppedNoticePolicy(60_000)
        p.onStopped(1_000)
        p.onConnected()
        assertFalse(p.shouldShow(500_000))
    }

    @Test fun aSecondStopDoesNotPushTheDeadlineBack() {
        val p = StoppedNoticePolicy(60_000)
        p.onStopped(1_000)
        p.onStopped(50_000)
        assertTrue(p.shouldShow(61_000))
    }

    @Test fun stopAfterReconnectStartsANewPeriod() {
        val p = StoppedNoticePolicy(60_000)
        p.onStopped(1_000)
        p.onConnected()
        p.onStopped(100_000)
        assertFalse(p.shouldShow(120_000))
        assertTrue(p.shouldShow(160_000))
    }

    @Test fun shownNoticeIsNotRepeated() {
        val p = StoppedNoticePolicy(60_000)
        p.onStopped(0)
        assertTrue(p.shouldShow(60_000))
        p.onShown()
        assertFalse(p.shouldShow(120_000))
    }

    @Test fun defaultGraceIsSixtySeconds() {
        val p = StoppedNoticePolicy()
        p.onStopped(0)
        assertFalse(p.shouldShow(59_999))
        assertTrue(p.shouldShow(60_000))
    }
}
