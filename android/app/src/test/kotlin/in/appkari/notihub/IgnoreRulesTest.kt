package `in`.appkari.notihub

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class IgnoreRulesTest {
    // The vectors are shared with test/ignore_rule_parity_test.dart. Gradle runs
    // the tests in android/app, so look upwards for the repository's test folder.
    private fun vectors(): JSONObject {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        while (dir != null) {
            val f = File(dir, "test/fixtures/ignore_rule_vectors.json")
            if (f.isFile) return JSONObject(f.readText())
            dir = dir.parentFile
        }
        throw AssertionError("test/fixtures/ignore_rule_vectors.json not found")
    }

    private fun candidate(n: JSONObject) = RuleCandidate(
        packageName = n.getString("packageName"),
        appName = n.getString("appName"),
        channelId = if (n.isNull("channelId")) null else n.getString("channelId"),
        channelName = if (n.isNull("channelName")) null else n.getString("channelName"),
        title = n.getString("title"),
        body = n.getString("body"),
    )

    private fun rules(vararg json: String): IgnoreRules =
        IgnoreRules.parse("[" + json.joinToString(",") + "]")!!

    private fun stored(rule: String, enabled: Boolean? = null, id: String = "1"): String =
        "{\"id\":\"$id\"" + (if (enabled != null) ",\"enabled\":$enabled" else "") + ",\"rule\":$rule}"

    private fun note(
        pkg: String = "com.shop",
        app: String = "Shop",
        title: String = "t",
        body: String = "b",
        channelId: String? = null,
        channelName: String? = null,
    ) = RuleCandidate(pkg, app, channelId, channelName, title, body)

    @Test fun everySharedVectorGivesTheSameAnswerAsDart() {
        val cases = vectors().getJSONArray("cases")
        assertTrue(cases.length() > 20)
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val parsed = IgnoreRules.parse(c.getJSONArray("rules").toString())
            assertNotNull("rules of '${c.getString("name")}' must be readable", parsed)
            val got = parsed!!.isIgnored(candidate(c.getJSONObject("notification")), c.getInt("hour"))
            if (c.optBoolean("nativeJudgeable", true)) {
                assertEquals(c.getString("name"), c.getBoolean("ignored"), got)
            } else {
                assertNull(c.getString("name"), got)
            }
        }
    }

    @Test fun everyInvalidVectorIsRefused() {
        val invalid = vectors().getJSONArray("invalidRules")
        assertTrue(invalid.length() > 10)
        for (i in 0 until invalid.length()) {
            val v = invalid.getJSONObject(i)
            val json = JSONArray().put(v.get("entry")).toString()
            assertNull(v.getString("name"), IgnoreRules.parse(json))
        }
    }

    @Test fun missingRulesAreNotJudged() {
        assertNull(IgnoreRules.parse(null))
    }

    @Test fun unreadableRulesAreNotJudged() {
        assertNull(IgnoreRules.parse(""))
        assertNull(IgnoreRules.parse("not json"))
        assertNull(IgnoreRules.parse("{}"))
        assertNull(IgnoreRules.parse("[1]"))
    }

    @Test fun oneInvalidEntryMakesTheWholeListUnreadable() {
        val good = stored("{\"name\":\"a\",\"action\":\"ignore\",\"packages\":[\"x\"]}")
        val bad = stored("{\"name\":\"\",\"action\":\"ignore\",\"packages\":[\"x\"]}", id = "2")
        assertNull(IgnoreRules.parse("[$good,$bad]"))
    }

    @Test fun anEmptyListIsReadableAndKeepsEverything() {
        val r = IgnoreRules.parse("[]")
        assertNotNull(r)
        assertEquals(0, r!!.size)
        assertEquals(false, r.isIgnored(note(), 12))
    }

    @Test fun onlyEnabledHideRulesAreKept() {
        val r = rules(
            stored("{\"name\":\"hide\",\"action\":\"ignore\",\"packages\":[\"a\"]}", id = "1"),
            stored("{\"name\":\"off\",\"action\":\"ignore\",\"packages\":[\"b\"]}", enabled = false, id = "2"),
            stored("{\"name\":\"snz\",\"action\":\"snooze\",\"snoozeMinutes\":5,\"packages\":[\"c\"]}", id = "3"),
            stored("{\"name\":\"imp\",\"action\":\"important\",\"packages\":[\"d\"]}", id = "4"),
        )
        assertEquals(1, r.size)
        assertEquals(true, r.isIgnored(note(pkg = "a"), 12))
        assertEquals(false, r.isIgnored(note(pkg = "b"), 12))
        assertEquals(false, r.isIgnored(note(pkg = "c"), 12))
        assertEquals(false, r.isIgnored(note(pkg = "d"), 12))
    }

    @Test fun anInvalidHourIsNotJudged() {
        val r = rules(stored("{\"name\":\"a\",\"action\":\"ignore\",\"packages\":[\"com.shop\"]}"))
        assertNull(r.isIgnored(note(), -1))
        assertNull(r.isIgnored(note(), 24))
        assertEquals(true, r.isIgnored(note(), 0))
    }

    @Test fun textThatLowerCasesDifferentlyIsNotJudged() {
        val r = rules(stored("{\"name\":\"a\",\"action\":\"ignore\",\"anyWords\":[\"sale\"]}"))
        // A capital I with a dot becomes two characters in a full mapping, one in a
        // per-character one; a final capital sigma depends on its context.
        assertNull(r.isIgnored(note(body = "\u0130stanbul sale"), 12))
        assertNull(r.isIgnored(note(body = "\u039f\u03a3 sale"), 12))
        assertEquals(true, r.isIgnored(note(body = "plain SALE"), 12))
    }

    @Test fun withoutRulesNothingNeedsJudging() {
        // No rule can match, so the text is not even looked at.
        assertEquals(false, IgnoreRules.parse("[]")!!.isIgnored(note(body = "\u0130"), 12))
    }

    @Test fun lowerAgreesWithPlainLowerCasing() {
        assertEquals("abc \u00e9", IgnoreRules.lower("ABC \u00c9"))
        assertNull(IgnoreRules.lower("\u0130"))
        assertFalse(IgnoreRules.lower("")!!.isNotEmpty())
    }

    @Test fun onlyCharactersWithTheSameLowerCaseOnBothSidesAreSafe() {
        for (cp in listOf('a'.code, 'Z'.code, '5'.code, ' '.code, '\n'.code, 0xE9, 0x3A9, 0x416, 0x1EA0)) {
            assertTrue("U+${cp.toString(16)}", IgnoreRules.isSafeForLowercase(cp))
        }
        // Uncased scripts, symbols and emoji have no lower case to disagree about.
        for (cp in listOf(0x0938, 0x4E2D, 0x0627, 0x05D0, 0x1F389, 0x2605, 0x20AC, 0x0947)) {
            assertTrue("U+${cp.toString(16)}", IgnoreRules.isSafeForLowercase(cp))
        }
        // Cased letters of other scripts, and anything unassigned or odd, are not.
        for (cp in listOf(0x0531, 0x13A0, 0x10400, 0x24B6, 0x212A, 0x1E9E, 0x1D400, 0x10A0, 0x2C00, 0x378)) {
            assertFalse("U+${cp.toString(16)}", IgnoreRules.isSafeForLowercase(cp))
        }
    }

    @Test fun aRuleTermThatCannotBeJudgedMakesTheListUnreadable() {
        val rule = "{\"id\":\"1\",\"rule\":{\"name\":\"a\",\"action\":\"ignore\",\"anyWords\":[\"\u0531\"]}}"
        assertNull(IgnoreRules.parse("[$rule]"))
    }
}
