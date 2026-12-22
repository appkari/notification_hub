package `in`.appkari.notihub

import org.junit.Assert.assertEquals
import org.junit.Test

class SummaryContentTest {
    @Test
    fun textSaysAllClearWhenThereIsNothing() {
        assertEquals("All clear!", SummaryContent.text(0))
        assertEquals("1 notification saved.", SummaryContent.text(1))
        assertEquals("5 notifications saved.", SummaryContent.text(5))
    }

    @Test
    fun postsQueuedWhileClosedAreCounted() {
        val pending = SummaryContent.withPost(emptyList(), "com.chat", "k1")
        assertEquals(1, SummaryContent.count(0, pending))
        assertEquals("1 notification saved.", SummaryContent.text(SummaryContent.count(0, pending)))
    }

    @Test
    fun anUpdateOfTheSameNotificationCountsOnce() {
        var pending = SummaryContent.withPost(emptyList(), "com.chat", "k1")
        pending = SummaryContent.withPost(pending, "com.mail", "k2")
        pending = SummaryContent.withPost(pending, "com.chat", "k1")
        assertEquals(2, pending.size)
        assertEquals(
            listOf("com.chat", "com.mail"),
            SummaryContent.packages(emptyList(), pending, 8),
        )
    }

    @Test
    fun pendingAppsComeFirstWithoutDuplicates() {
        val pending = SummaryContent.withPost(emptyList(), "com.mail", "k")
        assertEquals(
            listOf("com.mail", "com.chat"),
            SummaryContent.packages(listOf("com.chat", "com.mail"), pending, 8),
        )
        assertEquals(listOf("com.mail"), SummaryContent.packages(listOf("com.chat"), pending, 1))
    }

    @Test
    fun theCountStopsGrowingAtTheCap() {
        val full = List(SummaryContent.MAX_PENDING) { "com.a:$it" }
        assertEquals(full, SummaryContent.withPost(full, "com.b", "new"))
    }
}
