package com.logseq.logseq.runtime

import com.logseq.logseq.LocalGraphHistory
import java.io.File
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject

/** Flushes the core's derived Markdown before committing it on the I/O dispatcher. */
internal class GraphHistoryMaintenance(
    private val callCore: suspend (String) -> String,
    private val commit: (File, List<String>, List<String>) -> String? = run {
        val histories = mutableMapOf<String, LocalGraphHistory>()
        val action: (File, List<String>, List<String>) -> String? = { directory, paths, files ->
            histories.getOrPut(directory.path) { LocalGraphHistory(directory) }.run {
                changed(paths, files)
                commit()
            }
        }
        action
    },
    private val now: () -> Long = System::currentTimeMillis,
    private val mirrorRoot: File? = null,
) {
    data class Result(val commitId: String?, val pending: Boolean, val warnings: List<String>, val confirmed: Boolean)
    private val mutex = Mutex()
    private val lastChange = mutableMapOf<String, Long>()
    private val lastRevision = mutableMapOf<String, Long>()
    private val acknowledgedRevision = mutableMapOf<String, Pair<String, Long>>()
    var warnings: List<String> = emptyList()
        private set
    var renderingPending: Boolean = false
        private set

    private fun outcome(commitId: String? = null, confirmed: Boolean = false) = Result(commitId, renderingPending, warnings, confirmed)

    suspend fun maintain(force: Boolean = false): Result = mutex.withLock {
        var result = call("flushMarkdownMirror", flushPayload(force, inventory = false))
        val graph = result.optString("graphId")
        val path = result.optString("path")
        val errors = result.optJSONArray("errors")
        warnings = List(errors?.length() ?: 0) { errors!!.getString(it) }
        renderingPending = result.optBoolean("pending")
        if (graph.isBlank() || path.isBlank() || renderingPending) return@withLock outcome()
        val revision = result.getLong("revision")
        val changed = result.optJSONArray("changed")
        val paths = List(changed?.length() ?: 0) { changed!!.getString(it) }
        val hasChanges = result.optBoolean("hasChanges", paths.isNotEmpty())
        if (!force && acknowledgedRevision[graph] == (path to revision) && !hasChanges &&
            File(path, ".git/HEAD").isFile) return@withLock outcome(confirmed = true)
        if (lastRevision[graph] != revision) {
            lastRevision[graph] = revision
            lastChange[graph] = now()
        }
        if (!force && now() - (lastChange[graph] ?: now()) < 60_000L) return@withLock outcome()
        // Most polls exchange only status. Fetch the full managed-file inventory
        // at the commit boundary, after the quiet period, without forcing a rebuild.
        result = call("flushMarkdownMirror", flushPayload(force = false, inventory = true))
        renderingPending = result.optBoolean("pending")
        val detailedErrors = result.optJSONArray("errors")
        warnings = List(detailedErrors?.length() ?: 0) { detailedErrors!!.getString(it) }
        if (renderingPending) return@withLock outcome()
        if (result.optString("graphId") != graph || result.optString("path") != path) return@withLock outcome()
        val committedRevision = result.getLong("revision")
        if (!force && committedRevision != revision) {
            lastRevision[graph] = committedRevision
            lastChange[graph] = now()
            return@withLock outcome()
        }
        val finalChanges = result.optJSONArray("changed")
        val finalPaths = List(finalChanges?.length() ?: 0) { finalChanges!!.getString(it) }
        val inventory = result.optJSONArray("files")
        val files = List(inventory?.length() ?: 0) { inventory!!.getString(it) }
        val id = commit(File(path), finalPaths, files)
        // Acknowledge only after the history has durably advanced (or was already
        // identical). A failed stage/ref update leaves the core's work pending.
        call("acknowledgeMarkdownMirror", JSONObject().put("graphId", graph).put("revision", committedRevision))
        acknowledgedRevision[graph] = path to committedRevision
        outcome(id, confirmed = true)
    }

    private fun flushPayload(force: Boolean, inventory: Boolean) = JSONObject().put("force", force)
        .put("includeInventory", inventory).put("mirrorRoot", mirrorRoot?.path ?: JSONObject.NULL)

    private suspend fun call(action: String, payload: JSONObject): JSONObject {
        val response = JSONObject(callCore(JSONObject().put("apiVersion", 1).put("method", "dispatch")
            .put("params", JSONObject().put("action", action).put("payload", payload.toString())).toString()))
        check(response.optBoolean("ok")) { response.optJSONObject("error")?.optString("message") ?: "Local history failed" }
        return response.getJSONObject("result")
    }
}
