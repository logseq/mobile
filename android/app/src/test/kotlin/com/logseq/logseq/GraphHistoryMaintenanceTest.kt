package com.logseq.logseq

import com.logseq.logseq.runtime.GraphHistoryMaintenance
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class GraphHistoryMaintenanceTest {
    @Test fun coalescesCommitsAndAcknowledgesOnlyAfterSuccessfulCommit() = runBlocking {
        var clock = 0L
        var revision = 1
        var fails = false
        var commits = 0
        var acknowledged = 0
        val maintenance = GraphHistoryMaintenance(callCore = { raw ->
            val action = JSONObject(raw).getJSONObject("params").getString("action")
            if (action == "acknowledgeMarkdownMirror") {
                acknowledged++
                """{"ok":true,"result":{}}"""
            } else """{"ok":true,"result":{"graphId":"graph","path":"/mirror","revision":$revision,"pending":false,"changed":["pages/Note.md"]}}"""
        }, commit = { _, paths, _ ->
            assertEquals(listOf("pages/Note.md"), paths)
            if (fails) error("Disk full")
            commits++
            "commit"
        }, now = { clock })
        maintenance.maintain()
        assertEquals(0, commits)
        clock = 50_000
        revision++
        maintenance.maintain()
        clock = 100_000
        maintenance.maintain()
        assertEquals(0, commits)
        fails = true
        assertThrows(IllegalStateException::class.java) { runBlocking { maintenance.maintain(force = true) } }
        assertEquals(0, acknowledged)
        fails = false
        clock = 120_000
        maintenance.maintain()
        assertEquals(1, commits)
        assertEquals(1, acknowledged)
    }

    @Test fun pendingRenderingDoesNotCommitOrAcknowledge() = runBlocking {
        val maintenance = GraphHistoryMaintenance(callCore = {
            """{"ok":true,"result":{"graphId":"graph","path":"/mirror","revision":1,"pending":true}}"""
        }, commit = { _, _, _ -> error("Must wait for the renderer") })
        val result = maintenance.maintain(force = true)
        assertNull(result.commitId)
        assertFalse(result.confirmed)
    }

    @Test fun acknowledgesPublishedCommitOnRetryWithoutCreatingAnotherCommit() = runBlocking {
        var failAcknowledgement = true
        var attempts = 0
        var clock = 0L
        val maintenance = GraphHistoryMaintenance(callCore = { raw ->
            if (JSONObject(raw).getJSONObject("params").getString("action") == "acknowledgeMarkdownMirror") {
                if (failAcknowledgement) error("Interrupted acknowledgement")
                """{"ok":true,"result":{}}"""
            } else """{"ok":true,"result":{"graphId":"graph","path":"/mirror","revision":1,"pending":false,"hasChanges":true,"changed":["pages/Note.md"],"files":["pages/Note.md"]}}"""
        }, commit = { _, _, _ -> if (++attempts == 1) "already-published" else null }, now = { clock })
        assertThrows(IllegalStateException::class.java) { runBlocking { maintenance.maintain(force = true) } }
        failAcknowledgement = false
        clock = 60_000
        val retry = maintenance.maintain()
        assertNull(retry.commitId)
        assertTrue(retry.confirmed)
        assertEquals(2, attempts)
    }

    @Test fun reusedRevisionWithNewFilesIsStillCommitted() = runBlocking {
        var commits = 0
        val maintenance = GraphHistoryMaintenance(callCore = { raw ->
            if (JSONObject(raw).getJSONObject("params").getString("action") == "acknowledgeMarkdownMirror")
                """{"ok":true,"result":{}}"""
            else """{"ok":true,"result":{"graphId":"graph","path":"/mirror","revision":1,"pending":false,"changed":["pages/B.md"],"files":["pages/B.md"]}}"""
        }, commit = { _, _, _ -> commits++; "commit" })
        maintenance.maintain(force = true)
        maintenance.maintain(force = true)
        assertEquals(2, commits)
    }

    @Test fun pollingFetchesInventoryOnlyAtTheCommitBoundary() = runBlocking {
        val directory = java.nio.file.Files.createTempDirectory("history-status-").toFile()
        var clock = 0L
        var hasChanges = true
        val requestedInventories = mutableListOf<Boolean>()
        try {
            val maintenance = GraphHistoryMaintenance(callCore = { raw ->
                val params = JSONObject(raw).getJSONObject("params")
                if (params.getString("action") == "acknowledgeMarkdownMirror") {
                    hasChanges = false
                    """{"ok":true,"result":{}}"""
                } else {
                    val detailed = JSONObject(params.getString("payload")).getBoolean("includeInventory")
                    requestedInventories.add(detailed)
                    val result = JSONObject().put("graphId", "graph").put("path", directory.path)
                        .put("revision", 1).put("pending", false).put("hasChanges", hasChanges)
                        .put("changed", org.json.JSONArray(if (detailed) listOf("pages/Note.md") else emptyList<String>()))
                        .put("files", org.json.JSONArray(if (detailed) listOf("pages/Note.md") else emptyList<String>()))
                    JSONObject().put("ok", true).put("result", result).toString()
                }
            }, commit = { _, paths, files ->
                assertEquals(listOf("pages/Note.md"), paths)
                assertEquals(paths, files)
                java.io.File(directory, ".git").mkdir()
                java.io.File(directory, ".git/HEAD").writeText("ref: refs/heads/main")
                "commit"
            }, now = { clock })
            maintenance.maintain()
            clock = 60_000
            maintenance.maintain()
            clock = 62_000
            maintenance.maintain()
            assertEquals(listOf(false, false, true, false), requestedInventories)
        } finally { directory.deleteRecursively() }
    }

    @Test fun pendingOutcomeSurvivesAnotherPollFinishingTheRender() = runBlocking {
        var first = true
        var commits = 0
        val maintenance = GraphHistoryMaintenance(callCore = { raw ->
            if (JSONObject(raw).getJSONObject("params").getString("action") == "acknowledgeMarkdownMirror") {
                """{"ok":true,"result":{}}"""
            } else {
                val pending = first
                first = false
                """{"ok":true,"result":{"graphId":"graph","path":"/mirror","revision":1,"pending":$pending,"hasChanges":true,"changed":["pages/Note.md"],"files":["pages/Note.md"]}}"""
            }
        }, commit = { _, _, _ -> commits++; "commit" })
        val forced = maintenance.maintain(force = true)
        maintenance.maintain()
        assertTrue(forced.pending)
        assertFalse(maintenance.renderingPending)
        assertEquals(0, commits)
        assertEquals("commit", maintenance.maintain(force = true).commitId)
        assertEquals(1, commits)
    }
}
