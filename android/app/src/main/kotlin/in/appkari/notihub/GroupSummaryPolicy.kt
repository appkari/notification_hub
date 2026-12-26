package `in`.appkari.notihub

/**
 * Android cancels or snoozes every child along with a group summary. A summary
 * with other members still in the shade must be left alone, or notifications
 * the app never saved would disappear with it.
 */
object GroupSummaryPolicy {
    data class Entry(val key: String, val groupKey: String?, val isSummary: Boolean)

    fun mustWait(target: Entry, active: List<Entry>): Boolean =
        target.isSummary &&
            active.any { it.key != target.key && it.groupKey == target.groupKey }
}
