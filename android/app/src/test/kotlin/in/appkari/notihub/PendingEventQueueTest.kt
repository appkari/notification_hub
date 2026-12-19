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

    private fun seqs(events: List<Map<String, Any?>>) = events.map { (it["seq"] as Number).toLong() }

    @Test fun seqContinuesAcrossInstancesOnTheSameFile() {
        val f = file()
        val q1 = PendingEventQueue(f)
        q1.append(event(1), "m"); q1.append(event(2), "m")
        q1.flush()
        val q2 = PendingEventQueue(f)
        q2.append(event(3), "m")
        val all = seqs(q2.drainBlocking()!!)
        assertEquals(3, all.size)
        assertEquals(all.sorted(), all)
        assertEquals(3, all.toSet().size)
    }

    @Test fun ackAfterTrimKeepsNewerEvents() {
        val f = file()
        val q = PendingEventQueue(f, maxEvents = 4, trimTo = 2)
        for (i in 1..3) q.append(event(i), "m")
        val drained = q.drainBlocking()!!
        for (i in 4..5) q.append(event(i), "m")
        q.flush()
        q.acknowledge(seqs(drained).max())
        q.flush()
        val text = f.readText()
        assertTrue(text.contains("t4") && text.contains("t5"))
        assertFalse(text.contains("t3"))
    }

    @Test fun unreadableFileIsLeftUntouched() {
        val f = file()
        f.mkdirs() // a directory cannot be read as a file
        val q = PendingEventQueue(f)
        q.append(event(1), "m")
        q.acknowledge(Long.MAX_VALUE)
        q.flush()
        assertTrue(f.isDirectory)
        assertEquals(null, q.drainBlocking())
    }

    @Test fun linesWithoutSeqAreIgnored() {
        val f = file()
        f.writeText("{\"title\":\"old\",\"timestamp\":${System.currentTimeMillis()}}\n")
        val q = PendingEventQueue(f)
        q.append(event(1), "m")
        assertEquals(listOf("t1"), titles(q))
    }

    @Test fun resetDeliveredSendsUnackedEventsAgain() {
        val q = PendingEventQueue(file())
        q.append(event(1), "m")
        assertEquals(1, q.drainBlocking()!!.size)
        assertEquals(0, q.drainBlocking()!!.size)
        q.resetDelivered()
        assertEquals(1, q.drainBlocking()!!.size)
    }
}
