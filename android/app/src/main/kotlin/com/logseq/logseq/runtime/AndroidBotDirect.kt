package com.logseq.logseq.runtime

import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.net.URI
import java.util.concurrent.TimeUnit

internal class AndroidBotDirect(private val deliver: (String) -> Unit) {
    private data class Offer(val bot: String, val thread: String, val run: String, val conversation: Boolean) {
        val botRoute = "/bots/$bot"
        val destination = if (conversation) botRoute else "$botRoute/sessions/$thread"
    }

    private val hostPattern = Regex("""(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.){2}ts\.net""")
    private val client = OkHttpClient.Builder()
        .followRedirects(false).followSslRedirects(false)
        .connectTimeout(8, TimeUnit.SECONDS).build()
    private var route = ""
    private var foreground = false
    private var socket: WebSocket? = null
    private var offer: Offer? = null
    private var lastRun: String? = null
    private var lastAttempt = 0L

    @Synchronized fun setForeground(active: Boolean) {
        foreground = active
        if (!active) {
            close()
            lastRun = null
        }
    }

    @Synchronized fun updateRoute(next: String): Boolean {
        if (next == route) return false
        route = next
        if (offer?.destination != next) close()
        lastRun = null
        return next.startsWith("/bots/")
    }

    @Synchronized fun connect(body: String) {
        if (!foreground || !body.contains("\"direct\"")) return
        val data = runCatching { JSONObject(body).optJSONObject("direct") }.getOrNull() ?: return
        val next = Offer(data.optString("botId"), data.optString("sessionId"), data.optString("runId"),
            data.optBoolean("conversation"))
        if (next.botRoute != route && next.destination != route || offer?.run == next.run) return
        val now = android.os.SystemClock.elapsedRealtime()
        if (lastRun == next.run && now - lastAttempt < 10_000) return
        val url = runCatching { URI(data.optString("origin")) }.getOrNull() ?: return
        if (url.scheme != "https" || url.host?.let(hostPattern::matches) != true || url.rawUserInfo != null ||
            !url.rawPath.isNullOrEmpty() || url.rawQuery != null || url.rawFragment != null) return
        val ticket = data.optString("ticket")
        if (ticket.length !in 1..600 || !ticket.matches(Regex("[A-Za-z0-9_.-]+"))) return
        val request = Request.Builder().url("wss://" + url.rawAuthority + "/logseq/runner")
            .header("Authorization", "Bearer $ticket").build()
        close()
        lastRun = next.run
        lastAttempt = now
        offer = next
        socket = client.newWebSocket(request, object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                if (text.length > 64 * 1024) return
                val event = runCatching { JSONObject(text) }.getOrNull() ?: return
                synchronized(this@AndroidBotDirect) {
                    if (socket === webSocket && event.optString("type") == "bots.preview" &&
                        event.optString("runId") == next.run && event.optString("sessionId") == next.thread &&
                        event.optString("botId") == next.bot) deliver(text)
                }
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                webSocket.close(code, null)
                ended(webSocket)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                ended(webSocket)
            }
        })
    }

    @Synchronized private fun ended(connection: WebSocket) {
        if (socket === connection) {
            socket = null
            offer = null
        }
    }

    @Synchronized fun close() {
        socket?.cancel()
        socket = null
        offer = null
    }
}
