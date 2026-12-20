package com.logseq.logseq

import java.io.File
import com.logseq.logseq.resolveAndroidFile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

class AndroidPlatformServicesTest {
    @Test
    fun `servers with the same graph ID keep separate catalogs and checkpoints`() {
        val directory = java.nio.file.Files.createTempDirectory("sync-servers").toFile()
        try {
            val custom = "http://sync.example.ts.net:8787"
            fun root(url: String) = serverStorageRoot(directory, url, custom)
            assertEquals(directory, root(custom))
            assertEquals(root(custom), root("$custom/api/"))
            assertNotEquals(root(custom), root("$custom/team"))
            val servers = listOf(custom, DEFAULT_BASE_URL)
            for (server in servers) {
                val graph = AndroidGraphLocalStorage.prepare(File(root(server), "graphs"), "same-id", "Notes")
                File(graph, "sync.checkpoint").writeText(server)
                File(root(server), "logseq.sqlite").writeText(server)
            }
            for (server in servers) {
                val graph = AndroidGraphLocalStorage.directory(File(root(server), "graphs"), "same-id")
                assertEquals(server, File(graph, "sync.checkpoint").readText())
                assertEquals(server, File(root(server), "logseq.sqlite").readText())
            }
        } finally { directory.deleteRecursively() }
    }

    @Test
    fun `equivalent server URLs keep downloaded graphs and unsynced edits visible`() {
        val files = File("files")
        fun root(url: String) = serverStorageRoot(files, url, DEFAULT_BASE_URL)
        assertEquals(files, root("https://API.LOGSEQ.IO:443/api/"))
        assertEquals(root("http://sync.example/team"), root("http://SYNC.EXAMPLE:80/team/api"))
        assertNotEquals(root("http://sync.example/team"), root("http://sync.example:8787/team"))
        assertNotEquals(root("https://sync.example/team"), root("https://sync.example/Team"))
        assertNotEquals(root("https://sync.example"), root("http://sync.example"))
    }

    @Test
    fun `storage keeps distinct API path prefixes even at the host root`() {
        val files = File("files")
        fun root(path: String) = serverStorageRoot(files, DEFAULT_BASE_URL + path, DEFAULT_BASE_URL)
        assertEquals(files, root("/"))
        assertNotEquals(files, root("//"))
        assertEquals(root("//"), root("//api/"))
        assertNotEquals(root("/team/"), root("/team//"))
    }

    @Test
    fun `relative assets resolve against the app files directory`() {
        assertEquals(
            File("/data/user/0/com.logseq.logseq/files/Assets/photo.png"),
            resolveAppFile(
                File("/data/user/0/com.logseq.logseq/files"),
                "Assets/photo.png",
            ),
        )
    }

    @Test
    fun `absolute asset paths remain unchanged`() {
        assertEquals(
            File("/data/user/0/com.logseq.logseq/cache/shared.png"),
            resolveAppFile(
                File("/data/user/0/com.logseq.logseq/files"),
                "/data/user/0/com.logseq.logseq/cache/shared.png",
            ),
        )
    }

    @Test
    fun `shared Android paths resolve relative uploads against app storage`() {
        assertEquals(
            File("/data/user/0/com.logseq.logseq/files/Assets/upload.png"),
            resolveAndroidFile(
                File("/data/user/0/com.logseq.logseq/files"),
                "Assets/upload.png",
            ),
        )
    }

    @Test
    fun `blank base URL falls back to the local backend`() {
        assertEquals(DEFAULT_BASE_URL, normalizedBaseUrl(""))
        assertEquals(DEFAULT_BASE_URL, normalizedBaseUrl("   "))
    }

    @Test
    fun `configured base URL is trimmed and preserved`() {
        assertEquals(
            "https://sync.example.com",
            normalizedBaseUrl("  https://sync.example.com  "),
        )
    }

    @Test
    fun `stored session inspection does not require token decryption`() {
        assertEquals(false, hasStoredToken(null))
        assertEquals(false, hasStoredToken(""))
        assertEquals(false, hasStoredToken("   "))
        assertEquals(true, hasStoredToken("encrypted-token-envelope"))
    }

    @Test
    fun `asset titles cannot escape the Assets directory`() {
        assertEquals("photo.png", safeAssetTitle("../../photo.png"))
        assertEquals("Attachment", safeAssetTitle(""))
        assertEquals("Attachment", safeAssetTitle(null))
    }
}
