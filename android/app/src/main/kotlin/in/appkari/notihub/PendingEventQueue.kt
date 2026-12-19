package `in`.appkari.notihub

import org.json.JSONObject
import java.io.File

/**
 * Durable, bounded queue of notification events that could not be sent to Dart
 * because the Flutter engine was not running. One JSON object per line.
 *
 * Every public method takes the same lock, so callers on any thread are safe.
 * Corrupt lines are skipped. Values must be strings, numbers, booleans or null.
 */
class PendingEventQueue(
    private val file: File,
    private val maxEvents: Int = DEFAULT_MAX_EVENTS,
) {
    private val lock = Any()

    /** Appends an event and drops the oldest ones above the limit. */
    fun append(event: Map<String, Any?>, method: String, queuedAtMs: Long = System.currentTimeMillis()) {
        val json = JSONObject()
        for ((key, value) in event) {
            if (key == "iconData") continue
            json.put(key, value ?: JSONObject.NULL)
        }
        json.put(METHOD_KEY, method)
        json.put("timestamp", queuedAtMs)
        json.put("fromQueue", true)
        val line = json.toString()
        synchronized(lock) {
            try {
                file.parentFile?.mkdirs()
                val lines = readLines()
                lines.add(line)
                while (lines.size > maxEvents) lines.removeAt(0)
                if (lines.size == 1) {
                    file.appendText(line + "\n")
                } else {
                    writeLines(lines)
                }
            } catch (e: Exception) {
                // A full disk or similar must never crash the listener.
            }
        }
    }

    /** Returns the queued events, oldest first, without removing them. */
    fun readAll(): List<Map<String, Any?>> = synchronized(lock) {
        readLines().mapNotNull { line ->
            try {
                val json = JSONObject(line)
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

    /** Deletes the queue file. Called after a successful read and when listening stops. */
    fun clear() {
        synchronized(lock) {
            if (file.exists()) file.delete()
        }
    }

    fun size(): Int = synchronized(lock) { readLines().size }

    private fun readLines(): MutableList<String> {
        if (!file.exists()) return mutableListOf()
        return try {
            file.readLines().filter { it.isNotBlank() }.toMutableList()
        } catch (e: Exception) {
            mutableListOf()
        }
    }

    private fun writeLines(lines: List<String>) {
        val tmp = File(file.path + ".tmp")
        tmp.writeText(lines.joinToString("\n") + "\n")
        if (!tmp.renameTo(file)) {
            file.writeText(lines.joinToString("\n") + "\n")
            tmp.delete()
        }
    }

    companion object {
        const val DEFAULT_MAX_EVENTS = 500
        const val METHOD_KEY = "method"
        const val FILE_NAME = "notihub_pending_events.jsonl"
    }
}
