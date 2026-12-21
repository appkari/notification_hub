package `in`.appkari.notihub

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class IgnoreRulesMirrorTest {
    private class FakeStore(var rules: String? = null, var pending: Boolean = false) : IgnoreRulesMirror.Store {
        var writes = 0
        var onRead: (() -> Unit)? = null
        override fun readRules(): String? {
            onRead?.invoke()
            return rules
        }
        override fun readPending(): Boolean = pending
        override fun write(rulesJson: String?, pending: Boolean) {
            rules = rulesJson
            this.pending = pending
            writes++
        }
    }

    private val hide = "[{\"id\":\"1\",\"rule\":{\"name\":\"a\",\"action\":\"ignore\",\"packages\":[\"x\"]}}]"
    private val other = "[{\"id\":\"2\",\"rule\":{\"name\":\"b\",\"action\":\"ignore\",\"packages\":[\"y\"]}}]"

    @Test fun nothingPushedMeansNothingIsUsable() {
        assertNull(IgnoreRulesMirror(FakeStore()).usable())
    }

    @Test fun savedRulesAreReadOnFirstUse() {
        val m = IgnoreRulesMirror(FakeStore(rules = hide))
        assertNotNull(m.usable())
        assertEquals(1, m.usable()!!.size)
    }

    @Test fun unreadableSavedRulesAreNotUsable() {
        assertNull(IgnoreRulesMirror(FakeStore(rules = "garbage")).usable())
    }

    @Test fun aPendingMarkMakesTheRulesUnusableUntilAGoodPush() {
        val store = FakeStore(rules = hide)
        val m = IgnoreRulesMirror(store)
        assertNotNull(m.usable())
        m.markPending()
        assertNull(m.usable())
        assertTrue(store.pending)
        assertEquals("the old rules are kept while pending", hide, store.rules)
        assertTrue(m.set(other))
        assertFalse(store.pending)
        assertNotNull(m.usable())
    }

    @Test fun aPendingMarkSurvivesARestart() {
        val store = FakeStore(rules = hide)
        IgnoreRulesMirror(store).markPending()
        assertNull(IgnoreRulesMirror(store).usable())
    }

    @Test fun anUnreadablePushForgetsTheRulesAndKeepsThePendingMark() {
        val store = FakeStore(rules = hide)
        val m = IgnoreRulesMirror(store)
        m.markPending()
        assertFalse(m.set("garbage"))
        assertNull(m.usable())
        assertNull(store.rules)
        assertTrue(store.pending)
        // A later good push recovers.
        assertTrue(m.set(hide))
        assertNotNull(m.usable())
    }

    @Test fun anUnreadablePushWithoutAMarkStillMakesThemUnusable() {
        val m = IgnoreRulesMirror(FakeStore(rules = hide))
        assertFalse(m.set("garbage"))
        assertNull(m.usable())
    }

    @Test fun aLateFirstLoadNeverOverwritesANewerPush() {
        // The first read is slow (a worker thread); a push arrives meanwhile.
        val reading = CountDownLatch(1)
        val release = CountDownLatch(1)
        val store = FakeStore(rules = hide)
        store.onRead = {
            reading.countDown()
            release.await(2, TimeUnit.SECONDS)
        }
        val m = IgnoreRulesMirror(store)
        val pool = Executors.newFixedThreadPool(2)
        try {
            val loader = pool.submit<IgnoreRules?> { m.usable() }
            assertTrue(reading.await(2, TimeUnit.SECONDS))
            val pusher = pool.submit<Boolean> { m.set(other) }
            // The push waits for the load; both finish once it is released.
            release.countDown()
            loader.get(2, TimeUnit.SECONDS)
            assertTrue(pusher.get(2, TimeUnit.SECONDS))
        } finally {
            pool.shutdownNow()
        }
        assertEquals(other, store.rules)
        val usable = m.usable()!!
        assertEquals(1, usable.size)
        assertEquals(
            true,
            usable.isIgnored(RuleCandidate("y", "A", null, null, "t", "b"), 12),
        )
        assertEquals(
            false,
            usable.isIgnored(RuleCandidate("x", "A", null, null, "t", "b"), 12),
        )
    }
}
