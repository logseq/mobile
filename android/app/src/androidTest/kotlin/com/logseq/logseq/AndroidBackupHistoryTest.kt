package com.logseq.logseq

import androidx.test.platform.app.InstrumentationRegistry
import com.logseq.logseq.runtime.LogseqNativeBridge
import com.logseq.logseq.runtime.NativeCoreSession
import com.logseq.logseq.runtime.NativeCoreThread
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.eclipse.jgit.api.Git
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

/** Real JNI/SQLite, ZIP transport and Android filesystem/JGit, isolated from user graphs. */
class AndroidBackupHistoryTest {
    @Test fun caseOnlyHistoryRenameOnExternalStorage() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val root = java.nio.file.Files.createTempDirectory(checkNotNull(context.getExternalFilesDir(null)).toPath(), "case-history-qa-").toFile()
        try {
            File(root, "pages").mkdir()
            val original = File(root, "pages/Note.md").apply { writeText("same bytes") }
            val history = LocalGraphHistory(root)
            history.changed(listOf("pages/Note.md"))
            history.commit()
            val temporary = File(root, "pages/.case-temp")
            assertTrue(original.renameTo(temporary))
            assertTrue(temporary.renameTo(File(root, "pages/note.md")))
            history.changed(listOf("pages/Note.md", "pages/note.md"), listOf("pages/note.md"))
            assertNotNull(history.commit())
            assertEquals(listOf("note.md"), File(root, "pages").listFiles()!!.map { it.name })
            Git.open(root).use { git ->
                val head = git.log().call().first()
                assertNull(org.eclipse.jgit.treewalk.TreeWalk.forPath(git.repository, "pages/Note.md", head.tree))
                assertNotNull(org.eclipse.jgit.treewalk.TreeWalk.forPath(git.repository, "pages/note.md", head.tree))
            }
        } finally { root.deleteRecursively() }
    }

    @Test fun offlineBackupRestoreAndHistoryRoundTrip(): Unit = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val root = java.nio.file.Files.createTempDirectory(context.cacheDir.toPath(), "backup-history-qa-").toFile()
        val external = java.nio.file.Files.createTempDirectory(
            checkNotNull(context.getExternalFilesDir(null)).toPath(), "history-qa-").toFile()
        val caseProbe = File(external, "CaseProbe").apply { writeText("probe") }
        android.util.Log.i("DeltosBackupQA", "external_case_sensitive=${!File(external, "caseprobe").exists()}")
        caseProbe.delete()
        NativeCoreSession.gate.withLock {
            val bridge = LogseqNativeBridge()
            try {
                AndroidE2EECrypto.initialize(context)
                AndroidHttpTransport.initialize(context)
                withContext(NativeCoreThread.dispatcher) { bridge.initialize(authenticationCode = 5) }
                suspend fun request(method: String, params: JSONObject): JSONObject {
                    val raw = bridge.callCore(JSONObject().put("apiVersion", 1).put("method", method).put("params", params).toString())
                    val response = JSONObject(raw)
                    assertTrue(raw, response.optBoolean("ok"))
                    return response.getJSONObject("result")
                }
                suspend fun action(name: String, payload: String): JSONObject = request("dispatch",
                    JSONObject().put("action", name).put("payload", payload))
                fun md5(file: File) = MessageDigest.getInstance("MD5").digest(file.readBytes()).joinToString("") { "%02x".format(it) }
                request("open", JSONObject().put("path", File(root, "catalog.sqlite").path))
                val graphs = File(root, "graphs").apply { mkdir() }
                val graph = UUID.randomUUID().toString()
                val original = File(graphs, graph).apply { mkdir() }
                action("createLocalGraph", JSONObject().put("graphId", graph).put("name", "Backup QA")
                    .put("activePath", File(original, "graph.sqlite").path)
                    .put("checkpointPath", File(original, "sync.checkpoint").path).toString())
                action("openGraph", JSONObject().put("graphId", graph)
                    .put("activePath", File(original, "graph.sqlite").path)
                    .put("checkpointPath", File(original, "sync.checkpoint").path).put("isEncrypted", false).toString())
                val sent = action("send", "Geräteprüfung – Grüße 👋")
                val blocks = sent.getJSONArray("blocks")
                val textBlock = (0 until blocks.length()).map { blocks.getJSONObject(it) }
                    .first { it.optString("title").contains("Geräteprüfung") }.getString("uuid")
                val attachment = File(root, "recording.m4a").apply { writeBytes(ByteArray(200_000) { (it % 251).toByte() }) }
                val assetId = UUID.randomUUID().toString()
                action("addAsset", JSONObject().put("uuid", assetId).put("title", "Aufnahme")
                    .put("assetType", "m4a").put("assetSize", attachment.length()).put("assetChecksum", md5(attachment))
                    .put("localPath", attachment.path).toString())
                val image = File(root, "image.png").apply {
                    val bytes = ByteArray(4 * 1024 * 1024)
                    java.util.Base64.getDecoder().decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==").copyInto(bytes)
                    writeBytes(bytes)
                }
                val imageId = UUID.randomUUID().toString()
                action("addAsset", JSONObject().put("uuid", imageId).put("title", "Bild")
                    .put("assetType", "png").put("assetSize", image.length()).put("assetChecksum", md5(image))
                    .put("localPath", image.path).toString())
                action("outlinerEvent", JSONObject().put("type", "tapBlock").put("uuid", textBlock).toString())
                val latest = "Geräteprüfung – Grüße 👋 letztes Wort"
                action("outlinerEvent", JSONObject().put("type", "textChanged").put("title", latest)
                    .put("caretUTF16Offset", latest.length).toString())
                // No saveEditing call: taking a backup must save the active edit.
                val stage = File(root, "snapshot").apply { mkdir() }
                val metadata = action("prepareGraphBackup", JSONObject().put("stagingPath", stage.path).toString())
                assertEquals("Backup QA", metadata.getString("name"))
                val originalHash = md5(File(original, "graph.sqlite"))
                val bytes = ByteArrayOutputStream().also {
                    GraphBackupArchive.write(stage, it, metadata.getString("graphId"), metadata.getString("name"))
                }.toByteArray()
                val imported = GraphBackupArchive.read(ByteArrayInputStream(bytes), root)
                val restoredId = UUID.randomUUID().toString()
                action("restoreGraphBackup", JSONObject().put("stagingPath", imported.directory.path)
                    .put("graphId", restoredId).put("originalGraphId", imported.originalGraphId).put("name", "Restored QA").toString())
                assertEquals(originalHash, md5(File(original, "graph.sqlite")))
                assertArrayEquals(attachment.readBytes(), File(imported.directory, "Assets/$assetId.m4a").readBytes())
                assertEquals(md5(image), md5(File(imported.directory, "Assets/$imageId.png")))
                val restored = File(graphs, restoredId)
                assertTrue(imported.directory.renameTo(restored))
                action("recoverLocalGraphs", JSONObject().put("graphsDirectory", graphs.path).toString())
                action("selectGraph", restoredId)
                val opened = action("openGraph", JSONObject().put("graphId", restoredId)
                    .put("activePath", File(restored, "graph.sqlite").path)
                    .put("checkpointPath", File(restored, "sync.checkpoint").path).put("isEncrypted", false).toString())
                assertTrue(opened.toString(), opened.toString().contains("Geräteprüfung"))
                assertTrue(opened.toString(), opened.toString().contains("letztes Wort"))
                var maxFlushMs = 0L
                suspend fun flush(force: Boolean): JSONObject {
                    val start = android.os.SystemClock.elapsedRealtime()
                    val result = action("flushMarkdownMirror", JSONObject().put("force", force).put("mirrorRoot", external.path).toString())
                    maxFlushMs = maxOf(maxFlushMs, android.os.SystemClock.elapsedRealtime() - start)
                    return result
                }
                var mirror = flush(true)
                kotlinx.coroutines.withTimeout(30_000) {
                    while (mirror.optBoolean("pending")) {
                        kotlinx.coroutines.delay(10)
                        mirror = flush(false)
                    }
                }
                assertFalse(mirror.toString(), mirror.optBoolean("pending"))
                assertEquals(mirror.toString(), 0, mirror.getJSONArray("errors").length())
                android.util.Log.i("DeltosBackupQA", "max_flush_ms=$maxFlushMs image_bytes=${image.length()}")
                val paths = mirror.getJSONArray("changed")
                val files = mirror.getJSONArray("files")
                val directory = File(mirror.getString("path"))
                val history = LocalGraphHistory(directory)
                history.changed(List(paths.length()) { paths.getString(it) }, List(files.length()) { files.getString(it) })
                assertNotNull(history.commit())
                assertNull(history.commit())
                Git.open(directory).use { git -> assertEquals(1, git.log().call().count()) }
                assertTrue(directory.walkTopDown().filter { it.extension == "md" }.any { it.readText().contains("Geräteprüfung") })
                action("acknowledgeMarkdownMirror", JSONObject().put("graphId", restoredId).put("revision", mirror.getInt("revision")).toString())
            } finally {
                withContext(NativeCoreThread.dispatcher) { bridge.close() }
                root.deleteRecursively()
                external.deleteRecursively()
            }
        }
    }
}
