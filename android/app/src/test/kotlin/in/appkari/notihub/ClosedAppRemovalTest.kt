package `in`.appkari.notihub

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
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

    private val rules = IgnoreRules.parse(
        "[{\"id\":\"1\",\"rule\":{\"name\":\"a\",\"action\":\"ignore\",\"packages\":[\"com.spam\"]}}," +
            "{\"id\":\"2\",\"rule\":{\"name\":\"b\",\"action\":\"ignore\",\"anyWords\":[\"sale\"]}}," +
            "{\"id\":\"3\",\"rule\":{\"name\":\"c\",\"action\":\"ignore\",\"notWords\":[\"keepme\"],\"channels\":[\"promo\"]}}," +
            "{\"id\":\"4\",\"rule\":{\"name\":\"d\",\"action\":\"ignore\",\"fromHour\":2,\"toHour\":3,\"packages\":[\"com.night\"]}}]",
    )!!
    private val utc = java.util.TimeZone.getTimeZone("UTC")

    private fun ignored(
        pkg: String = "com.shop",
        title: String = "t",
        body: String = "b",
        channelId: String? = null,
        postTime: Long = 0L,
        now: Long = 0L,
        zone: java.util.TimeZone = utc,
        rules: IgnoreRules? = this.rules,
        own: String = "in.appkari.notihub",
    ) = ClosedAppRemoval.isIgnored(rules, own, pkg, "App", channelId, null, title, body, postTime, now, zone)

    // --- queueing decision ---

    @Test fun queuesForRemovalOnlyWhenEverythingIsSafe() {
        assertTrue(ClosedAppRemoval.shouldQueueForRemoval(true, false, true, 0))
        assertTrue(ClosedAppRemoval.shouldQueueForRemoval(true, false, true, ClosedAppRemoval.MAX_BACKLOG))
        assertFalse(ClosedAppRemoval.shouldQueueForRemoval(true, false, true, ClosedAppRemoval.MAX_BACKLOG + 1))
        assertFalse(ClosedAppRemoval.shouldQueueForRemoval(true, false, true, null))
        assertFalse(ClosedAppRemoval.shouldQueueForRemoval(true, false, false, 0))
        assertFalse(ClosedAppRemoval.shouldQueueForRemoval(true, true, true, 0))
        assertFalse(ClosedAppRemoval.shouldQueueForRemoval(true, null, true, 0))
        assertFalse(ClosedAppRemoval.shouldQueueForRemoval(false, false, true, 0))
        assertFalse(ClosedAppRemoval.shouldQueueForRemoval(null, false, true, 0))
    }

    // --- live versus not live ---

    @Test fun onlyAPostWithoutALiveDartSideIsWaitedFor() {
        assertTrue(ClosedAppRemoval.waitsForDurableWrite(live = false, confirmDurable = true))
        assertFalse(ClosedAppRemoval.waitsForDurableWrite(live = true, confirmDurable = true))
        assertFalse(ClosedAppRemoval.waitsForDurableWrite(live = false, confirmDurable = false))
    }

    @Test fun theOutcomeSaysWhoRemoves() {
        assertEquals(Delivery.LIVE, ClosedAppRemoval.outcome(true, true, true))
        assertEquals(Delivery.LIVE, ClosedAppRemoval.outcome(true, false, false))
        assertEquals(Delivery.QUEUED_DURABLY, ClosedAppRemoval.outcome(false, true, true))
        assertEquals(Delivery.NOT_QUEUED, ClosedAppRemoval.outcome(false, true, false))
        assertEquals(Delivery.QUEUED_UNCONFIRMED, ClosedAppRemoval.outcome(false, false, false))
    }

    // --- judging a post the way the queue and the app see it ---

    @Test fun ownPackageIsLeftToTheApp() {
        assertNull(ignored(pkg = "in.appkari.notihub"))
    }

    @Test fun noUsableRulesMeansNoAnswer() {
        assertNull(ignored(rules = null))
    }

    @Test fun matchesAndMissesLikeTheApp() {
        assertEquals(true, ignored(pkg = "com.spam"))
        assertEquals(true, ignored(body = "Big SALE"))
        assertEquals(false, ignored())
        assertEquals(true, ignored(channelId = "promo-1"))
        assertEquals(false, ignored(channelId = "promo-1", body = "keepme"))
    }

    @Test fun textIsClippedLikeTheQueueBeforeJudging() {
        val filler = "x".repeat(PendingEventQueue.MAX_STRING)
        // The word is past the 2000 characters the queue keeps: the app never sees it.
        assertEquals(false, ignored(body = filler + " sale"))
        assertEquals(true, ignored(body = filler.dropLast(5) + " sale"))
        // A word that only the clipped-off tail excludes does not exclude.
        assertEquals(true, ignored(channelId = "promo", body = filler + "keepme"))
    }

    @Test fun clipDoesNotEndOnHalfASurrogatePair() {
        val s = "a".repeat(PendingEventQueue.MAX_STRING - 1) + "\uD83C\uDF89tail"
        val clipped = PendingEventQueue.clip(s)
        assertEquals(PendingEventQueue.MAX_STRING - 1, clipped.length)
        assertFalse(Character.isHighSurrogate(clipped.last()))
        // A pair that fits whole is kept.
        val fits = "a".repeat(PendingEventQueue.MAX_STRING - 2) + "\uD83C\uDF89tail"
        assertEquals(PendingEventQueue.MAX_STRING, PendingEventQueue.clip(fits).length)
    }

    @Test fun theHourIsThatOfThePostTimeInTheDeviceZone() {
        val twoAmUtc = 2 * 3600_000L + 5 * 60_000L
        assertEquals(2, ClosedAppRemoval.hourOfPost(twoAmUtc, twoAmUtc + 1000, utc))
        val tokyo = java.util.TimeZone.getTimeZone("Asia/Tokyo")
        assertEquals(11, ClosedAppRemoval.hourOfPost(twoAmUtc, twoAmUtc + 1000, tokyo))
        assertEquals(true, ignored(pkg = "com.night", postTime = twoAmUtc, now = twoAmUtc + 1000))
        assertEquals(false, ignored(pkg = "com.night", postTime = twoAmUtc, now = twoAmUtc + 1000, zone = tokyo))
    }

    @Test fun aPostTimeInTheFutureIsJudgedAtNow() {
        val twoAmUtc = 2 * 3600_000L + 5 * 60_000L
        val fourAmUtc = 4 * 3600_000L
        // The post claims 02:05 but it is 04:00 now of an earlier day clock: clamp to now.
        assertEquals(4, ClosedAppRemoval.hourOfPost(fourAmUtc + 3600_000L, fourAmUtc, utc))
        assertEquals(2, ClosedAppRemoval.hourOfPost(twoAmUtc, fourAmUtc, utc))
        assertEquals(false, ignored(pkg = "com.night", postTime = fourAmUtc + 3600_000L, now = fourAmUtc))
    }

    @Test fun textThatCannotBeJudgedGivesNoAnswer() {
        assertNull(ignored(body = "\u0130 sale"))
    }
}
