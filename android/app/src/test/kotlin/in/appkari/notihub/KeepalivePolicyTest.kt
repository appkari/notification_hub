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

    @Test fun startsOnlyWhenWantedAndNotRunning() {
        assertTrue(KeepalivePolicy.shouldStart(running = false, listeningEnabled = true, keepaliveEnabled = true))
        assertFalse(KeepalivePolicy.shouldStart(running = true, listeningEnabled = true, keepaliveEnabled = true))
        assertFalse(KeepalivePolicy.shouldStart(running = false, listeningEnabled = true, keepaliveEnabled = false))
        assertFalse(KeepalivePolicy.shouldStart(running = false, listeningEnabled = false, keepaliveEnabled = true))
    }
}
