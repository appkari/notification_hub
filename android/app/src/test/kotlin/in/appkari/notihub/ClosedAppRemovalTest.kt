package `in`.appkari.notihub

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ClosedAppRemovalTest {
    private fun remove(
        setting: Boolean? = true,
        delivery: Delivery = Delivery.QUEUED_DURABLY,
        ignored: Boolean? = false,
    ) = ClosedAppRemoval.shouldRemove(setting, delivery, ignored)

    @Test fun removesWhenOnQueuedAndKept() {
        assertTrue(remove())
    }

    @Test fun neverRemovesWhenTheSettingIsOffOrWasNeverStored() {
        assertFalse(remove(setting = false))
        assertFalse(remove(setting = null))
    }

    @Test fun neverRemovesAnythingThatIsNotDurablyQueued() {
        assertFalse(remove(delivery = Delivery.NOT_QUEUED))
        assertFalse(remove(delivery = Delivery.QUEUED_UNCONFIRMED))
    }

    @Test fun leavesTheRemovalToDartWhileItIsRunning() {
        assertFalse(remove(delivery = Delivery.LIVE))
    }

    @Test fun neverRemovesWhatARuleHidesOrWhatCannotBeJudged() {
        assertFalse(remove(ignored = true))
        assertFalse(remove(ignored = null))
    }

    @Test fun onlyTheQueuedPostIsRemoved() {
        assertTrue(ClosedAppRemoval.isSamePost(1000L, 1000L))
        assertFalse(ClosedAppRemoval.isSamePost(1000L, 1500L))
        assertFalse(ClosedAppRemoval.isSamePost(1000L, null))
    }
}
