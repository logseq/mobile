package com.logseq.logseq.runtime

import com.sun.net.httpserver.HttpServer
import java.net.InetSocketAddress
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidPendingSyncPumpTest {
    @Test
    fun `paused pump wakes once without another edit and cancels obsolete timers`() = runBlocking {
        var starts = 0
        val resumed = kotlinx.coroutines.CompletableDeferred<Unit>()
        lateinit var pump: AndroidPendingSyncPump
        val wakeup = AndroidPendingSyncWakeup(this) {
            launch { pump.run() }
        }
        pump = AndroidPendingSyncPump(callCore = { input ->
            val action = JSONObject(input).getJSONObject("params").getString("action")
            assertTrue(action == "beginPendingSync")
            starts++
            val result = JSONObject().put("pendingSyncRequest", JSONObject.NULL)
                .put("pendingSyncResumeDelayMs", if (starts == 1) 30 else JSONObject.NULL)
            if (starts > 1) resumed.complete(Unit)
            JSONObject().put("ok", true).put("result", result).toString()
        }, applyResponse = { wakeup.update(JSONObject(it).getJSONObject("result")) }, isCancelled = { false })
        wakeup.update(JSONObject().put("pendingSyncResumeDelayMs", 10))
        pump.run()
        assertTrue(starts == 1)
        kotlinx.coroutines.withTimeout(2_000) { resumed.await() }
        wakeup.update(JSONObject().put("pendingSyncResumeDelayMs", 10))
        assertTrue(wakeup.cancel())
        assertTrue(!wakeup.cancel())
        kotlinx.coroutines.delay(60)
        assertTrue(starts == 2)
    }

    @Test
    fun `native pump waits for the core retry command`() = runBlocking {
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        val times = mutableListOf<Long>()
        server.createContext("/request") { exchange ->
            times += System.nanoTime()
            val body = "{}".toByteArray()
            exchange.sendResponseHeaders(if (times.size == 1) 503 else 200, body.size.toLong())
            exchange.responseBody.use { it.write(body) }
        }
        server.start()
        try {
            var completed = 0
            AndroidPendingSyncPump(callCore = { request ->
                if (JSONObject(request).getJSONObject("params").getString("action") == "completePendingSync") completed += 1
                val pending = if (completed < 2) JSONObject()
                    .put("id", 1).put("method", "GET").put("url", "http://127.0.0.1:${server.address.port}/request")
                    .put("token", "token").put("contentType", "application/json").put("delayMs", if (completed == 1) 100 else 0)
                    else JSONObject.NULL
                JSONObject().put("ok", true).put("result", JSONObject().put("pendingSyncRequest", pending)).toString()
            }, applyResponse = {}, isCancelled = { false }).run()
            assertTrue("The core retry delay must be executed before the next request", times.size == 2 && times[1] - times[0] >= 80_000_000)
        } finally { server.stop(0) }
    }
}
