package com.logseq.logseq

import android.util.Log
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import org.json.JSONArray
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
        const val backgroundSyncCapacity = 200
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
        if (persistForBackgroundSync) {
            backgroundSyncHistory += record
            if (backgroundSyncHistory.size > backgroundSyncCapacity) backgroundSyncHistory.removeAt(0)
            saveBackgroundSyncHistory()
        } else {
            storage += record
            if (storage.size > maximumCapacity) storage.removeAt(0)
        }
        if (level == AndroidRuntimeLogLevel.ERROR) {
            lastError = record
            onError?.invoke(message)
        }
    }

    private fun loadBackgroundSyncHistory(): List<AndroidRuntimeLogRecord> {
        val file = backgroundSyncFile?.takeIf(File::isFile) ?: return emptyList()
        return try {
            val records = JSONArray(file.readText())
            (maxOf(0, records.length() - backgroundSyncCapacity) until records.length()).map { index ->
                val record = records.getJSONObject(index)
                AndroidRuntimeLogRecord(
                    record.getLong("id"), record.getLong("timestampMilliseconds"),
                    AndroidRuntimeLogLevel.valueOf(record.getString("level")),
                    AndroidRuntimeLogSource.valueOf(record.getString("source")), record.getString("message"),
                )
            }
        } catch (error: Exception) {
            Log.w("BackgroundSync", "Could not read background sync history: ${error.javaClass.simpleName}")
            emptyList()
        }
    }

    private fun saveBackgroundSyncHistory() {
        val file = backgroundSyncFile ?: return
        val pending = File(file.parentFile, "${file.name}.tmp")
        val records = JSONArray()
        try {
            for (record in backgroundSyncHistory) {
                records.put(JSONObject()
                    .put("id", record.id)
                    .put("timestampMilliseconds", record.timestampMilliseconds)
                    .put("level", record.level.name)
                    .put("source", record.source.name)
                    .put("message", record.message))
            }
            pending.writeText(records.toString())
            Files.move(pending.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } catch (error: IOException) {
            Log.w("BackgroundSync", "Could not save background sync history: ${error.javaClass.simpleName}")
        } catch (error: JSONException) {
            Log.w("BackgroundSync", "Could not encode background sync history: ${error.javaClass.simpleName}")
        }
    }

    @Synchronized
    fun records(
        source: AndroidRuntimeLogSource? = null,
        errorsOnly: Boolean = false,
        newestFirst: Boolean = false,
    ): List<AndroidRuntimeLogRecord> {
        val filtered = (storage + backgroundSyncHistory).filter { record ->
            (source == null || record.source == source) &&
                (!errorsOnly || record.level == AndroidRuntimeLogLevel.ERROR)
        }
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
        shared = AndroidRuntimeLog(backgroundSyncFile = File(filesDirectory, "background-sync.json"),
            onError = { errorEvents.tryEmit(it) })
    }
}
