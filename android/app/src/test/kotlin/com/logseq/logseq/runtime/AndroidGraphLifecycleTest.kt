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
    fun `creating a local graph uses createLocalGraph and skips snapshot download`() = runBlocking {
        val root = java.nio.file.Files.createTempDirectory("local-create-test").toFile()
        try {
            val graphsDir = java.io.File(root, "graphs").apply { mkdirs() }
            var persistedGraphId = ""
            val storage = object : AndroidGraphStorage {
                var downloads = 0
                override fun loadStorageState() = AndroidStorageState(
                    "${root.path}/logseq.sqlite", graphsDir.path, "https://api.logseq.io", "", emptyList(),
                )
                override suspend fun downloadGraphSnapshot(
                    baseUrl: String, graphId: String, accessToken: String, workingDirectory: String,
                    callCore: suspend (String) -> String,
                    onProgress: (String, Long, Long?) -> Unit,
                ): AndroidDownloadedSnapshot {
                    downloads++
                    error("local creation must not download snapshots")
                }
                override fun persistSelectedGraphId(graphId: String) { persistedGraphId = graphId }
                override fun deleteTemporaryFile(path: String) = Unit
            }
            val actions = mutableListOf<String>()
            var createdGraphId = ""
            val lifecycle = AndroidGraphLifecycle(
                callCore = { raw ->
                    val params = JSONObject(raw).getJSONObject("params")
                    val action = params.getString("action")
                    actions += action
                    when (action) {
                        "createLocalGraph" -> {
                            val payload = JSONObject(params.getString("payload"))
                            createdGraphId = payload.getString("graphId")
                            """{"ok":true,"result":{"selectedGraphId":"$createdGraphId","graphs":[{"id":"$createdGraphId","name":"Notes","origin":"local","isEncrypted":false,"isReady":true}]}}"""
                        }
                        "selectGraph" -> """{"ok":true,"result":{"selectedGraphId":"$createdGraphId","graphs":[{"id":"$createdGraphId","name":"Notes","origin":"local","isEncrypted":false,"isReady":true}]}}"""
                        "bootstrapGraph" -> """{"ok":true,"result":{"selectedGraphId":"$createdGraphId","selectedGraphOrigin":"local","graphBootstrap":{"kind":"ready","isEncrypted":false,"syncAllowed":false,"generation":0}}}"""
                        else -> error("unexpected action: $action")
                    }
                },
                effects = storage,
                createLocally = { true },
            )
            val result = lifecycle.execute(NativeEffect(1, "create-graph", "Notes", value = 0))
            assertTrue(result.succeeded)
            assertEquals(listOf("createLocalGraph", "selectGraph", "bootstrapGraph"), actions)
            assertEquals(createdGraphId, persistedGraphId)
            assertEquals(0, storage.downloads)
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun `failed local graph creation removes the newly prepared directory`() = runBlocking {
        val root = java.nio.file.Files.createTempDirectory("local-create-fail").toFile()
        try {
            val graphsDir = java.io.File(root, "graphs").apply { mkdirs() }
            val storage = object : AndroidGraphStorage {
                override fun loadStorageState() = AndroidStorageState(
                    "${root.path}/logseq.sqlite", graphsDir.path, "https://api.logseq.io", "", emptyList(),
                )
                override suspend fun downloadGraphSnapshot(
                    baseUrl: String, graphId: String, accessToken: String, workingDirectory: String,
                    callCore: suspend (String) -> String,
                    onProgress: (String, Long, Long?) -> Unit,
                ): AndroidDownloadedSnapshot = error("unexpected download")
                override fun persistSelectedGraphId(graphId: String) = Unit
                override fun deleteTemporaryFile(path: String) = Unit
            }
            val lifecycle = AndroidGraphLifecycle(
                callCore = { """{"ok":false,"error":{"code":"graph_create_failed","message":"disk full"}}""" },
                effects = storage,
                createLocally = { true },
            )
            val result = lifecycle.execute(NativeEffect(1, "create-graph", "Broken", value = 0))
            assertEquals(false, result.succeeded)
            assertEquals(emptyList<java.io.File>(), graphsDir.listFiles()?.toList().orEmpty())
        } finally {
            root.deleteRecursively()
        }
    }
}
