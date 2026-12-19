package `in`.appkari.notihub

import org.json.JSONObject
import java.io.File
import java.util.concurrent.Callable
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Durable, bounded queue of notification events that could not be sent to Dart
 * because the Flutter engine was not running. One JSON object per line.
 *
 * All file work runs on one background thread, so order is kept and the
 * listener callbacks never wait on the disk. Only a fixed set of fields is
 * stored, strings are capped, and events older than [maxAgeMs] are dropped.
 * Corrupt lines are skipped.
 */
class PendingEventQueue(
    private val file: File,
    private val maxEvents: Int = DEFAULT_MAX_EVENTS,
    private val maxAgeMs: Long = DEFAULT_MAX_AGE_MS,
) {
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "notihub-pending-queue").apply { isDaemon = true }
    }

    // Only touched on the executor thread. -1 means not counted yet.
    private var lineCount = -1

    // Lines handed out by the last [snapshot]; the next [acknowledge] removes them.
    @Volatile private var snapshotLines = 0

    /** Queues an event without blocking the caller. */
    fun append(event: Map<String, Any?>, method: String, queuedAtMs: Long = System.currentTimeMillis()) {
        try {
            executor.execute { appendNow(event, method, queuedAtMs) }
        } catch (e: Exception) {
            // The executor is gone or full; losing one event beats crashing the listener.
        }
    }

    /**
     * Returns the queued events, oldest first, after every earlier append has
     * finished. Blocks the caller briefly. The events stay on disk until
     * [acknowledge] is called.
     */
    fun snapshot(timeoutMs: Long = 3000): List<Map<String, Any?>> {
        return executor.submit(Callable { readNow() }).get(timeoutMs, TimeUnit.MILLISECONDS)
    }

    /** Removes the events returned by the last [snapshot]. */
    fun acknowledge() {
        val n = snapshotLines
        snapshotLines = 0
        if (n <= 0) return
        try {
            executor.execute {
                val lines = readLines()
                writeLines(lines.drop(n))
            }
        } catch (e: Exception) {
        }
    }

    /** Deletes the queue file. Runs after every earlier append. */
    fun clear() {
        snapshotLines = 0
        try {
            executor.execute {
                if (file.exists()) file.delete()
                lineCount = 0
            }
        } catch (e: Exception) {
        }
    }

    /** Waits for queued work. For tests and shutdown. */
    fun flush(timeoutMs: Long = 3000) {
        executor.submit(Callable { }).get(timeoutMs, TimeUnit.MILLISECONDS)
    }

    private fun appendNow(event: Map<String, Any?>, method: String, queuedAtMs: Long) {
        try {
            val json = JSONObject()
            for (key in FIELDS) {
                if (!event.containsKey(key)) continue
                json.put(key, sanitize(event[key]))
            }
            json.put(METHOD_KEY, method)
            json.put("timestamp", queuedAtMs)
            json.put("fromQueue", true)
            val line = json.toString()
            file.parentFile?.mkdirs()
            if (lineCount < 0) lineCount = readLines().size
            if (lineCount >= maxEvents) {
                val lines = readLines()
                lines.add(line)
                val fresh = lines.filter { !isStale(it, queuedAtMs) }
                writeLines(fresh.takeLast(maxEvents))
            } else {
                file.appendText(line + "\n")
                lineCount += 1
            }
        } catch (e: Exception) {
            // A full disk or a bad value must never crash the listener.
        }
    }

    private fun readNow(): List<Map<String, Any?>> {
        val lines = readLines()
        snapshotLines = lines.size
        val now = System.currentTimeMillis()
        return lines.mapNotNull { line ->
            try {
                val json = JSONObject(line)
                if (now - json.optLong("timestamp", now) > maxAgeMs) return@mapNotNull null
                val map = HashMap<String, Any?>()
                for (key in json.keys()) {
                    val value = json.get(key)
                    map[key] = if (value == JSONObject.NULL) null else value
                }
                map
            } catch (e: Exception) {
                null
            }
        }
    }

    private fun isStale(line: String, now: Long): Boolean = try {
        now - JSONObject(line).optLong("timestamp", now) > maxAgeMs
    } catch (e: Exception) {
        true
    }

    private fun sanitize(value: Any?): Any? = when (value) {
        null -> JSONObject.NULL
        is String -> if (value.length > MAX_STRING) value.substring(0, MAX_STRING) else value
        is Int, is Long, is Boolean -> value
        else -> value.toString().take(MAX_STRING)
    }

    private fun readLines(): MutableList<String> {
        if (!file.exists()) return mutableListOf()
        return try {
            file.readLines().filter { it.isNotBlank() }.toMutableList()
        } catch (e: Exception) {
            mutableListOf()
        }
    }

    private fun writeLines(lines: List<String>) {
        if (lines.isEmpty()) {
            if (file.exists()) file.delete()
            lineCount = 0
            return
        }
        val text = lines.joinToString("\n") + "\n"
        val tmp = File(file.path + ".tmp")
        tmp.writeText(text)
        if (!tmp.renameTo(file)) {
            file.writeText(text)
            tmp.delete()
        }
        lineCount = lines.size
    }

    companion object {
        const val DEFAULT_MAX_EVENTS = 500
        const val DEFAULT_MAX_AGE_MS = 24L * 60 * 60 * 1000
        const val MAX_STRING = 2000
        const val METHOD_KEY = "method"
        const val FILE_NAME = "notihub_pending_events.jsonl"

        /** The only fields Dart reads. Notification extras are never stored. */
        val FIELDS = listOf(
            "packageName", "appName", "title", "body", "id", "tag", "key",
            "hasContentIntent", "channelId", "channelName", "programmatic",
        )
    }
}
