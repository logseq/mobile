package com.logseq.logseq.runtime

import com.logseq.logseq.NETWORK_UNAVAILABLE
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

// Kotlin port of the former core_effect_executor.dart.
//
// Routes each NativeEffect to its executor:
//   - platform effect kinds  → AndroidPlatformEffects
//   - graph effect kinds     → AndroidGraphLifecycle
//   - everything else        → a core `dispatch` RPC whose response is
//                              applied via applySnapshot when ok:true.
internal class CoreEffectExecutor(
    private val callCore: suspend (String) -> String,
    private val executePlatformEffect: NativeEffectExecutor,
    private val executeGraphEffect: NativeEffectExecutor,
    private val directOffer: (String) -> Unit = {},
) {
    suspend fun execute(effect: NativeEffect): NativeEffectResolution {
        if (effect.kind in platformEffectKinds) {
            return executePlatformEffect.execute(effect)
        }
        if (effect.kind in graphEffectKinds) {
            return executeGraphEffect.execute(effect)
        }
        return try {
            if (effect.kind == "refresh-graphs") return resolution(GraphCatalogClient(callCore).refresh())
            val request = request(effect)
            val response = callCore(request.toString())
            val resolved = resolution(response)
            if (effect.kind == "maintain-search-index" && resolved is NativeEffectResolution.CoreResponse) {
                NativeEffectResolution.Discard(succeeded = true, message = response)
            } else {
                resolved
            }
        } catch (error: Throwable) {
            NativeEffectResolution.Failure(error.toString())
        }
    }

    suspend fun executeBotSync(effect: NativeEffect, didChange: suspend (String) -> Unit): NativeEffectResolution {
        suspend fun call(action: String, payload: String) = callCore(JSONObject()
            .put("apiVersion", 1).put("method", "dispatch")
            .put("params", JSONObject().put("action", action).put("payload", payload))
            .toString())

        return try {
            var response = call("startBotSync", effect.text)
            while (true) {
                val result = JSONObject(response).optJSONObject("result")
                val request = result?.optJSONObject("request") ?: break
                val changed = result.optJSONArray("changedRoutes")
                if (changed != null) {
                    for (index in 0 until changed.length()) didChange(changed.getString(index))
                }
                val pending = AndroidPendingSyncRequest.fromJson(request)
                val reply = withContext(Dispatchers.IO) { AndroidPendingSyncTransport.send(pending) }
                if (pending.headers["x-logseq-bot-direct"] == "1" && (reply.status ?: 0) in 200..299) {
                    reply.body?.let(directOffer)
                }
                response = call("continueBotSync", JSONObject()
                    .put("id", pending.id).put("status", reply.status ?: 0).put("body", reply.body ?: "")
                    .toString())
            }
            val resolved = resolution(response)
            NativeEffectResolution.Discard(resolved.succeeded, resolved.message)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            NativeEffectResolution.Failure(error.toString())
        }
    }

    private fun request(effect: NativeEffect): JSONObject {
        val payload = JSONObject().put("id", effect.id).put("kind", effect.kind).put("text", effect.text)
        effect.uuid?.let { payload.put("uuid", it) }
        effect.value?.let { payload.put("value", it) }
        effect.metadata?.let { payload.put("metadata", it) }
        return JSONObject().put("apiVersion", 1).put("method", "dispatch")
            .put("params", JSONObject().put("action", "executeEffect").put("payload", payload.toString()))
    }

    private fun resolution(response: String): NativeEffectResolution {
        val decoded = try {
            JSONObject(response)
        } catch (error: Throwable) {
            throw IllegalArgumentException(
                "The native core response must be an object",
                error,
            )
        }
        if (decoded.optBoolean("ok")) {
            return NativeEffectResolution.CoreResponse(response)
        }
        val error = decoded.optJSONObject("error")
        val code = error?.optString("code")?.takeIf(String::isNotEmpty) ?: "core_error"
        val message = error?.optString("message")?.takeIf(String::isNotEmpty)
            ?: "The OCaml core rejected the effect"
        return NativeEffectResolution.Discard(succeeded = false,
            message = if (message == NETWORK_UNAVAILABLE) message else "$code\n$message")
    }

    companion object {
        private val platformEffectKinds = setOf(
            "report-error",
            "present-journal-calendar",
            "persist-composer-draft",
            "persist-ui-session",
            "push-preference",
            "present-attachment",
            "present-asset",
            "present-page-share",
            "sync-now",
            "sync-pending",
            "delete-local-graph",
            "save-settings",
            "export-graph-database",
            "open-external-url",
            "refresh-runtime-log",
            "copy-runtime-log",
            "sign-in",
            "sign-out",
        )

        private val graphEffectKinds = setOf(
            "open-graph",
            "unlock-graph",
            "create-graph",
        )
    }
}
