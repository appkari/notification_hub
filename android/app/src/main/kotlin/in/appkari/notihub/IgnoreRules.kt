package `in`.appkari.notihub

import org.json.JSONArray
import org.json.JSONObject

/** The text of one captured post, as the Dart rule engine sees it. */
class RuleCandidate(
    val packageName: String,
    val appName: String,
    val channelId: String?,
    val channelName: String?,
    val title: String,
    val body: String,
)

/**
 * The user's enabled "hide" rules, mirrored from the app so the listener can tell
 * whether the app would keep a notification while the app is closed. This is a
 * port of the matcher in lib/models/rule_model.dart (Rule.matches) and of the
 * parser (Rule.tryParse). The two must agree: the vectors in
 * test/fixtures/ignore_rule_vectors.json are run by a Dart test and by
 * IgnoreRulesTest, so a change to one side that the other does not follow fails
 * a test.
 *
 * The answer is a tri-state on purpose. It is only ever used to REMOVE a
 * notification from the shade, and a notification that a hide rule drops loses its
 * text. So anything that is not a certain "no rule matches" must read as "do not
 * remove": a mirror that is missing or cannot be read ([parse] returns null), and
 * text whose lower-casing could differ between Dart and the JVM ([lower]).
 * Pure Kotlin apart from org.json, so it is unit tested.
 */
class IgnoreRules private constructor(private val rules: List<IgnoreRule>) {

    val size: Int get() = rules.size

    /**
     * True when an enabled hide rule matches [n] (the app would not keep it), false
     * when none does, null when this cannot be judged safely. [hour] is the local
     * hour 0-23 of the post time, which is what Dart judges a replayed event at.
     */
    fun isIgnored(n: RuleCandidate, hour: Int): Boolean? {
        if (rules.isEmpty()) return false
        if (hour !in 0..23) return null
        val app = lower(n.appName) ?: return null
        val pkg = lower(n.packageName) ?: return null
        val channel = lower("${n.channelName ?: ""} ${n.channelId ?: ""}") ?: return null
        val text = lower("${n.title}\n${n.body}") ?: return null
        for (rule in rules) {
            if (rule.matches(app, pkg, channel, text, hour)) return true
        }
        return false
    }

    private class IgnoreRule(
        val appNames: List<String>,
        val packages: List<String>,
        val channels: List<String>,
        val anyWords: List<String>,
        val allWords: List<String>,
        val notWords: List<String>,
        val fromHour: Int?,
        val toHour: Int?,
    ) {
        // All conditions must hold; a list of names matches any one entry.
        fun matches(app: String, pkg: String, channel: String, text: String, hour: Int): Boolean {
            if (!anyOf(appNames, app)) return false
            if (packages.isNotEmpty() && !packages.contains(pkg)) return false
            if (channels.isNotEmpty() && !anyOf(channels, channel)) return false
            if (anyWords.isNotEmpty() && !anyWords.any { text.contains(it) }) return false
            if (!allWords.all { text.contains(it) }) return false
            if (notWords.any { text.contains(it) }) return false
            if (fromHour != null && toHour != null) {
                val inside = if (fromHour <= toHour) {
                    hour >= fromHour && hour < toHour
                } else {
                    hour >= fromHour || hour < toHour
                }
                if (!inside) return false
            }
            return true
        }

        private fun anyOf(wanted: List<String>, value: String): Boolean =
            wanted.isEmpty() || wanted.any { value.contains(it) }
    }

