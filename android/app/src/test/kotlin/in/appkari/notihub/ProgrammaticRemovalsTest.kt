package `in`.appkari.notihub

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProgrammaticRemovalsTest {
    private var now = 1_000L
    private val removals = ProgrammaticRemovals(ttlMs = 10_000L, clock = { now })

    @Test fun removableKeyIsReportedAsProgrammaticOnce() {
        assertTrue(removals.markIfRemovable("k", true))
        assertTrue(removals.consume("k"))
        assertFalse(removals.consume("k"))
    }

    @Test fun nonClearableKeyIsNotAdded() {
        assertFalse(removals.markIfRemovable("ongoing", false))
        assertFalse(removals.consume("ongoing"))
    }

    @Test fun laterRealRemovalOfNonClearableKeyIsNotProgrammatic() {
        removals.markIfRemovable("fg", false)
        // The source app removes it later.
        now += 60_000
        assertFalse(removals.consume("fg"))
    }

    @Test fun entryExpiresSoAMissedRemovalCannotPoisonALaterOne() {
        removals.markIfRemovable("k", true)
        now += 10_000
        assertFalse(removals.consume("k"))
    }

    @Test fun entryStillCountsJustBeforeItExpires() {
        removals.markIfRemovable("k", true)
        now += 9_999
        assertTrue(removals.consume("k"))
    }

    @Test fun expiredEntryIsPrunedByTheNextMark() {
        removals.markIfRemovable("old", true)
        now += 20_000
        removals.markIfRemovable("new", true)
        assertFalse(removals.consume("old"))
        assertTrue(removals.consume("new"))
    }

    @Test fun unmarkForgetsAKeyWhoseCancelFailed() {
        removals.markIfRemovable("k", true)
        removals.unmark("k")
        assertFalse(removals.consume("k"))
    }

    @Test fun explicitNowOverridesTheClock() {
        removals.markIfRemovable("k", true)
        assertFalse(removals.consume("k", now = now + 11_000))
    }
}
