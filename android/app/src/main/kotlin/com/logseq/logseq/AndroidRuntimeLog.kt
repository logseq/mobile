package com.logseq.logseq

import android.util.Log
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.text.SimpleDateFormat
import java.time.Instant
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import org.json.JSONException
import org.json.JSONObject

enum class AndroidRuntimeLogLevel(val wireValue: String) {
    DEBUG("DEBUG"),
    INFO("INFO"),
    ERROR("ERROR"),
}

enum class AndroidRuntimeLogSource(val wireValue: String) {
    UI("ui"),
    CORE("core"),
}

data class AndroidRuntimeLogRecord(
    val id: Long,
    val timestampMilliseconds: Long,
    val level: AndroidRuntimeLogLevel,
    val source: AndroidRuntimeLogSource,
    val message: String,
)

class AndroidRuntimeLog(
    capacity: Int = 500,
    private val backgroundSyncFile: File? = null,
    private val onError: ((String) -> Unit)? = null,
) {
    private companion object {
        const val backgroundSyncByteLimit = 1_048_576
    }

    private val maximumCapacity = capacity.coerceAtLeast(1)
    var lastError: AndroidRuntimeLogRecord? = null
        private set
    private val storage = mutableListOf<AndroidRuntimeLogRecord>()
    private val backgroundSyncHistory = loadBackgroundSyncHistory().toMutableList()
    private var nextId = backgroundSyncHistory.lastOrNull()?.id ?: 0L

    @Synchronized
    fun append(
        level: AndroidRuntimeLogLevel,
        source: AndroidRuntimeLogSource,
        message: String,
        timestampMilliseconds: Long = System.currentTimeMillis(),
        persistForBackgroundSync: Boolean = false,
    ) {
        nextId += 1
        val record = AndroidRuntimeLogRecord(
            id = nextId,
            timestampMilliseconds = timestampMilliseconds,
            level = level,
            source = source,
            message = message,
        )
        if (persistForBackgroundSync && saveBackgroundSyncRecord(record)) {
            backgroundSyncHistory += record
        } else {
            storage += record
            if (storage.size > maximumCapacity) storage.removeAt(0)
        }
        if (level == AndroidRuntimeLogLevel.ERROR) {
            lastError = record
            onError?.invoke(message)
        }
    }

    private fun decodeBackgroundSyncRecord(line: String): AndroidRuntimeLogRecord? {
        return try {
            val record = JSONObject(line)
            AndroidRuntimeLogRecord(
                id = record.getLong("id"),
                timestampMilliseconds = record.getLong("timestampMilliseconds"),
                level = AndroidRuntimeLogLevel.valueOf(record.getString("level")),
                source = AndroidRuntimeLogSource.valueOf(record.getString("source")),
                message = record.getString("message"),
            )
        } catch (_: JSONException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    private fun loadBackgroundSyncHistory(): List<AndroidRuntimeLogRecord> {
        val file = backgroundSyncFile?.takeIf(File::isFile) ?: return emptyList()
        return try {
            file.useLines { lines -> lines.filter(String::isNotEmpty).mapNotNull(::decodeBackgroundSyncRecord).toList() }
        } catch (error: IOException) {
            Log.w("BackgroundSync", "Could not read background sync history: ${error.javaClass.simpleName}")
            emptyList()
        }
    }

    private fun saveBackgroundSyncRecord(record: AndroidRuntimeLogRecord): Boolean {
        val file = backgroundSyncFile ?: return false
        return try {
            val json = JSONObject()
                .put("id", record.id)
                .put("timestampMilliseconds", record.timestampMilliseconds)
                .put("level", record.level.name)
                .put("source", record.source.name)
                .put("message", record.message)
            // Start with a separator so an interrupted append cannot hide the next entry.
            val line = "\n$json".toByteArray()
            if (line.size > backgroundSyncByteLimit) return false
            if (file.length() + line.size <= backgroundSyncByteLimit) {
                file.appendBytes(line)
            } else {
                val data = file.readBytes()
                val tail = minOf(backgroundSyncByteLimit / 2, backgroundSyncByteLimit - line.size)
                val start = (maxOf(0, data.size - tail) until data.size).firstOrNull { data[it] == '\n'.code.toByte() }
                val retained = if (start == null) ByteArray(0) else data.copyOfRange(start, data.size)
                val pending = File(file.parentFile, "${file.name}.tmp")
                pending.writeBytes(retained + line)
                Files.move(pending.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
                backgroundSyncHistory.clear()
                retained.decodeToString().lineSequence().filter(String::isNotEmpty)
                    .mapNotNull(::decodeBackgroundSyncRecord).toCollection(backgroundSyncHistory)
            }
            true
        } catch (error: IOException) {
            Log.w("BackgroundSync", "Could not save background sync history: ${error.javaClass.simpleName}")
            false
        } catch (error: JSONException) {
            Log.w("BackgroundSync", "Could not encode background sync history: ${error.javaClass.simpleName}")
            false
        }
    }

    fun exportText(): String {
        val snapshot = synchronized(this) {
            val records = storage + backgroundSyncHistory
            val error = lastError
            if (error != null && records.none { it.id == error.id }) records + error else records
        }
        return snapshot.sortedBy { it.id }.joinToString("\n") { record ->
            "${Instant.ofEpochMilli(record.timestampMilliseconds)} ${record.level.wireValue} " +
                "${record.source.wireValue} ${record.message}"
        }
    }

    @Synchronized
    fun records(
        source: AndroidRuntimeLogSource? = null,
        errorsOnly: Boolean = false,
        newestFirst: Boolean = false,
    ): List<AndroidRuntimeLogRecord> {
        fun matches(record: AndroidRuntimeLogRecord): Boolean =
            (source == null || record.source == source) &&
                (!errorsOnly || record.level == AndroidRuntimeLogLevel.ERROR)
        val filtered = storage.filter(::matches) + backgroundSyncHistory.filter(::matches).takeLast(500)
        return if (newestFirst) filtered.sortedByDescending { it.id } else filtered.sortedBy { it.id }
    }

    fun encodedRecords(
        source: AndroidRuntimeLogSource? = null,
        errorsOnly: Boolean = false,
        newestFirst: Boolean = false,
    ): String {
        val formatter = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.getDefault())
        return records(source, errorsOnly, newestFirst).joinToString(prefix = "[", postfix = "]") {
            encodeRecord(it, formatter)
        }
    }

    @Synchronized
    fun encodedSnapshot(source: AndroidRuntimeLogSource?, errorsOnly: Boolean, newestFirst: Boolean): String {
        val records = encodedRecords(source, errorsOnly, newestFirst)
        val error = lastError?.let { encodeRecord(it, SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.getDefault())) } ?: "null"
        return "{\"records\":$records,\"lastError\":$error}"
    }

    private fun encodeRecord(record: AndroidRuntimeLogRecord, formatter: SimpleDateFormat): String =
        "{" +
            "\"id\":${jsonString(record.id.toString())}," +
            "\"level\":${jsonString(record.level.wireValue)}," +
            "\"source\":${jsonString(record.source.wireValue)}," +
            "\"timestamp\":${jsonString(formatter.format(Date(record.timestampMilliseconds)))}," +
            "\"message\":${jsonString(record.message)}" +
            "}"

    private fun jsonString(value: String): String = buildString {
        append('"')
        value.forEach { character ->
            when (character) {
                '"' -> append("\\\"")
                '\\' -> append("\\\\")
                '\n' -> append("\\n")
                '\r' -> append("\\r")
                '\t' -> append("\\t")
                '\b' -> append("\\b")
                '\u000C' -> append("\\f")
                else -> if (character < ' ') {
                    append("\\u%04x".format(character.code))
                } else {
                    append(character)
                }
            }
        }
        append('"')
    }
}

object AndroidRuntimeLogs {
    private val errorEvents = MutableSharedFlow<String>(extraBufferCapacity = 64)
    val errors = errorEvents.asSharedFlow()
    lateinit var shared: AndroidRuntimeLog
        private set

    fun initialize(filesDirectory: File) {
        shared = AndroidRuntimeLog(backgroundSyncFile = File(filesDirectory, "background-sync.jsonl"),
            onError = { errorEvents.tryEmit(it) })
    }
}
