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

    @Test fun anUnacknowledgedEventIsReplayedOnceAfterARestart() {
        val f = file()
        val first = PendingEventQueue(f)
        first.append(event(1), "m")
        val handedOut = first.drainBlocking()!!
        assertEquals(1, handedOut.size)
        // The process dies before Dart acknowledges: a new queue reads the same file.
        val restarted = PendingEventQueue(f)
        val again = restarted.drainBlocking()!!
        assertEquals(listOf("t1"), again.map { it["title"] })
        assertEquals(handedOut[0]["seq"], again[0]["seq"])
        // It is handed out once per session, not on every drain.
        assertTrue(restarted.drainBlocking()!!.isEmpty())
        restarted.acknowledge((again[0]["seq"] as Number).toLong())
        restarted.flush()
        assertTrue(PendingEventQueue(f).drainBlocking()!!.isEmpty())
    }

    @Test fun theTestNotificationFlagIsKept() {
        val q = PendingEventQueue(file())
        q.append(event(1) + ("isTestNotification" to true), "m")
        q.append(event(2), "m")
        val events = q.drainBlocking()!!
        assertEquals(true, events[0]["isTestNotification"])
        assertFalse(events[1].containsKey("isTestNotification"))
    }

    @Test fun theLiveFlagIsKept() {
        val q = PendingEventQueue(file())
        q.append(event(1) + ("live" to true), "m")
        q.append(event(2), "m")
        val events = q.drainBlocking()!!
        assertEquals(true, events[0]["live"])
        assertFalse(events[1].containsKey("live"))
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

    private val post = "onNotificationReceived"
    private val gone = "onNotificationRemoved"

    private fun keyed(title: String, key: String) = mapOf<String, Any?>(
        "packageName" to "com.a", "title" to title, "id" to 1, "key" to key,
    )

    @Test fun manyUpdatesOfOneKeyDoNotPushOutDistinctPosts() {
        val f = file()
        val q = PendingEventQueue(f)
        for (i in 1..10) q.append(keyed("real$i", "0|com.a|$i|null|1"), post)
        for (i in 1..600) q.append(keyed("progress$i", "0|com.dl|7|null|1"), post)
        q.flush()
        val events = q.drainBlocking()!!
        val titles = events.map { it["title"] }
        assertEquals(11, titles.size)
        for (i in 1..10) assertTrue(titles.contains("real$i"))
        assertTrue(titles.contains("progress600"))
        assertFalse(titles.contains("progress599"))
        assertEquals(11, f.readLines().size)
    }

    @Test fun ackBySeqStillWorksAfterReplacement() {
        val f = file()
        val q = PendingEventQueue(f)
        q.append(keyed("a1", "ka"), post)
        q.append(keyed("b1", "kb"), post)
        q.append(keyed("a2", "ka"), post)
        val drained = q.drainBlocking()!!
        assertEquals(listOf("b1", "a2"), drained.map { it["title"] })
        assertEquals(drained.map { (it["seq"] as Number).toLong() }.sorted(), drained.map { (it["seq"] as Number).toLong() })
        q.acknowledge((drained[0]["seq"] as Number).toLong())
        q.append(keyed("a3", "ka"), post)
        q.flush()
        assertEquals(listOf("a3"), titles(q))
        q.acknowledge(Long.MAX_VALUE)
        q.flush()
        assertFalse(f.exists())
    }

    @Test fun aPostAfterARemovalOfTheSameKeyIsANewNotification() {
        val q = PendingEventQueue(file())
        q.append(keyed("first", "k"), post)
        q.append(keyed("first", "k"), gone)
        q.append(keyed("second", "k"), post)
        val events = q.drainBlocking()!!
        assertEquals(listOf(post, gone, post), events.map { it["method"] })
        assertEquals(listOf("first", "first", "second"), events.map { it["title"] })
    }

    @Test fun aRemovalKeepsItsOrderAfterItsPostAndBeforeLaterPostsOfOtherKeys() {
        val q = PendingEventQueue(file())
        q.append(keyed("a", "ka"), post)
        q.append(keyed("b", "kb"), post)
        q.append(keyed("a", "ka"), gone)
        q.append(keyed("b2", "kb"), post)
        val events = q.drainBlocking()!!
        assertEquals(listOf("a:onNotificationReceived", "a:onNotificationRemoved", "b2:onNotificationReceived"),
            events.map { "${it["title"]}:${it["method"]}" })
    }

    @Test fun queueKeepsLookingKeysUpAfterARestart() {
        val f = file()
        val q1 = PendingEventQueue(f)
        q1.append(keyed("old", "k"), post)
        q1.flush()
        val q2 = PendingEventQueue(f)
        q2.append(keyed("new", "k"), post)
        assertEquals(listOf("new"), titles(q2))
    }

    @Test fun whenFullRemovalsAreDroppedBeforeDistinctPosts() {
        val dropped = mutableListOf<Int>()
        val q = PendingEventQueue(file(), maxEvents = 10, trimTo = 6, onDropped = { dropped.add(it) })
        for (i in 1..5) q.append(keyed("p$i", "k$i"), post)
        for (i in 1..5) q.append(keyed("p$i", "k$i"), gone)
        q.flush()
        q.append(keyed("p6", "k6"), post)
        q.flush()
        // 10 lines in, room for 5 plus the new one: five removals go, all posts stay.
        val left = q.drainBlocking()!!
        assertEquals(listOf("p1", "p2", "p3", "p4", "p5", "p6"), left.map { it["title"] })
        assertTrue(left.all { it["method"] == post })
        assertEquals(listOf(5), dropped)
    }

    @Test fun whenFullAndAllDistinctTheOldestPostsGoFirst() {
        val dropped = mutableListOf<Int>()
        val q = PendingEventQueue(file(), maxEvents = 10, trimTo = 6, onDropped = { dropped.add(it) })
        for (i in 1..10) q.append(keyed("p$i", "k$i"), post)
        q.flush()
        q.append(keyed("p11", "k11"), post)
        assertEquals(listOf("p6", "p7", "p8", "p9", "p10", "p11"), titles(q))
        assertEquals(listOf(5), dropped)
    }

    @Test fun postsWithoutKeysAreNeverReplaced() {
        val q = PendingEventQueue(file())
        q.append(mapOf("title" to "x", "packageName" to "a"), post)
        q.append(mapOf("title" to "y", "packageName" to "a"), post)
        assertEquals(listOf("x", "y"), titles(q))
    }

    private fun rawLine(method: String, key: String, title: String, seq: Int) =
        "{\"method\":\"$method\",\"key\":\"$key\",\"title\":\"$title\",\"seq\":$seq," +
            "\"timestamp\":${System.currentTimeMillis()}}"

    @Test fun whenFullAnOlderPostOfTheSameKeyGoesBeforeADistinctPost() {
        val f = file()
        // A file written by an older version: two posts of key k with no removal between.
        f.writeText(
            listOf(
                rawLine(post, "a", "a", 1), rawLine(post, "k", "k-old", 2),
                rawLine(post, "b", "b", 3), rawLine(post, "k", "k-new", 4),
            ).joinToString("\n") + "\n",
        )
        val q = PendingEventQueue(f, maxEvents = 4, trimTo = 4)
        q.append(keyed("c", "kc"), post)
        assertEquals(listOf("a", "b", "k-new", "c"), titles(q))
    }

    @Test fun aThrowingDropCallbackDoesNotLoseTheEvent() {
        val q = PendingEventQueue(file(), maxEvents = 3, trimTo = 2, onDropped = { throw IllegalStateException("x") })
        for (i in 1..3) q.append(keyed("p$i", "k$i"), post)
        q.append(keyed("p4", "k4"), post)
        assertEquals(listOf("p3", "p4"), titles(q))
    }

    @Test fun anEmptyKeyIsNeverUsedToReplace() {
        val q = PendingEventQueue(file())
        q.append(keyed("x", ""), post)
        q.append(keyed("y", ""), post)
        assertEquals(listOf("x", "y"), titles(q))
    }

    @Test fun appendAndWaitReturnsOnlyOnceTheEventIsInTheFile() {
        val f = file()
        val q = PendingEventQueue(f)
        assertTrue(q.appendAndWait(event(1), "onNotificationReceived"))
        // No flush: the line is on disk when the call returns.
        assertTrue(f.readText().contains("\"t1\""))
        assertEquals(listOf("t1"), titles(q))
    }

    @Test fun appendAndWaitKeepsTheOrderOfEarlierAppends() {
        val q = PendingEventQueue(file())
        q.append(event(1), "onNotificationReceived")
        assertTrue(q.appendAndWait(event(2), "onNotificationReceived"))
        assertEquals(listOf("t1", "t2"), titles(q))
    }

    @Test fun appendAndWaitReportsAFailedWrite() {
        // The queue file's parent is a regular file, so the write cannot succeed.
        val blocker = tmp.newFile("blocker")
        val q = PendingEventQueue(File(blocker, "q.jsonl"))
        assertFalse(q.appendAndWait(event(1), "onNotificationReceived"))
    }

    @Test fun clipKeepsWhatTheQueueKeeps() {
        val long = "x".repeat(PendingEventQueue.MAX_STRING + 50)
        assertEquals(PendingEventQueue.MAX_STRING, PendingEventQueue.clip(long).length)
        assertEquals("short", PendingEventQueue.clip("short"))
    }

    // --- events whose notification the listener already removed from the shade ---

    private val postM = "onNotificationReceived"

    private fun removedEvent(title: String, key: String) = keyed(title, key)

    @Test fun anOldEventMarkedRemovedNativelyIsStillHandedOut() {
        val f = file()
        val old = System.currentTimeMillis() - 5L * 24 * 3600_000
        val q = PendingEventQueue(f)
        assertTrue(q.appendAndWait(removedEvent("gone", "k1"), postM, queuedAtMs = old, removedNatively = true))
        q.append(keyed("plain", "k2"), postM, queuedAtMs = old)
        q.flush()
        val events = PendingEventQueue(f).drainBlocking()!!
        assertEquals(listOf("gone"), events.map { it["title"] })
        assertEquals(true, events[0]["removedNatively"])
    }

    @Test fun aTrimKeepsMarkedEventsAndDropsUnmarkedOnesFirst() {
        val dropped = mutableListOf<Int>()
        val q = PendingEventQueue(file(), maxEvents = 6, trimTo = 4, onDropped = { dropped.add(it) })
        q.appendAndWait(removedEvent("m1", "a"), postM, removedNatively = true)
        q.appendAndWait(removedEvent("m2", "b"), postM, removedNatively = true)
        for (i in 1..4) q.append(keyed("p$i", "p$i"), postM)
        q.append(keyed("p5", "p5"), postM) // over the cap: trims
        val kept = titles(q)
        assertTrue(kept.containsAll(listOf("m1", "m2", "p5")))
        assertTrue(dropped.sum() > 0)
        assertTrue(kept.size <= 4)
    }

    @Test fun markedEventsAreKeptEvenWhenTheyAloneFillTheQueue() {
        val q = PendingEventQueue(file(), maxEvents = 4, trimTo = 2)
        for (i in 1..4) q.appendAndWait(removedEvent("m$i", "m$i"), postM, removedNatively = true)
        q.append(keyed("p", "p"), postM)
        assertEquals(listOf("m1", "m2", "m3", "m4", "p"), titles(q))
    }

    @Test fun onlyPastTheHardCapAreTheOldestMarkedEventsDropped() {
        val dropped = mutableListOf<Int>()
        val q = PendingEventQueue(
            file(), maxEvents = 4, trimTo = 2, onDropped = { dropped.add(it) }, flaggedHardCap = 3,
        )
        for (i in 1..4) q.appendAndWait(removedEvent("m$i", "m$i"), postM, removedNatively = true)
        q.append(keyed("p", "p"), postM)
        assertEquals(listOf("m2", "m3", "m4", "p"), titles(q))
        assertTrue(dropped.sum() >= 1)
    }

    @Test fun clearKeepsMarkedEvents() {
        val f = file()
        val q = PendingEventQueue(f)
        q.appendAndWait(removedEvent("gone", "k1"), postM, removedNatively = true)
        q.append(keyed("plain", "k2"), postM)
        q.clear()
        q.flush()
        assertEquals(listOf("gone"), PendingEventQueue(f).drainBlocking()!!.map { it["title"] })
    }

    @Test fun clearDeletesTheFileWhenNothingIsMarked() {
        val f = file()
        val q = PendingEventQueue(f)
        q.append(keyed("plain", "k2"), postM)
        q.clear()
        q.flush()
        assertFalse(f.exists())
    }

    @Test fun aNewerPostNeverReplacesAMarkedOne() {
        val q = PendingEventQueue(file())
        q.appendAndWait(removedEvent("v1", "k"), postM, removedNatively = true)
        q.append(keyed("v2", "k"), postM)
        assertEquals(listOf("v1", "v2"), titles(q))
    }

    @Test fun anUnmarkedPostIsStillReplacedByANewerOne() {
        val q = PendingEventQueue(file())
        q.append(keyed("v1", "k"), postM)
        q.append(keyed("v2", "k"), postM)
        assertEquals(listOf("v2"), titles(q))
    }

    @Test fun aMarkedPostReplacesAnOlderUnmarkedOne() {
        val q = PendingEventQueue(file())
        q.append(keyed("v1", "k"), postM)
        q.appendAndWait(removedEvent("v2", "k"), postM, removedNatively = true)
        assertEquals(listOf("v2"), titles(q))
    }

    @Test fun theMarkSurvivesARestartAndStillBlocksReplacement() {
        val f = file()
        PendingEventQueue(f).appendAndWait(removedEvent("v1", "k"), postM, removedNatively = true)
        val q = PendingEventQueue(f)
        q.append(keyed("v2", "k"), postM)
        assertEquals(listOf("v1", "v2"), titles(q))
    }

    @Test fun anAcknowledgedMarkedEventLeavesTheFile() {
        val f = file()
        val q = PendingEventQueue(f)
        q.appendAndWait(removedEvent("gone", "k"), postM, removedNatively = true)
        val seq = (q.drainBlocking()!![0]["seq"] as Number).toLong()
        q.acknowledge(seq)
        q.flush()
        assertEquals(0, PendingEventQueue(f).drainBlocking()!!.size)
    }

    @Test fun sizeCountsTheLinesInTheFile() {
        val q = PendingEventQueue(file())
        assertEquals(0, q.size())
        q.append(keyed("a", "a"), postM)
        q.append(keyed("b", "b"), postM)
        assertEquals(2, q.size())
    }

    @Test fun aTrimDoesNotDropAnOldMarkedEventAsStale() {
        val old = System.currentTimeMillis() - 5L * 24 * 3600_000
        val q = PendingEventQueue(file(), maxEvents = 3, trimTo = 2)
        q.appendAndWait(removedEvent("gone", "g"), postM, queuedAtMs = old, removedNatively = true)
        q.append(keyed("p1", "p1"), postM)
        q.append(keyed("p2", "p2"), postM)
        q.append(keyed("p3", "p3"), postM) // trims
        assertTrue(titles(q).contains("gone"))
    }
}
