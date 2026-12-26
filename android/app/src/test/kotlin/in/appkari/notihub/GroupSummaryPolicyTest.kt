package `in`.appkari.notihub

import `in`.appkari.notihub.GroupSummaryPolicy.Entry
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GroupSummaryPolicyTest {
    private val summary = Entry("s", "g", true)

    @Test
    fun summaryWaitsWhileAMemberIsLeft() {
        assertTrue(GroupSummaryPolicy.mustWait(summary, listOf(summary, Entry("c", "g", false))))
    }

    @Test
    fun loneSummaryAndChildrenDoNotWait() {
        assertFalse(GroupSummaryPolicy.mustWait(summary, listOf(summary, Entry("o", "other", false))))
        val child = Entry("c", "g", false)
        assertFalse(GroupSummaryPolicy.mustWait(child, listOf(summary, child)))
    }
}
