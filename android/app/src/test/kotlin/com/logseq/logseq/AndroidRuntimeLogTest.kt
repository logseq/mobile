package com.logseq.logseq

import com.logseq.logseq.AndroidRuntimeLog
import com.logseq.logseq.AndroidRuntimeLogLevel
import com.logseq.logseq.AndroidRuntimeLogSource
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.json.JSONObject

class AndroidRuntimeLogTest {
    @Test
    fun `background sync history survives eviction and restart`() {
        val directory = Files.createTempDirectory("background-sync-test").toFile()
        try {
            val file = directory.resolve("background-sync.json")
            val log = AndroidRuntimeLog(capacity = 1, backgroundSyncFile = file)
            val anHourAgo = System.currentTimeMillis() - 3_600_000L
            log.append(AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.CORE, "Background sync started",
                anHourAgo, persistForBackgroundSync = true)
            log.append(AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.UI, "Opened graph")
            log.append(AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.UI, "Opened settings")

            assertEquals(listOf("Background sync started", "Opened settings"), log.records().map { it.message })
            val reopened = AndroidRuntimeLog(capacity = 1, backgroundSyncFile = file)
            assertEquals(listOf("Background sync started"), reopened.records().map { it.message })
            assertEquals(anHourAgo, reopened.records().single().timestampMilliseconds)
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `background sync history trims by file size`() {
        val directory = Files.createTempDirectory("background-sync-size-test").toFile()
        try {
            val file = directory.resolve("background-sync.jsonl")
            val log = AndroidRuntimeLog(backgroundSyncFile = file)
            val payload = "日".repeat(90_000)
            for (number in 1..4) {
                log.append(AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.CORE, "$number $payload",
                    persistForBackgroundSync = true)
            }

            assertTrue(file.length() <= 1_048_576)
            val reopened = AndroidRuntimeLog(backgroundSyncFile = file)
            assertEquals(listOf("3 $payload", "4 $payload"), reopened.records().map { it.message })
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `background history view limits each source after filtering`() {
        val directory = Files.createTempDirectory("background-sync-source-test").toFile()
        try {
            val file = directory.resolve("background-sync.jsonl")
            val log = AndroidRuntimeLog(backgroundSyncFile = file)
            log.append(AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.CORE, "Replay finished",
                persistForBackgroundSync = true)
            repeat(500) {
                log.append(AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.UI, "Scheduled refresh",
                    persistForBackgroundSync = true)
            }

            val reopened = AndroidRuntimeLog(backgroundSyncFile = file)
            assertEquals(listOf("Replay finished"), reopened.records(AndroidRuntimeLogSource.CORE).map { it.message })
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `last error survives filtering and ring buffer eviction`() {
        val log = AndroidRuntimeLog(capacity = 1)
        log.append(AndroidRuntimeLogLevel.ERROR, AndroidRuntimeLogSource.UI, "Latest error")
        log.append(AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.CORE, "Connected")
        assertTrue(log.records(source = AndroidRuntimeLogSource.CORE, errorsOnly = true).isEmpty())
        assertEquals("Latest error", log.lastError?.message)
        val snapshot = JSONObject(log.encodedSnapshot(AndroidRuntimeLogSource.CORE, true, true))
        assertEquals(0, snapshot.getJSONArray("records").length())
        assertEquals("Latest error", snapshot.getJSONObject("lastError").getString("message"))
    }

    @Test
    fun `only errors reach the diagnostic alert observer while all records are retained`() {
        val errors = mutableListOf<String>()
        val log = AndroidRuntimeLog(onError = errors::add)
        log.append(AndroidRuntimeLogLevel.ERROR, AndroidRuntimeLogSource.UI, "Authentication failed")
        log.append(AndroidRuntimeLogLevel.ERROR, AndroidRuntimeLogSource.CORE, "Sync failed")
        log.append(AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.UI, "Opened graph")
        assertEquals(listOf("Authentication failed", "Sync failed"), errors)
        assertEquals(3, log.records().size)
    }

    @Test
    fun `bounds filters and orders runtime records like iOS`() {
        val log = AndroidRuntimeLog(capacity = 2)
        log.append(AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.UI, "first", 1)
        log.append(AndroidRuntimeLogLevel.ERROR, AndroidRuntimeLogSource.CORE, "second", 2)
        log.append(AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.CORE, "third", 3)

        assertEquals(listOf("second", "third"), log.records().map { it.message })
        assertEquals(
            listOf("second"),
            log.records(source = AndroidRuntimeLogSource.CORE, errorsOnly = true)
                .map { it.message },
        )
        assertEquals(
            listOf("third", "second"),
            log.records(source = AndroidRuntimeLogSource.CORE, newestFirst = true)
                .map { it.message },
        )
    }

    @Test
    fun `encodes the LG runtime log payload and escapes messages`() {
        val log = AndroidRuntimeLog(capacity = 2)
        log.append(
            AndroidRuntimeLogLevel.ERROR,
            AndroidRuntimeLogSource.UI,
            "Failed \"safely\"\nnext",
            0,
        )

        val encoded = log.encodedRecords(
            source = AndroidRuntimeLogSource.UI,
            errorsOnly = true,
            newestFirst = false,
        )

        assertTrue(encoded.contains("\"level\":\"ERROR\""))
        assertTrue(encoded.contains("\"source\":\"ui\""))
        assertTrue(encoded.contains("Failed \\\"safely\\\"\\nnext"))
    }
}
