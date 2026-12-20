package com.logseq.logseq.runtime

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class GraphCatalogClientTest {
    @Test
    fun `HTTP guidance follows the active Android network policy`() {
        val loopbackOnly = { host: String -> host == "127.0.0.1" || host == "localhost" }
        assertEquals(true, requiresSyncHttps("http://sync.example.ts.net:8787", loopbackOnly))
        assertEquals(true, requiresSyncHttps("http://100.64.0.2:8787", loopbackOnly))
        assertEquals(false, requiresSyncHttps("https://sync.example.ts.net", loopbackOnly))
        assertEquals(false, requiresSyncHttps("http://127.0.0.1:8787", loopbackOnly))
        assertEquals(false, requiresSyncHttps("http://sync.example.ts.net:8787") { true })
    }

    private suspend fun refresh(firstStatus: Int?, retry: Boolean): Pair<Int, Int> {
        var sends = 0
        val client = GraphCatalogClient(
            callCore = { encoded ->
                val params = JSONObject(encoded).getJSONObject("params")
                when (params.getString("action")) {
                    "prepareGraphCatalog" -> """{"ok":true,"result":{"baseUrl":"https://example.test","token":"test",
                        "request":{"id":0,"method":"GET","url":"https://example.test/graphs","token":"test","contentType":"application/json"}}}"""
                    "completeGraphCatalog" -> params.getString("payload")
                    else -> error("Unexpected catalog action")
                }
            },
            send = {
                ++sends
                AndroidPendingSyncResult(if (sends == 1) firstStatus else 200, "{}", null)
            },
        )
        val completed = JSONObject(client.refresh(retryTransient = retry))
        return sends to completed.getInt("status")
    }

    @Test
    fun `first catalog recovers from transport and server failures without retrying rejected credentials`() = runBlocking {
        assertEquals(2 to 200, refresh(null, retry = true))
        assertEquals(2 to 200, refresh(503, retry = true))
        assertEquals(1 to 401, refresh(401, retry = true))
        assertEquals(1 to 200, refresh(200, retry = true))
        assertEquals(1 to 503, refresh(503, retry = false))
    }

    @Test
    fun `restoring a new server does not reuse an in-flight catalog from the old server`() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val applied = mutableListOf<String>()
        val catalog = GraphCatalogAutoRefresh(
            scope = this,
            callCore = {
                val server = if (started.complete(Unit)) {
                    release.await()
                    "official"
                } else "self-hosted"
                """{"ok":true,"result":{"graphs":[{"id":"$server"}]}}"""
            },
            applyCoreResponse = {
                applied += JSONObject(it).getJSONObject("result").getJSONArray("graphs")
                    .getJSONObject(0).getString("id")
            },
        )
        try {
            val old = async { catalog.refresh() }
            started.await()
            catalog.rememberCatalog("""{"ok":true,"result":{"graphs":[]}}""")
            val current = async(start = CoroutineStart.UNDISPATCHED) { catalog.refresh(retryTransient = true) }
            release.complete(Unit)
            old.join()
            assertEquals(true, current.await())
            assertEquals(listOf("self-hosted"), applied)
        } finally {
            release.complete(Unit)
            catalog.dispose()
        }
    }

    @Test
    fun `first catalog still loads after joining a rejected background refresh`() = runBlocking {
        val release = CompletableDeferred<Unit>()
        var calls = 0
        var applied = 0
        val catalog = GraphCatalogAutoRefresh(
            scope = this,
            callCore = {
                if (++calls == 1) {
                    release.await()
                    """{"ok":false,"error":{"code":"stale_graph_catalog"}}"""
                } else {
                    """{"ok":true,"result":{"graphs":[]}}"""
                }
            },
            applyCoreResponse = { applied++ },
        )
        try {
            val background = async(start = CoroutineStart.UNDISPATCHED) { catalog.refresh() }
            val initial = async(start = CoroutineStart.UNDISPATCHED) { catalog.refresh(retryTransient = true) }
            release.complete(Unit)
            assertEquals(false, background.await())
            assertEquals(true, initial.await())
            assertEquals(1, applied)
        } finally {
            catalog.dispose()
        }
    }
}