    companion object {
        private const val MAX_NAME = 80
        private const val MAX_TERMS = 20
        private const val MAX_SNOOZE_MINUTES = 24 * 60

        /**
         * Lower-cases like Dart's toLowerCase, or returns null when the two could
         * differ. Only text made of characters whose lower-casing is the same in
         * Dart's (newer) Unicode tables and in the JVM's is judged: ASCII, Latin,
         * Greek and Cyrillic letters, and characters that have no case at all
         * (digits, punctuation, most symbols, uncased scripts such as CJK, Arabic
         * or Devanagari). Cased letters of other scripts, and anything the JVM may
         * not know, are not judged; neither is a character whose mapping depends
         * on context or changes the length (a final sigma, a dotted capital I).
         */
        fun lower(s: String): String? {
            var i = 0
            while (i < s.length) {
                val cp = s.codePointAt(i)
                if (!isSafeForLowercase(cp)) return null
                i += Character.charCount(cp)
            }
            val whole = s.lowercase()
            val perChar = StringBuilder(s.length)
            for (c in s) perChar.append(c.lowercaseChar())
            return if (whole == perChar.toString()) whole else null
        }

        /** True when Dart and the JVM lower-case [cp] the same way (see [lower]). */
        fun isSafeForLowercase(cp: Int): Boolean {
            if (cp < 0x80) return true
            // A character the JVM does not know may be a letter in Dart's newer tables.
            if (Character.getType(cp) == Character.UNASSIGNED.toInt()) return false
            // Latin-1, Latin Extended-A and -B, Greek and Coptic, Cyrillic and its supplement.
            if (cp in 0x00C0..0x024F || cp in 0x0370..0x03FF || cp in 0x0400..0x052F) return true
            // Latin Extended Additional (Vietnamese and others), without the capital sharp s.
            if (cp in 0x1E00..0x1EFF && cp != 0x1E9E) return true
            return when (Character.getType(cp).toByte()) {
                Character.DECIMAL_DIGIT_NUMBER, Character.SPACE_SEPARATOR, Character.LINE_SEPARATOR,
                Character.PARAGRAPH_SEPARATOR, Character.CONTROL, Character.FORMAT,
                Character.CONNECTOR_PUNCTUATION, Character.DASH_PUNCTUATION, Character.START_PUNCTUATION,
                Character.END_PUNCTUATION, Character.INITIAL_QUOTE_PUNCTUATION,
                Character.FINAL_QUOTE_PUNCTUATION, Character.OTHER_PUNCTUATION, Character.MATH_SYMBOL,
                Character.CURRENCY_SYMBOL, Character.MODIFIER_SYMBOL, Character.OTHER_SYMBOL,
                Character.OTHER_LETTER, Character.NON_SPACING_MARK, Character.ENCLOSING_MARK,
                Character.COMBINING_SPACING_MARK,
                -> Character.toLowerCase(cp) == cp && Character.toUpperCase(cp) == cp
                else -> false
            }
        }

        /**
         * Reads the mirrored list: a JSON array of stored rules (id, enabled, rule),
         * as Dart's StoredRule.toJson writes them. Keeps the enabled hide rules.
         * Returns null when it cannot be read or any entry is invalid. The caller
         * then treats the rules as unknown and removes nothing.
         */
        fun parse(json: String?): IgnoreRules? {
            if (json == null) return null
            return try {
                val array = JSONArray(json)
                val out = ArrayList<IgnoreRule>()
                for (i in 0 until array.length()) {
                    val item = array.opt(i) as? JSONObject ?: return null
                    val id = item.opt("id") as? String
                    if (id.isNullOrEmpty()) return null
                    val enabled = item.opt("enabled") != false
                    val ruleJson = item.opt("rule") as? JSONObject ?: return null
                    val parsed = parseRule(ruleJson) ?: return null
                    if (enabled && parsed.first) out.add(parsed.second)
                }
                IgnoreRules(out)
            } catch (e: Exception) {
                null
            }
        }

        /** The rule and whether its action is "ignore", or null when invalid. */
        private fun parseRule(json: JSONObject): Pair<Boolean, IgnoreRule>? {
            val name = json.opt("name") as? String ?: return null
            if (name.trim().isEmpty() || name.length > MAX_NAME) return null
            val action = json.opt("action") as? String ?: return null
            if (action != "ignore" && action != "snooze" && action != "important") return null
            if (action == "snooze") {
                val m = intOrNull(json.opt("snoozeMinutes")) ?: return null
                if (m < 1 || m > MAX_SNOOZE_MINUTES) return null
            }
            val appNames = terms(json.opt("appNames")) ?: return null
            val packages = terms(json.opt("packages")) ?: return null
            val channels = terms(json.opt("channels")) ?: return null
            val anyWords = terms(json.opt("anyWords")) ?: return null
            val allWords = terms(json.opt("allWords")) ?: return null
            val notWords = terms(json.opt("notWords")) ?: return null

            val fromRaw = json.opt("fromHour").takeUnless { it == null || it == JSONObject.NULL }
            val toRaw = json.opt("toHour").takeUnless { it == null || it == JSONObject.NULL }
            if ((fromRaw == null) != (toRaw == null)) return null
            var from: Int? = null
            var to: Int? = null
            if (fromRaw != null && toRaw != null) {
                from = hourOrNull(fromRaw) ?: return null
                to = hourOrNull(toRaw) ?: return null
                // An equal pair is an empty window.
                if (from == to) return null
            }
            val hasCondition = appNames.isNotEmpty() || packages.isNotEmpty() ||
                channels.isNotEmpty() || anyWords.isNotEmpty() || allWords.isNotEmpty() ||
                notWords.isNotEmpty() || from != null
            if (!hasCondition) return null
            return Pair(
                action == "ignore",
                IgnoreRule(appNames, packages, channels, anyWords, allWords, notWords, from, to),
            )
        }

        private fun intOrNull(v: Any?): Int? = when (v) {
            is Int -> v
            is Long -> if (v in Int.MIN_VALUE..Int.MAX_VALUE) v.toInt() else null
            else -> null
        }

        private fun hourOrNull(v: Any?): Int? = intOrNull(v)?.takeIf { it in 0..23 }

        // Like Rule._strings: absent or null is empty; every entry must be a string;
        // entries are trimmed and lower-cased, empty ones dropped; more than 20 is
        // invalid. Null for an invalid list, or one that cannot be lower-cased safely.
        private fun terms(v: Any?): List<String>? {
            if (v == null || v == JSONObject.NULL) return emptyList()
            val array = v as? JSONArray ?: return null
            val out = ArrayList<String>()
            for (i in 0 until array.length()) {
                val s = array.opt(i) as? String ?: return null
                val t = lower(s.trim()) ?: return null
                if (t.isNotEmpty()) out.add(t)
            }
            return if (out.size > MAX_TERMS) null else out
        }
    }
}
