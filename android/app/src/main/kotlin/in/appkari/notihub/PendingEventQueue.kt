package `in`.appkari.notihub

import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.Callable
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

/**
 * Durable, bounded queue of notification events that could not be sent to Dart
 * because the Flutter engine was not running. One JSON object per line, each
 * with a sequence number ("seq") that stays unique and increasing.
 *
 * All file work runs on one background thread, so order is kept and the
 * listener callbacks never wait on the disk. Only a fixed set of fields is
 * stored, strings are capped, and events older than [maxAgeMs] are dropped.
 * Corrupt or torn lines are skipped. A failed read never rewrites the file.
 */
class PendingEventQueue(
    private val file: File,
    private val maxEvents: Int = DEFAULT_MAX_EVENTS,
    private val trimTo: Int = DEFAULT_TRIM_TO,
    private val maxAgeMs: Long = DEFAULT_MAX_AGE_MS,
) {
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "notihub-pending-queue").apply { isDaemon = true }
    }

    private val submitted = AtomicLong(0)

    /** Number of appends submitted so far. Lets a caller see if one came after a mark. */
    val appendCount: Long get() = submitted.get()

    // Only touched on the executor thread. -1 means not counted yet.
    private var lineCount = -1
    private var nextSeq = -1L

    // Highest seq already handed out by [drain] in this process.
    private var deliveredSeq = 0L

    /** Queues an event without blocking the caller. */
    fun append(event: Map<String, Any?>, method: String, queuedAtMs: Long = System.currentTimeMillis()) {
        submitted.incrementAndGet()
        try {
            executor.execute { appendNow(event, method, queuedAtMs) }
        } catch (e: Exception) {
            // The executor is gone; losing one event beats crashing the listener.
        }
    }

    /**
     * Reads the events not handed out yet, oldest first, after every earlier
     * append has finished, and passes them to [onDone] on the queue thread.
     * The events stay on disk until [acknowledge]. [onDone] gets null on failure.
     */
    fun drain(onDone: (List<Map<String, Any?>>?) -> Unit) {
        try {
            executor.execute {
                val events = try {
                    readEvents().filter { (it["seq"] as Number).toLong() > deliveredSeq }.also { list ->
                        list.maxOfOrNull { (it["seq"] as Number).toLong() }?.let { deliveredSeq = it }
                    }
                } catch (e: Exception) {
                    null
                }
                onDone(events)
            }
        } catch (e: Exception) {
            onDone(null)
        }
    }

    /** Blocking read of everything not handed out yet. For tests. */
    fun drainBlocking(timeoutMs: Long = 3000): List<Map<String, Any?>>? {
        val box = java.util.concurrent.LinkedBlockingQueue<List<Map<String, Any?>>>()
        var failed = false
        drain { if (it == null) { failed = true; box.put(emptyList()) } else box.put(it) }
        val got = box.poll(timeoutMs, TimeUnit.MILLISECONDS)
        return if (failed) null else got
    }

    /** Forgets what was handed out, so unacknowledged events go to a new engine. */
    fun resetDelivered() {
        try {
            executor.execute { deliveredSeq = 0 }
        } catch (e: Exception) {
        }
    }

    /** Removes the events with seq up to [upToSeq]. Later events stay. */
    fun acknowledge(upToSeq: Long) {
        try {
            executor.execute {
                try {
                    val kept = readLines().filter { line ->
                        val seq = try { JSONObject(line).optLong("seq", 0) } catch (e: Exception) { return@filter false }
                        seq > upToSeq
                    }
                    writeLines(kept)
                } catch (e: Exception) {
                    // Could not read: leave the file as it is.
                }
            }
        } catch (e: Exception) {
        }
    }

    /** Deletes the queue file. Runs after every earlier append. */
    fun clear() {
        try {
            executor.execute {
                if (file.exists()) file.delete()
                lineCount = 0
                deliveredSeq = 0
            }
        } catch (e: Exception) {
        }
    }

    /** Waits for queued work. For tests. */
    fun flush(timeoutMs: Long = 3000) {
        executor.submit(Callable { }).get(timeoutMs, TimeUnit.MILLISECONDS)
    }

    private fun appendNow(event: Map<String, Any?>, method: String, queuedAtMs: Long) {
        try {
            ensureState()
            val json = JSONObject()
            for (key in FIELDS) {
                if (!event.containsKey(key)) continue
                json.put(key, sanitize(event[key]))
            }
            json.put(METHOD_KEY, method)
            json.put("timestamp", queuedAtMs)
            json.put("fromQueue", true)
            json.put("seq", nextSeq)
            val line = json.toString()
            file.parentFile?.mkdirs()
            if (lineCount >= maxEvents) {
                // Trim in one go, so the file is not rewritten on every append.
                val lines = readLines()
                val fresh = lines.filter { !isStale(it, queuedAtMs) }
                writeLines(fresh.takeLast(trimTo - 1) + line)
            } else {
                // A torn last line must not swallow this record.
                val prefix = if (endsWithoutNewline()) "\n" else ""
                file.appendText(prefix + line + "\n")
                lineCount += 1
            }
            nextSeq += 1
        } catch (e: Exception) {
            // A full disk or a bad value must never crash the listener.
        }
    }

    private fun ensureState() {
        if (lineCount >= 0 && nextSeq >= 0) return
        val lines = readLines()
        lineCount = lines.size
        var max = 0L
        for (l in lines) {
            try { max = maxOf(max, JSONObject(l).optLong("seq", 0)) } catch (e: Exception) { }
        }
        nextSeq = maxOf(max, System.currentTimeMillis()) + 1
    }

    private fun endsWithoutNewline(): Boolean {
        if (!file.exists() || file.length() == 0L) return false
        RandomAccessFile(file, "r").use {
            it.seek(file.length() - 1)
            return it.read() != '\n'.code
        }
    }

    private fun readEvents(): List<Map<String, Any?>> {
        val now = System.currentTimeMillis()
        return readLines().mapNotNull { line ->
            try {
                val json = JSONObject(line)
                if (!json.has("seq")) return@mapNotNull null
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

    /** Throws when the file exists but cannot be read. */
    private fun readLines(): MutableList<String> {
        if (!file.exists()) return mutableListOf()
        return file.readLines().filter { it.isNotBlank() }.toMutableList()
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
        const val DEFAULT_TRIM_TO = 400
        const val DEFAULT_MAX_AGE_MS = 24L * 60 * 60 * 1000
        const val MAX_STRING = 2000
        const val METHOD_KEY = "method"
        const val FILE_NAME = "notihub_pending_events.jsonl"

        /** The only fields Dart reads. Notification extras are never stored. */
        val FIELDS = listOf(
            "packageName", "appName", "title", "body", "id", "tag", "key",
            "hasContentIntent", "channelId", "channelName", "programmatic", "postTime",
        )
    }
}
