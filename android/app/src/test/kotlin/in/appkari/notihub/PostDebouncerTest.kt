package `in`.appkari.notihub

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PostDebouncerTest {
    /** Replays what the service does and returns what it sent, in order. */
    private class Sim {
        val d = PostDebouncer<String>()
        val sent = mutableListOf<String>()
        fun post(key: String, text: String) { if (d.onPost(key, text)) sent.add("post:$text") }
        fun timer(key: String) { d.onTimer(key)?.let { sent.add("post:$it") } }
        fun removed(key: String) { d.onRemoved(key)?.let { sent.add("post:$it") }; sent.add("removed:$key") }
    }

    @Test fun firstPostIsSentAtOnce() {
        val s = Sim()
        s.post("k", "a")
        assertEquals(listOf("post:a"), s.sent)
        assertFalse(s.d.hasHeld("k"))
    }

    @Test fun burstOfUpdatesCollapsesToFirstPlusLast() {
        val s = Sim()
        for (i in 1..50) s.post("k", "u$i")
        assertEquals(listOf("post:u1"), s.sent)
        s.timer("k")
        assertEquals(listOf("post:u1", "post:u50"), s.sent)
        s.timer("k")
        assertEquals(2, s.sent.size)
    }

    @Test fun postThenRemovalWithinTheWindowSendsPostThenRemoval() {
        val s = Sim()
        s.post("k", "otp")
        s.removed("k")
        assertEquals(listOf("post:otp", "removed:k"), s.sent)
    }

    @Test fun removalSendsTheHeldUpdateFirst() {
        val s = Sim()
        s.post("k", "a")
        s.post("k", "b")
        s.removed("k")
        assertEquals(listOf("post:a", "post:b", "removed:k"), s.sent)
        s.timer("k")
        assertEquals(3, s.sent.size)
    }

    @Test fun aPostAfterARemovalIsANewFirstPost() {
        val s = Sim()
        s.post("k", "a"); s.removed("k"); s.post("k", "again")
        assertEquals(listOf("post:a", "removed:k", "post:again"), s.sent)
    }

    @Test fun keysAreIndependent() {
        val s = Sim()
        s.post("a", "a1"); s.post("b", "b1"); s.post("a", "a2"); s.post("b", "b2")
        assertEquals(listOf("post:a1", "post:b1"), s.sent)
        s.timer("a"); s.timer("b")
        assertEquals(listOf("post:a1", "post:b1", "post:a2", "post:b2"), s.sent)
    }

    @Test fun takeHandsOverTheHeldUpdateOnce() {
        val d = PostDebouncer<String>()
        d.onPost("k", "a"); d.onPost("k", "b")
        assertEquals("b", d.take("k"))
        assertNull(d.take("k"))
        assertNull(d.onTimer("k"))
    }

    @Test fun knownKeysAreBounded() {
        val d = PostDebouncer<String>(maxKnownKeys = 3)
        for (i in 1..4) assertTrue(d.onPost("k$i", "x"))
        // k1 was forgotten, so its next post is sent at once instead of held.
        assertTrue(d.onPost("k1", "again"))
        assertFalse(d.onPost("k4", "update"))
    }

    @Test fun evictingAKnownKeyKeepsItsHeldUpdate() {
        val d = PostDebouncer<String>(maxKnownKeys = 2)
        assertTrue(d.onPost("k1", "a"))
        assertFalse(d.onPost("k1", "b"))
        assertTrue(d.onPost("k2", "x"))
        assertTrue(d.onPost("k3", "y")) // pushes k1 out of the known set
        assertEquals("b", d.onTimer("k1"))
    }
}
