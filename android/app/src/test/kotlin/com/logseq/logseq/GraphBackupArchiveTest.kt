package com.logseq.logseq

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream
import org.junit.Assert.*
import org.junit.Test

class GraphBackupArchiveTest {
    private fun fixture(root: File): File = File(root, "source").apply {
        mkdir(); File(this, "graph.sqlite").writeText("database")
        File(this, "sync.checkpoint").writeText("checkpoint")
        File(this, "Assets").mkdir(); File(this, "Assets/uuid.mp3").writeBytes(ByteArray(200000) { (it % 231).toByte() })
    }
    private fun archive(source: File): ByteArray = ByteArrayOutputStream().also {
        GraphBackupArchive.write(source, it, "old-id", "Meine Notizen")
    }.toByteArray()
    private fun rewrite(bytes: ByteArray, change: (String, ByteArray) -> Pair<String, ByteArray>?): ByteArray {
        val output = ByteArrayOutputStream()
        ZipOutputStream(output).use { zip -> ZipInputStream(ByteArrayInputStream(bytes)).use { input ->
            while (true) { val entry = input.nextEntry ?: break
                val changed = change(entry.name, input.readBytes()) ?: continue
                zip.putNextEntry(ZipEntry(changed.first)); zip.write(changed.second); zip.closeEntry()
            }
        } }
        return output.toByteArray()
    }
    @Test fun `round trip preserves every byte without modifying source`() {
        val root = java.nio.file.Files.createTempDirectory("backup-test").toFile()
        try {
            val source = fixture(root); val before = File(source, "Assets/uuid.mp3").readBytes()
            val imported = GraphBackupArchive.read(ByteArrayInputStream(archive(source)), root)
            assertEquals("old-id", imported.originalGraphId); assertEquals("Meine Notizen", imported.name)
            assertArrayEquals(before, File(imported.directory, "Assets/uuid.mp3").readBytes())
            assertArrayEquals(before, File(source, "Assets/uuid.mp3").readBytes())
        } finally { root.deleteRecursively() }
    }
    @Test fun `corruption missing files and escaping paths fail and remove staging`() {
        val root = java.nio.file.Files.createTempDirectory("backup-invalid").toFile()
        try {
            val bytes = archive(fixture(root))
            val corrupt = rewrite(bytes) { name, content -> name to if (name.endsWith("mp3")) byteArrayOf(1) else content }
            val missing = rewrite(bytes) { name, content -> if (name.endsWith("mp3")) null else name to content }
            val escaping = rewrite(bytes) { name, content -> (if (name.endsWith("mp3")) "../escape" else name) to content }
            listOf(corrupt, missing, escaping).forEach { invalid ->
                try { GraphBackupArchive.read(ByteArrayInputStream(invalid), root); fail("Expected rejection") }
                catch (_: IllegalArgumentException) {} catch (_: IllegalStateException) {}
                assertFalse(File(root.parentFile, "escape").exists())
                assertEquals(listOf("source"), root.list()!!.sorted())
            }
        } finally { root.deleteRecursively() }
    }
    @Test fun `v1 rejects sidecars nested assets and oversized checkpoints before extraction`() {
        val root = java.nio.file.Files.createTempDirectory("backup-allowlist").toFile()
        try {
            val bytes = archive(fixture(root))
            listOf("graph.sqlite-wal", "search/db.sqlite", "Assets/sub/uuid.mp3").forEach { forbidden ->
                val invalid = rewrite(bytes) { name, content ->
                    if (name == "manifest.json") {
                        val manifest = org.json.JSONObject(String(content, Charsets.UTF_8))
                        val files = manifest.getJSONArray("files")
                        for (index in 0 until files.length()) {
                            val entry = files.getJSONObject(index)
                            if (entry.getString("path") == "Assets/uuid.mp3") entry.put("path", forbidden)
                        }
                        name to manifest.toString().toByteArray(Charsets.UTF_8)
                    } else (if (name == "Assets/uuid.mp3") forbidden else name) to content
                }
                assertRejected(invalid, root)
            }
            val oversized = rewrite(bytes) { name, content ->
                if (name == "manifest.json") {
                    val manifest = org.json.JSONObject(String(content, Charsets.UTF_8))
                    val files = manifest.getJSONArray("files")
                    for (index in 0 until files.length()) {
                        val entry = files.getJSONObject(index)
                        if (entry.getString("path") == "sync.checkpoint") entry.put("size", 1024L * 1024 + 1)
                    }
                    name to manifest.toString().toByteArray(Charsets.UTF_8)
                } else name to content
            }
            assertRejected(oversized, root)
        } finally { root.deleteRecursively() }
    }
    private fun assertRejected(bytes: ByteArray, root: File) {
        try { GraphBackupArchive.read(ByteArrayInputStream(bytes), root); fail("Expected rejection") }
        catch (_: IllegalArgumentException) {} catch (_: IllegalStateException) {}
        assertEquals(listOf("source"), root.list()!!.sorted())
    }
    @Test fun `declared totals reject overflow and space shortage without arbitrary size cap`() {
        assertEquals(Long.MAX_VALUE, GraphBackupArchive.declaredTotal(listOf(Long.MAX_VALUE), Long.MAX_VALUE))
        listOf(listOf(Long.MAX_VALUE, 1L), listOf(51L, 50L), listOf(-1L)).forEach { sizes ->
            try { GraphBackupArchive.declaredTotal(sizes, 100L); fail("Expected rejection") }
            catch (_: IllegalArgumentException) {}
        }
    }

}
