package com.logseq.logseq

import android.database.DatabaseErrorHandler
import android.database.sqlite.SQLiteDatabase
import android.util.Log
import java.io.File
import java.net.URLEncoder
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

internal object AndroidGraphLocalStorage {
    private fun encodedId(id: String) = URLEncoder.encode(id, "UTF-8")
        .replace("+", "%20").replace(".", "%2E").replace("*", "%2A")

    private fun folderName(name: String): String {
        val prefix = StringBuilder()
        var byteCount = 0
        val scalars = name.codePoints().iterator()
        while (scalars.hasNext()) {
            val scalar = scalars.nextInt()
            val safe = if (Character.isISOControl(scalar) || Character.isWhitespace(scalar) || Character.isSpaceChar(scalar)
                || scalar in listOf(47, 92, 58)) "_"
                else String(Character.toChars(scalar))
            if (safe == "_" && prefix.endsWith("_")) continue
            val size = safe.toByteArray(Charsets.UTF_8).size
            if (byteCount + size > 120) break
            prefix.append(safe)
            byteCount += size
        }
        return prefix.toString().trim { it.isWhitespace() || it == '.' || it == '_' }.ifEmpty { "Graph" }
    }

    fun directory(graphs: File, graphId: String, graphName: String = "Graph"): File {
        val id = encodedId(graphId)
        graphs.listFiles().orEmpty().filter { it.isDirectory && (it.name.endsWith("-$id") || it.name.endsWith(" - $id")) }
            .sortedBy { it.name }.firstOrNull()?.let { return it }
        val legacy = File(graphs, id)
        if (legacy.isDirectory) return legacy
        return File(graphs, "${folderName(graphName)}-$id")
    }

    // Resolve before opening database handles; existing named folders remain stable after graph renames.
    fun prepare(graphs: File, graphId: String, graphName: String): File {
        val existing = directory(graphs, graphId, graphName)
        if (existing.name.endsWith("-${encodedId(graphId)}") && existing.name.none { it.isWhitespace() }) {
            check(existing.isDirectory || existing.mkdirs()) { "Could not create graph directory: $existing" }
            return existing
        }
        val destination = File(graphs, "${folderName(graphName)}-${encodedId(graphId)}")
        check(existing.renameTo(destination)) { "Could not migrate graph directory: $existing" }
        return destination
    }

    // Android's default SQLite corruption handler deletes the database file.
    // Discovery must be non-destructive, so a corruption report only logs.
    private val preserveOnCorruption = DatabaseErrorHandler { _ ->
        Log.w("GraphLocalStorage", "SQLite corruption detected; preserving local graph database")
    }

    private fun sqliteGraphId(directory: File): String? = runCatching {
        val database = File(directory, "graph.sqlite")
        if (!database.isFile) return@runCatching null
        // Open read-write without CREATE so SQLite can recover a hot rollback
        // journal during discovery and still never creates a missing database.
        SQLiteDatabase.openDatabase(
            database.path,
            null,
            SQLiteDatabase.OPEN_READWRITE,
            preserveOnCorruption,
        ).use { db ->
            db.rawQuery("SELECT graph_id FROM sync_meta WHERE singleton = 1 LIMIT 1", null).use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0)?.takeIf { it.isNotBlank() } else null
            }
        }
    }.getOrNull()

    private fun legacyGraphId(directory: File): String? {
        val checkpointFile = File(directory, "sync.checkpoint")
        if (!checkpointFile.isFile) return null
        return runCatching {
            val checkpoint = JSONTokener(checkpointFile.readText()).nextValue()
            when (checkpoint) {
                is JSONObject -> checkpoint.optString("~:graph-id").takeIf { it.isNotBlank() }
                is JSONArray -> (1 until checkpoint.length() - 1 step 2)
                    .firstOrNull { checkpoint.optString(it) == "~:graph-id" }
                    ?.let { checkpoint.optString(it + 1).takeIf(String::isNotBlank) }
                else -> null
            }
        }.getOrNull()
    }

    // The checkpoint owns graph identity; names and UUIDs may both contain hyphens.
    // SQLite state wins over leftover legacy bytes; legacy files keep older builds readable.
    fun localGraphIds(graphs: File): List<String> = graphs.listFiles().orEmpty()
        .filter { it.isDirectory && File(it, "graph.sqlite").isFile }
        .mapNotNull { directory -> sqliteGraphId(directory) ?: legacyGraphId(directory) }
        .distinct().sorted()
}
