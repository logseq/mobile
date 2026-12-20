package com.logseq.logseq.runtime

import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.launch

// Kotlin port of the former graph_catalog_auto_refresh.dart +
// graph_catalog_polling_policy.dart.
internal fun shouldPollGraphCatalog(
    authenticated: Boolean,
    hasOpenGraph: Boolean,
    foreground: Boolean,
): Boolean = authenticated && !hasOpenGraph && foreground

internal class GraphCatalogAutoRefresh(
    private val scope: CoroutineScope,
    private val callCore: suspend (String) -> String,
    private val applyCoreResponse: suspend (String) -> Unit,
    private val trace: (String) -> Unit = {},
) {
    private val scheduler = Executors.newSingleThreadScheduledExecutor()
    private var periodicTask: ScheduledFuture<*>? = null
    private var activeRefresh: Deferred<Boolean>? = null
    private var catalogFingerprint: String? = null

    fun rememberCatalog(response: String) {
        // Bootstrap has replaced the core session. Its first refresh must use the new server.
        activeRefresh?.cancel()
        activeRefresh = null
        catalogFingerprint = fingerprint(response)
    }

    fun startPeriodic(intervalMillis: Long = 15_000) {
        if (periodicTask != null) return
        trace("periodic.start intervalMs=$intervalMillis")
        periodicTask = scheduler.scheduleWithFixedDelay(
            { scope.launch { runCatching { refresh() } } },
            intervalMillis,
            intervalMillis,
            TimeUnit.MILLISECONDS,
        )
    }

    fun stopPeriodic() {
        periodicTask?.cancel(false)
        periodicTask = null
        trace("periodic.stop")
    }

    suspend fun refresh(retryTransient: Boolean = false): Boolean {
        activeRefresh?.let { current ->
            val success = current.await()
            // A background request may belong to the previous session.
            if (success || !retryTransient) return success
        }
        val request = scope.async { run(retryTransient) }
        activeRefresh = request
        return try {
            request.await()
        } finally {
            if (activeRefresh === request) activeRefresh = null
        }
    }

    private suspend fun run(retryTransient: Boolean): Boolean {
        trace("refresh.start")
        val response = GraphCatalogClient(callCore).refresh(retryTransient)
        val decoded = try {
            JSONObject(response)
        } catch (_: Throwable) {
            null
        }
        if (decoded == null || !decoded.optBoolean("ok")) {
            val error = decoded?.optJSONObject("error")
            trace(
                "refresh.rejected code=${error?.optString("code") ?: "unknown"} " +
                    "message=${error?.optString("message") ?: "Unknown core response"}"
            )
            return false
        }
        val fingerprint = fingerprintFromEnvelope(decoded)
        if (fingerprint != null && fingerprint == catalogFingerprint) {
            trace("refresh.unchanged")
            return true
        }
        applyCoreResponse(response)
        catalogFingerprint = fingerprint
        trace("refresh.complete")
        return true
    }

    private fun fingerprint(response: String): String? = try {
        fingerprintFromEnvelope(JSONObject(response))
    } catch (_: Throwable) {
        null
    }

    private fun fingerprintFromEnvelope(envelope: JSONObject): String? =
        envelope.optJSONObject("result")?.optJSONArray("graphs")?.toString()

    fun dispose() {
        stopPeriodic()
        scheduler.shutdownNow()
    }
}
