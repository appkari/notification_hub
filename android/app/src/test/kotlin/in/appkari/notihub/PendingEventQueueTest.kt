package `in`.appkari.notihub

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class PendingEventQueueTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun file() = File(tmp.root, "q.jsonl")

    private fun event(n: Int) = mapOf<String, Any?>(
        "packageName" to "com.a", "title" to "t$n", "id" to n, "extra_secret" to "x",
        "iconData" to "BIG", "hasContentIntent" to true, "tag" to null,
    )

    private fun titles(q: PendingEventQueue) = q.drainBlocking()!!.map { it["title"] }

    @Test fun keepsOrderAndWhitelistsFields() {
        val q = PendingEventQueue(file())
        for (i in 1..3) q.append(event(i), "onNotificationReceived")
        val events = q.drainBlocking()!!
        assertEquals(listOf("t1", "t2", "t3"), events.map { it["title"] })
        assertFalse(events[0].containsKey("extra_secret"))
        assertFalse(events[0].containsKey("iconData"))
        assertEquals("onNotificationReceived", events[0]["method"])
        assertEquals(true, events[0]["fromQueue"])
    }

    @Test fun drainDoesNotRepeatAndAckRemovesByIdentity() {
        val f = file()
        val q = PendingEventQueue(f)
        q.append(event(1), "m"); q.append(event(2), "m")
        val first = q.drainBlocking()!!
        assertEquals(2, first.size)
        q.append(event(3), "m")
        assertEquals(listOf("t3"), titles(q))
        q.acknowledge((first.last()["seq"] as Number).toLong())
        q.flush()
        assertEquals(1, f.readLines().size)
        assertTrue(f.readText().contains("t3"))
    }

    @Test fun trimsWithHysteresis() {
        val f = file()
        val q = PendingEventQueue(f, maxEvents = 10, trimTo = 6)
        for (i in 1..10) q.append(event(i), "m")
        q.flush()
        assertEquals(10, f.readLines().size)
        q.append(event(11), "m")
        q.flush()
        assertEquals(listOf("t6", "t7", "t8", "t9", "t10", "t11"), titles(q))
    }

    @Test fun survivesCorruptAndTornLines() {
        val f = file()
        val q = PendingEventQueue(f)
        q.append(event(1), "m")
        q.flush()
        f.appendText("not json\n{\"seq\":99,\"tit")
        q.append(event(2), "m")
        q.flush()
        assertEquals(listOf("t1", "t2"), titles(q))
    }

    @Test fun dropsOldEvents() {
        val q = PendingEventQueue(file(), maxAgeMs = 1000)
        q.append(event(1), "m", queuedAtMs = System.currentTimeMillis() - 5000)
        q.append(event(2), "m")
        assertEquals(listOf("t2"), titles(q))
    }

    @Test fun appendCountTracksSubmissions() {
        val q = PendingEventQueue(file())
        val mark = q.appendCount
        q.append(event(1), "m")
        assertNotNull(q.drainBlocking())
        assertEquals(mark + 1, q.appendCount)
    }
}
