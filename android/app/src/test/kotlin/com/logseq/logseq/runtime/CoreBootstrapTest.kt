package com.logseq.logseq.runtime

import java.nio.file.Files
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CoreBootstrapTest {
    @Test fun cachedEncryptedGraphOpensOnlyWhenTheCoreHasUnlockedIt(): Unit = runBlocking {
        for (unlocked in listOf(false, true)) {
            val directory = Files.createTempDirectory("encrypted-bootstrap").toFile()
            val requests = mutableListOf<JSONObject>()
            try {
                val result = CoreBootstrap({ raw ->
                    val request = JSONObject(raw)
                    requests.add(request)
                    val response = if (request.getString("method") == "open") {
                        JSONObject("""{"graphs":[{"id":"encrypted","name":"Encrypted","isEncrypted":true}]}""")
                    } else JSONObject().put("isGraphUnlocked", unlocked)
                    JSONObject().put("ok", true).put("result", response).toString()
                }).restore(CoreStartupState("${directory.path}/catalog.sqlite", "${directory.path}/graphs",
                    "http://127.0.0.1", "encrypted", listOf("encrypted"), "test-token"))
                val opens = requests.filter { it.getJSONObject("params").optString("action") == "openGraph" }
                assertEquals(if (unlocked) 1 else 0, opens.size)
                assertEquals(unlocked, result.graphResponse != null)
                if (unlocked) assertTrue(JSONObject(opens.single().getJSONObject("params").getString("payload")).getBoolean("isEncrypted"))
            } finally { directory.deleteRecursively() }
        }
    }

    @Test fun untrackedLocalGraphTriggersCatalogRecoveryAndOpensWithoutToken(): Unit = runBlocking {
        val directory = Files.createTempDirectory("local-recover-bootstrap").toFile()
        val actions = mutableListOf<String>()
        try {
            val result = CoreBootstrap({ raw ->
                val request = JSONObject(raw)
                val method = request.getString("method")
                val action = request.getJSONObject("params").optString("action")
                actions += if (method == "open") "open" else action
                val response = when {
                    method == "open" -> JSONObject("""{"revision":7,"graphs":[]}""")
                    action == "recoverLocalGraphs" ->
                        JSONObject("""{"isGraphCatalogPatch":true,"graphs":[{"id":"local-1","name":"Recovered","isEncrypted":false,"origin":"local"}]}""")
                    action == "configure" -> JSONObject("""{"isGraphUnlocked":true}""")
                    action == "openGraph" -> JSONObject("""{"selectedGraphId":"local-1","selectedGraphOrigin":"local"}""")
                    else -> error("unexpected action: $action")
                }
                JSONObject().put("ok", true).put("result", response).toString()
            }).restore(CoreStartupState(
                "${directory.path}/logseq.sqlite", "${directory.path}/graphs",
                "https://api.logseq.io", "local-1", listOf("local-1"), accessToken = "",
            ))
            assertEquals(listOf("open", "recoverLocalGraphs", "configure", "openGraph"), actions)
            assertNotNull(result.graphResponse)
            assertTrue("full open response is preserved", result.catalogResponse.contains("\"revision\":7"))
            assertNotNull(result.catalogRecoveryResponse)
            assertTrue(result.catalogRecoveryResponse!!.contains("Recovered"))
        } finally { directory.deleteRecursively() }
    }

    @Test fun alreadyCheckedRemoteGraphDoesNotTriggerRecoveryAgain(): Unit = runBlocking {
        val directory = Files.createTempDirectory("checked-remote-bootstrap").toFile()
        val actions = mutableListOf<String>()
        try {
            val result = CoreBootstrap({ raw ->
                val request = JSONObject(raw)
                val method = request.getString("method")
                val action = request.getJSONObject("params").optString("action")
                actions += if (method == "open") "open" else action
                val response = when {
                    method == "open" ->
                        JSONObject("""{"graphs":[],"recoveryCheckedGraphIds":["remote-1"]}""")
                    action == "configure" -> JSONObject("""{"isGraphUnlocked":false}""")
                    else -> error("unexpected action: $action")
                }
                JSONObject().put("ok", true).put("result", response).toString()
            }).restore(CoreStartupState(
                "${directory.path}/logseq.sqlite", "${directory.path}/graphs",
                "https://api.logseq.io", "", listOf("remote-1"), accessToken = "",
            ))
            assertEquals(listOf("open", "configure"), actions)
            assertNull(result.catalogRecoveryResponse)
            assertNull(result.graphResponse)
        } finally { directory.deleteRecursively() }
    }
}
