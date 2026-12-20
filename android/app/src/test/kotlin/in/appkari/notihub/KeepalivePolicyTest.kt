package `in`.appkari.notihub

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class KeepalivePolicyTest {
    @Test fun runsOnlyWhenListeningAndKeepaliveAreBothOn() {
        assertTrue(KeepalivePolicy.shouldRun(listeningEnabled = true, keepaliveEnabled = true))
        assertFalse(KeepalivePolicy.shouldRun(listeningEnabled = true, keepaliveEnabled = false))
        assertFalse(KeepalivePolicy.shouldRun(listeningEnabled = false, keepaliveEnabled = true))
        assertFalse(KeepalivePolicy.shouldRun(listeningEnabled = false, keepaliveEnabled = false))
    }
}
