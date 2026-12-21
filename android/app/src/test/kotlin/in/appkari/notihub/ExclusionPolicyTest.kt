package `in`.appkari.notihub

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ExclusionPolicyTest {
    private val own = "in.appkari.notihub"
    private val apps = setOf(own, "com.blocked")
    private val channels = setOf("com.chat|promo")

    private fun excluded(pkg: String, test: Boolean = false, channel: String? = null, ownPkg: String? = own) =
        ExclusionPolicy.isExcluded(pkg, channel, test, ownPkg, apps, channels)

    @Test fun ownTestNotificationIsAllowed() {
        assertFalse(excluded(own, test = true))
    }

    @Test fun ownNotificationWithoutTheExtraStaysExcluded() {
        assertTrue(excluded(own, test = false))
    }

    @Test fun ownNotificationIsExcludedEvenWhenTheAppsListLacksIt() {
        assertTrue(ExclusionPolicy.isExcluded(own, null, false, own, emptySet(), emptySet()))
    }

    @Test fun otherExcludedPackageStaysExcludedEvenWithTheTestExtra() {
        assertTrue(excluded("com.blocked", test = true))
        assertTrue(excluded("com.blocked"))
    }

    @Test fun excludedChannelStaysExcluded() {
        assertTrue(excluded("com.chat", channel = "promo"))
        assertFalse(excluded("com.chat", channel = "messages"))
    }

    @Test fun otherPackageIsNotExcluded() {
        assertFalse(excluded("com.example"))
    }

    @Test fun unknownOwnPackageFallsBackToTheAppsList() {
        assertTrue(excluded(own, test = true, ownPkg = null))
    }
}
