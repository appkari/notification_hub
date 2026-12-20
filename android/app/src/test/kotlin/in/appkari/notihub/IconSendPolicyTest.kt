package `in`.appkari.notihub

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class IconSendPolicyTest {
    @Test fun aNewPackageNeedsItsIcon() {
        assertTrue(IconSendPolicy().needsIcon("com.a", "1"))
    }

    @Test fun aSentIconIsNotSentAgain() {
        val p = IconSendPolicy()
        p.markSent("com.a", "1")
        assertFalse(p.needsIcon("com.a", "1"))
        // Another package is independent.
        assertTrue(p.needsIcon("com.b", "1"))
    }

    @Test fun aChangedVersionSendsItAgain() {
        val p = IconSendPolicy()
        p.markSent("com.a", "1")
        assertTrue(p.needsIcon("com.a", "2"))
        p.markSent("com.a", "2")
        assertFalse(p.needsIcon("com.a", "2"))
        assertTrue(p.needsIcon("com.a", "1"))
    }

    @Test fun askingDoesNotRecordAnything() {
        val p = IconSendPolicy()
        assertTrue(p.needsIcon("com.a", "1"))
        assertTrue(p.needsIcon("com.a", "1"))
    }

    @Test fun aForgottenIconIsOfferedAgain() {
        val p = IconSendPolicy()
        p.markSent("com.a", "1")
        p.forget("com.a")
        assertTrue(p.needsIcon("com.a", "1"))
    }

    @Test fun clearingStartsOver() {
        val p = IconSendPolicy()
        p.markSent("com.a", "1")
        p.markSent("com.b", "1")
        p.clear()
        assertTrue(p.needsIcon("com.a", "1"))
        assertTrue(p.needsIcon("com.b", "1"))
    }
}
