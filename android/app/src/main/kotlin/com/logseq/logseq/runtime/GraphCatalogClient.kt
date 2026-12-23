package com.logseq.logseq.runtime

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONObject

internal fun requiresSyncHttps(baseUrl: String, permitsHttp: (String) -> Boolean): Boolean {
    val url = baseUrl.toHttpUrlOrNull() ?: return false
    return !url.isHttps && !permitsHttp(url.host)
}

// Network waits happen between short core calls, leaving native UI events available.
internal class GraphCatalogClient(
    private val callCore: suspend (String) -> String,
    private val send: (AndroidPendingSyncRequest) -> AndroidPendingSyncResult = AndroidPendingSyncTransport::send,
) {
    suspend fun refresh(retryTransient: Boolean = false) = update(null, retryTransient)

    suspend fun delete(graphId: String, keepLocal: Boolean) = update(graphId, retryTransient = false, keepLocal = keepLocal)

    suspend fun forgetLocal(graphId: String) = call("forgetLocalGraph", JSONObject().put("graphId", graphId))

    private suspend fun update(graphId: String?, retryTransient: Boolean, keepLocal: Boolean = false): String {
        val action = if (graphId == null) "prepareGraphCatalog" else "prepareGraphDeletion"
        val prepared = JSONObject(call(action, JSONObject().put("graphId", graphId)))
        if (!prepared.optBoolean("ok")) return prepared.toString()
        val result = prepared.getJSONObject("result")
        val request = result.optJSONObject("request") ?: return prepared.toString()
        val response = withContext(Dispatchers.IO) {
            val pending = AndroidPendingSyncRequest.fromJson(request)
            val first = send(pending)
            if (retryTransient && (first.status == null || first.status in 500..599)) send(pending) else first
        }
        return call("completeGraphCatalog", JSONObject()
            .put("deletedGraphId", graphId)
            .put("keepLocal", keepLocal)
            .put("baseUrl", result.getString("baseUrl")).put("token", result.getString("token"))
            .put("status", response.status ?: 0).put("body", response.body ?: "")
            .put("error", response.error ?: ""))
    }

    private suspend fun call(action: String, payload: JSONObject) = callCore(JSONObject()
        .put("apiVersion", 1).put("method", "dispatch").put("params", JSONObject()
            .put("action", action).put("payload", payload.toString())).toString())
}
