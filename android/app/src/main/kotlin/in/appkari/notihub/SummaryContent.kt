package `in`.appkari.notihub

/**
 * What the status notification shows. The app sends the count and the app icons
 * of its saved list. While the app is not running, the listener adds the posts it
 * queued for it ("pending"), so they show before the app has stored them. Pure
 * Kotlin, so it is unit tested.
 *
 * A pending entry is "package:hash of the tray key": an update of the same
 * notification is counted once, and no notification text or tag is stored.
 */
object SummaryContent {
    /** Past this many pending posts the count stops growing. */
    const val MAX_PENDING = 1000

    fun text(count: Int): String = when (count) {
        0 -> "All clear!"
        1 -> "1 notification saved."
        else -> "$count notifications saved."
    }

    /** [pending], oldest first, with this post added or moved to the newest place. */
    fun withPost(pending: List<String>, packageName: String, key: String): List<String> {
        val entry = "$packageName:${key.hashCode()}"
        if (entry in pending) return pending - entry + entry
        return if (pending.size >= MAX_PENDING) pending else pending + entry
    }

    fun count(savedCount: Int, pending: List<String>): Int = savedCount + pending.size

    /** The apps to show, the newest pending ones first, then the saved ones. */
    fun packages(savedPackages: List<String>, pending: List<String>, max: Int): List<String> =
        (pending.asReversed().map { it.substringBefore(':') } + savedPackages).distinct().take(max)
}
