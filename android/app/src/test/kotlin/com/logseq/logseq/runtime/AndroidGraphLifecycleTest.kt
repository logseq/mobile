package com.logseq.logseq.runtime

import com.logseq.logseq.AndroidGraphSnapshotException
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidGraphLifecycleTest {
    private class Storage(private val snapshotFailure: AndroidGraphSnapshotException? = null) : AndroidGraphStorage {
        var downloads = 0
        val downloadedGraphIds = mutableListOf<String>()
        val cleaned = mutableListOf<String>()
        override fun loadStorageState() = AndroidStorageState(
            "/tmp/catalog", "/tmp/graphs", "http://localhost", "plain-1", listOf("plain-1"),
        )
        override suspend fun downloadGraphSnapshot(
            baseUrl: String, graphId: String, accessToken: String, workingDirectory: String,
            callCore: suspend (String) -> String,
        onProgress: (String, Long, Long?) -> Unit,
        ): AndroidDownloadedSnapshot {
            snapshotFailure?.let { throw it }
            downloads++
            downloadedGraphIds += graphId
            onProgress("decoding", 0, null)
            assertEquals("access", accessToken)
            return AndroidDownloadedSnapshot("{}", "/tmp/download")
        }
        override fun persistSelectedGraphId(graphId: String) = Unit
        override fun deleteTemporaryFile(path: String) { cleaned += path }
    }

    @Test
    fun `resync downloads a fresh snapshot without blocking an open graph`() = runBlocking {
        val storage = Storage()
        val requests = mutableListOf<JSONObject>()
        val progress = mutableListOf<AndroidGraphProgress?>()
        val lifecycle = AndroidGraphLifecycle(
            callCore = { request ->
                requests += JSONObject(request).getJSONObject("params")
                """{"ok":true,"result":{"selectedGraphId":"plain-1","graphs":[],"graphBootstrap":{"kind":"download","isEncrypted":false,"generation":3}}}"""
            }, effects = storage, accessTokenProvider = { "access" }, onProgress = { progress += it },
        )
        val result = lifecycle.openGraphForResync("plain-1")
        assertTrue(progress.isEmpty())
        assertTrue(result.succeeded)
        assertEquals(1, storage.downloads)
        assertTrue(requests.none { it.optString("action") in listOf("selectGraph", "openGraph") })
        val imported = requests.single { it.optString("action") == "importSnapshot" }
        val payload = JSONObject(imported.getString("payload"))
        assertTrue(payload.getBoolean("forceSnapshot"))
        assertEquals(3, payload.getInt("generation"))
        assertEquals(listOf("/tmp/download"), storage.cleaned)
    }

    @Test
    fun `resync preserves the snapshot metadata rejection reason`() = runBlocking {
        val reason = "Snapshot cursor metadata is invalid"
        val lifecycle = AndroidGraphLifecycle(
            callCore = {
                """{"ok":true,"result":{"selectedGraphId":"plain-1","graphs":[],"graphBootstrap":{"kind":"download","isEncrypted":false,"generation":3}}}"""
            },
            effects = Storage(AndroidGraphSnapshotException(reason)),
        )

        val result = lifecycle.openGraphForResync("plain-1")
        assertEquals(false, result.succeeded)
        assertEquals(reason, result.message)
    }

    @Test
    fun `deferred snapshot import cleans its download and preserves the core failure`() = runBlocking {
        val storage = Storage()
        val progress = mutableListOf<AndroidGraphProgress?>()
        val lifecycle = AndroidGraphLifecycle(
            callCore = { request ->
                if (JSONObject(request).getJSONObject("params").optString("action") == "importSnapshot")
                    """{"ok":false,"error":{"code":"snapshot_deferred","message":"Still editing"}}"""
                else """{"ok":true,"result":{"selectedGraphId":"plain-1","graphs":[],"graphBootstrap":{"kind":"download","isEncrypted":false,"generation":3}}}"""
            }, effects = storage, accessTokenProvider = { "access" }, onProgress = { progress += it },
        )
        val result = lifecycle.openGraphForResync("plain-1")
        assertTrue(progress.isEmpty())
        assertEquals(false, result.succeeded)
        assertEquals("snapshot_deferred\nStill editing", result.message)
        assertEquals(listOf("/tmp/download"), storage.cleaned)
    }

    @Test
    fun `opening a graph explicitly still reports snapshot progress`() = runBlocking {
        val progress = mutableListOf<AndroidGraphProgress?>()
        val lifecycle = AndroidGraphLifecycle(
            callCore = {
                """{"ok":true,"result":{"selectedGraphId":"plain-1","graphs":[],"graphBootstrap":{"kind":"download","isEncrypted":false,"generation":3}}}"""
            }, effects = Storage(), accessTokenProvider = { "access" }, onProgress = { progress += it },
        )
        val opened = lifecycle.execute(NativeEffect(1, "open-graph", "plain-1"))
        assertTrue(opened.succeeded)
        assertEquals(listOf("downloading", "decoding", "importing", "opening", null), progress.map { it?.phase })
    }

    @Test
    fun `unlocking a remote encrypted graph downloads and imports its first snapshot`() = runBlocking {
        val storage = Storage()
        var opened = 0
        val requests = mutableListOf<JSONObject>()
        val progress = mutableListOf<AndroidGraphProgress?>()
        val graph = """{"id":"encrypted-1","name":"Private","isEncrypted":true}"""
        val lifecycle = AndroidGraphLifecycle(
            callCore = { request ->
                val params = JSONObject(request).getJSONObject("params")
                requests += params
                when (params.getString("action")) {
                    "unlockGraph" ->
                        """{"ok":true,"result":{"selectedGraphId":"encrypted-1","graphs":[$graph]}}"""
                    "bootstrapGraph" ->
                        """{"ok":true,"result":{"selectedGraphId":"encrypted-1","graphs":[$graph],"graphBootstrap":{"kind":"download","isEncrypted":true,"generation":4}}}"""
                    "importSnapshot" ->
                        """{"ok":true,"result":{"selectedGraphId":"encrypted-1"}}"""
                    else -> error("Unexpected core action")
                }
            },
            effects = storage,
            accessTokenProvider = { "access" },
            onProgress = { progress += it },
            onGraphOpened = { opened++ },
        )

        val result = lifecycle.execute(NativeEffect(1, "unlock-graph", "correct horse"))

        assertTrue(result.succeeded)
        assertEquals(1, opened)
        assertEquals(
            listOf("unlockGraph", "bootstrapGraph", "importSnapshot"),
            requests.map { it.getString("action") },
        )
        assertEquals("correct horse", requests.first().getString("payload"))
        val bootstrapPayload = JSONObject(
            requests.single { it.getString("action") == "bootstrapGraph" }.getString("payload"),
        )
        assertEquals("encrypted-1", bootstrapPayload.getString("graphId"))
        assertEquals(listOf("encrypted-1"), storage.downloadedGraphIds)
        val importPayload = JSONObject(
            requests.single { it.getString("action") == "importSnapshot" }.getString("payload"),
        )
        assertEquals("encrypted-1", importPayload.getString("graphId"))
        assertTrue(importPayload.getBoolean("isEncrypted"))
        assertEquals(4, importPayload.getInt("generation"))
        assertEquals(
            listOf("downloading", "decoding", "importing", "opening", null),
            progress.map { it?.phase },
        )
        assertEquals(listOf("/tmp/download"), storage.cleaned)
    }

    @Test
    fun `selecting a locked graph waits for the password before signaling an open graph`() = runBlocking {
        var opened = false
        val storage = Storage()
        val lifecycle = AndroidGraphLifecycle(
            callCore = {
                """{"ok":true,"result":{"selectedGraphId":"encrypted-1","graphs":[],"graphBootstrap":{"kind":"locked","isEncrypted":true}}}"""
            },
            effects = storage,
            onGraphOpened = { opened = true },
        )
        assertTrue(lifecycle.execute(NativeEffect(1, "open-graph", "encrypted-1")).succeeded)
        assertEquals(false, opened)
        assertEquals(0, storage.downloads)
    }

    @Test
    fun `wrong encrypted graph password does not bootstrap or download`() = runBlocking {
        val storage = Storage()
        val requests = mutableListOf<JSONObject>()
        val lifecycle = AndroidGraphLifecycle(
            callCore = { request ->
                requests += JSONObject(request).getJSONObject("params")
                """{"ok":false,"error":{"code":"graph_unlock_failed","message":"authenticationFailure"}}"""
            },
            effects = storage,
            accessTokenProvider = { "access" },
        )

        val result = lifecycle.execute(NativeEffect(1, "unlock-graph", "wrong horse"))

        assertEquals(false, result.succeeded)
        assertEquals("authenticationFailure", result.message)
        assertEquals(listOf("unlockGraph"), requests.map { it.getString("action") })
        assertEquals(0, storage.downloads)
    }

    @Test
    fun `unlocking a locally cached encrypted graph opens without downloading`() = runBlocking {
        val storage = Storage()
        val requests = mutableListOf<JSONObject>()
        val graph = """{"id":"encrypted-1","name":"Private","isEncrypted":true}"""
        val lifecycle = AndroidGraphLifecycle(
            callCore = { request ->
                val params = JSONObject(request).getJSONObject("params")
                requests += params
                when (params.getString("action")) {
                    "unlockGraph" ->
                        """{"ok":true,"result":{"selectedGraphId":"encrypted-1","graphs":[$graph]}}"""
                    "bootstrapGraph" ->
                        """{"ok":true,"result":{"selectedGraphId":"encrypted-1","graphs":[$graph],"graphBootstrap":{"kind":"ready","isEncrypted":true,"generation":1}}}"""
                    else -> error("Unexpected core action")
                }
            },
            effects = storage,
            accessTokenProvider = { "access" },
        )

        val result = lifecycle.execute(NativeEffect(1, "unlock-graph", "correct horse"))

        assertTrue(result.succeeded)
        assertEquals(listOf("unlockGraph", "bootstrapGraph"), requests.map { it.getString("action") })
        val bootstrapPayload = JSONObject(
            requests.single { it.getString("action") == "bootstrapGraph" }.getString("payload"),
        )
        assertEquals("encrypted-1", bootstrapPayload.getString("graphId"))
        assertEquals(0, storage.downloads)
    }
}
