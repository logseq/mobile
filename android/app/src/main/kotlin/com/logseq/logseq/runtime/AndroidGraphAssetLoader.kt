package com.logseq.logseq.runtime

import java.io.File
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import org.json.JSONObject
import kotlin.coroutines.resumeWithException

// The core owns graph selection, authorization, decryption and final cache paths.
internal class AndroidGraphAssetLoader(
    private val directory: File,
    private val callCore: suspend (String) -> String,
) {
    private val client = OkHttpClient()
    private data class Access(val graphId: String, val token: String)
    private val deniedUntil = mutableMapOf<Access, Long>()

    suspend fun load(uuid: String, assetType: String, expectedGraphId: String? = null): String {
        val metadata = JSONObject().put("uuid", uuid).put("assetType", assetType)
        val prepared = call("prepareAssetDownload", metadata)
        if (expectedGraphId != null && prepared.getString("graphId") != expectedGraphId) {
            throw kotlinx.coroutines.CancellationException()
        }
        prepared.optString("localPath").takeIf(String::isNotEmpty)?.let { return it }
        val pending = prepared.getJSONObject("request")
        val access = Access(prepared.getString("graphId"), pending.optString("token"))
        synchronized(deniedUntil) {
            check(deniedUntil[access]?.let { it - System.nanoTime() > 0 } != true) {
                "Asset download paused after authorization failure"
            }
        }
        val file = download(Request.Builder().url(pending.getString("url"))
            .header("Authorization", "Bearer " + access.token).build(), access)
        try {
            return withContext(Dispatchers.IO) {
                ensureActive()
                call("cacheDownloadedAsset", metadata.put("graphId", prepared.getString("graphId"))
                    .put("path", file.path)).getString("localPath")
            }
        } finally { file.delete() }
    }

    private suspend fun call(action: String, metadata: JSONObject): JSONObject {
        val response = JSONObject(callCore(JSONObject().put("apiVersion", 1).put("method", "dispatch")
            .put("params", JSONObject().put("action", action).put("payload", metadata.toString())).toString()))
        check(response.optBoolean("ok")) {
            response.optJSONObject("error")?.optString("message") ?: "Asset download failed"
        }
        return response.getJSONObject("result")
    }

    private suspend fun download(request: Request, access: Access): File = suspendCancellableCoroutine { continuation ->
        val call = client.newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, error: IOException) {
                continuation.resumeWithException(error)
            }
            override fun onResponse(call: Call, response: Response) {
                var temporary: File? = null
                try {
                    response.use {
                        if (it.code == 401 || it.code == 403) synchronized(deniedUntil) {
                            val now = System.nanoTime()
                            deniedUntil.entries.removeAll { entry -> entry.value - now <= 0 }
                            deniedUntil[access] = now + TimeUnit.MINUTES.toNanos(1)
                        }
                        check(it.code == 200) { "Asset download failed (HTTP ${it.code})" }
                        directory.mkdirs()
                        val file = File.createTempFile("asset-", ".download", directory)
                        temporary = file
                        requireNotNull(it.body).byteStream().use { input ->
                            file.outputStream().use { output -> input.copyTo(output) }
                        }
                        continuation.resume(file) { _, abandoned, _ -> abandoned.delete() }
                        temporary = null
                    }
                } catch (error: Throwable) {
                    temporary?.delete()
                    continuation.resumeWithException(error)
                }
            }
        })
    }
}
