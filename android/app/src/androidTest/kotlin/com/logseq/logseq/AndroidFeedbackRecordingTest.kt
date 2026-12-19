package com.logseq.logseq

import android.content.ContextWrapper
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.background
import androidx.compose.material3.LocalContentColor
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import android.os.Bundle
import org.junit.runners.Parameterized
import androidx.test.platform.app.InstrumentationRegistry
import com.logseq.logseq.runtime.*
import com.logseq.logseq.ui.LogseqTheme
import com.logseq.logseq.ui.logseqContentHostInsets
import com.logseq.logseq.ui.extensions.logseqExtensionRegistry
import dev.lui.LuiBackend
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import android.view.WindowManager
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage

/** Real core and renderer scenarios, with deterministic offline graph and camera input. */
@RunWith(Parameterized::class)
class AndroidFeedbackRecordingTest(private val scenario: String) {
    companion object {
        @JvmStatic @Parameterized.Parameters(name = "{0}")
        fun scenarios(): List<Array<String>> {
            val args = InstrumentationRegistry.getArguments()
            return (args.getString("feedbackScenarios") ?: args.getString("feedbackScenario") ?: "navigation")
                .split(',').map { arrayOf(it) }
        }
    }
    @get:Rule val ui = createComposeRule()
    private lateinit var bridge: LogseqNativeBridge
    private lateinit var filter: LuiPatchFilter
    private lateinit var loader: AndroidGraphAssetLoader
    private var selectedSnapshot = ""
    private var notificationFixture: JSONArray? = null
    private val pushTestContext by lazy {
        object : ContextWrapper(context) {
            override fun getSharedPreferences(name: String, mode: Int) = super.getSharedPreferences("$name.feedback", mode)
        }
    }
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val args get() = InstrumentationRegistry.getArguments()
    private val verify get() = args.getString("feedbackPhase") != "before"
    private val context get() = instrumentation.targetContext
    private lateinit var graph: File
    private var step = 0
    private fun uuid(n: Int) = "f0000000-0000-4000-8000-" + n.toString().padStart(12, '0')
    private fun request(action: String?, payload: String? = null, path: String? = null): String = runBlocking {
        bridge.callCore(JSONObject().put("apiVersion", 1).put("method", if (action == null) "open" else "dispatch")
            .put("params", JSONObject().apply { action?.let { put("action", it) }; payload?.let { put("payload", it) }; path?.let { put("path", it) } }).toString())
    }
    private fun apply(response: String) = ui.runOnIdle {
        val projected = notificationFixture?.let { inbox ->
            val envelope = JSONObject(response)
            val collaboration = envelope.optJSONObject("result")?.optJSONObject("collaboration")
            if (collaboration == null) response else {
                collaboration.put("inbox", inbox)
                envelope.toString()
            }
        } ?: response
        bridge.applySnapshot(projected).takeIf { it.isNotEmpty() }?.let(filter::applyJson)
    }
    private fun host(kind: String, payload: String) = ui.runOnIdle {
        bridge.applyHostUpdate(kind, payload).takeIf { it.isNotEmpty() }?.let(filter::applyJson)
    }
    private fun drain() {
        repeat(80) {
            var raw = ""
            ui.runOnIdle { raw = bridge.takeEffect() }
            val envelope = runCatching { JSONObject(raw) }.getOrNull() ?: return
            val effect = envelope.optJSONObject("effect") ?: return
            envelope.optString("patch").takeIf { it.isNotEmpty() }?.let { patch -> ui.runOnIdle { filter.applyJson(patch) } }
            val kind = effect.optString("kind")
            var message = ""
            if (kind == "push-preference" && scenario == "notification-settings") {
                val value = DiscussionPushPreferences.decode(effect.getString("text"))
                runBlocking { AndroidDiscussionPush(pushTestContext).setPreferences(value, "", null) }
            } else if (kind !in setOf("refresh-graphs", "persist-ui-session", "persist-composer-draft", "save-settings", "present-attachment", "sync-pending", "report-error")) {
                val response = request("executeEffect", effect.toString())
                if (kind == "maintain-search-index") message = response else apply(response)
            }
            ui.runOnIdle { bridge.resolveEffect(effect.getLong("id"), true, message).takeIf { it.isNotEmpty() }?.let(filter::applyJson) }
        }
        error("The native effect queue did not drain")
    }
    private fun pause() {
        drain(); captureFrame()
    }
    private fun waitForSearchResult(uuid: String) {
        ui.waitUntil(10_000) {
            drain()
            ui.onAllNodesWithTag("search.result.$uuid").fetchSemanticsNodes().isNotEmpty()
        }
    }
    private fun pauseWithoutDrain() = captureFrame()
    private fun captureFrame() {
        ui.waitForIdle(); Thread.sleep(1800)
        step++
        instrumentation.uiAutomation.takeScreenshot()?.let { bitmap ->
            File(context.getExternalFilesDir(null), "feedback-$scenario-$step.png").outputStream().use {
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
            }; bitmap.recycle()
        }
    }

    private fun dispatchFixtureEvent(event: dev.lui.LuiEvent, native: LogseqNativeBridge) {
        if (event is dev.lui.LuiEvent.Press) NativeEditorInput.flush()
        dispatchLuiEvent(event, native)
    }
    private fun ignoreAdjustResize() = instrumentation.runOnMainSync {
        ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED)
            .first().window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
    }
    private fun mount(page: Int, dark: Boolean = false, darkTheme: String? = null) {
        val directory = File(context.cacheDir, "feedback-recording").apply { deleteRecursively(); mkdirs() }
        graph = File(directory, "graphs/feedback").apply { mkdirs() }
        if (scenario == "notifications") notificationFixture = recentNotifications(directory)
        for (name in listOf("graph.sqlite", "sync.checkpoint")) {
            instrumentation.context.assets.open("feedback/$name").use { input -> File(graph, name).outputStream().use(input::copyTo) }
        }
        val backend = LuiBackend(onEvent = { dispatchFixtureEvent(it, bridge) }, extensions = logseqExtensionRegistry(
            loadImage = { uuid, type -> loader.load(uuid, type) },
            resolveAssetPath = { path -> if (path.isEmpty() || File(path).isAbsolute) path else File(graph, path).path }), icons = logseqIconResolver)
        filter = LuiPatchFilter(backend)
        bridge = LogseqNativeBridge(onPatch = { if (it.isNotEmpty()) filter.applyJson(it) })
        loader = AndroidGraphAssetLoader(File(context.cacheDir, "feedback-downloads"), bridge::callCore)
        request(null, path = File(directory, "logseq.sqlite").path)
        val actor = JSONObject().put("sub", uuid(31)).put("cognito:username", "Taylor")
        val flags = android.util.Base64.URL_SAFE or android.util.Base64.NO_WRAP or android.util.Base64.NO_PADDING
        val token = if (scenario in setOf("comments", "reactions", "notifications", "graph-profile")) {
            "offline." + android.util.Base64.encodeToString(actor.toString().toByteArray(), flags) + ".fixture"
        } else ""
        request("configure", JSONObject().put("graphId", "feedback")
            .put("baseUrl", "http://127.0.0.1:1").put("token", token).toString())
        if (scenario == "graph-profile") {
            val catalog = """{"graphs":[{"graph-id":"feedback","graph-name":"Shared","graph-e2ee?":false,"graph-ready-for-use?":true}]}"""
            val response = request("completeGraphCatalog", JSONObject().put("body", catalog)
                .put("baseUrl", "http://127.0.0.1:1").put("token", token).put("status", 200).toString())
            check(JSONObject(response).getBoolean("ok")) { response }
        }
        val opened = request("openGraph", JSONObject().put("graphId", "feedback").put("activePath", File(graph, "graph.sqlite").path)
            .put("checkpointPath", File(graph, "sync.checkpoint").path).put("isEncrypted", false).toString())
        check(JSONObject(opened).optBoolean("ok")) { opened }
        val selected = request("selectPage", uuid(page))
        selectedSnapshot = selected
        val root = bridge.initialize(authenticationCode = 3)
        apply(opened); apply(selected)
        host("local-graph-ids", """["feedback"]""")
        host("graph-loading", "false")
        if (dark) host("settings", """{"appearance":"dark","darkTheme":"${darkTheme ?: "black"}","language":"system","systemLanguage":"en-US","spellCheck":true,"autoCorrection":true,"sidebarTabs":[],"baseURL":"http://127.0.0.1:1","version":"QA","revision":"feedback"}""")
        ui.setContent { MaterialExpressiveTheme(colorScheme = LogseqTheme.colorScheme(dark, darkTheme ?: "solarized"), typography = LogseqTheme.typography) {
            CompositionLocalProvider(dev.lui.LocalLuiThemeDark provides dark,
                LocalContentColor provides androidx.compose.material3.MaterialTheme.colorScheme.onBackground,
                dev.lui.LocalLuiSemanticColors provides LogseqTheme.semanticColors(androidx.compose.material3.MaterialTheme.colorScheme)) {
                Box(Modifier.fillMaxSize().background(androidx.compose.material3.MaterialTheme.colorScheme.background)
                    .logseqContentHostInsets()) { backend.Content(root) }
            }
        } }
        pause()
    }
    private fun recentNotifications(directory: File): JSONArray {
        val now = System.currentTimeMillis()
        val day = 24 * 60 * 60 * 1000L
        val inbox = JSONArray(instrumentation.context.assets.open("feedback/notifications.json")
            .bufferedReader().use { it.readText() })
        val path = File(directory, "release-diagram.png")
        val diagram = Bitmap.createBitmap(320, 100, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(diagram)
        canvas.drawColor(android.graphics.Color.rgb(24, 87, 105))
        val paint = Paint().apply { color = android.graphics.Color.rgb(155, 211, 212); textSize = 28f }
        canvas.drawText("Release diagram", 24f, 60f, paint)
        path.outputStream().use { diagram.compress(Bitmap.CompressFormat.PNG, 100, it) }
        diagram.recycle()
        for (index in 0 until inbox.length()) {
            val item = inbox.getJSONObject(index)
            item.put("createdAt", now - item.getInt("ageDays") * day)
            item.optJSONObject("preview")?.takeIf { it.optBoolean("isAsset") }?.put("localPath", path.path)
        }
        repeat(40) { index ->
            inbox.put(JSONObject().put("id", "feed-follow-up-$index").put("target", uuid(17))
                .put("actor", "Robin").put("kind", "reaction").put("emoji", "thumbsup")
                .put("title", "Checklist follow-up $index").put("createdAt", now - 8 * day - index))
        }
        return inbox
    }
    private fun mountProjection(projection: JSONObject, authenticationCode: Int = 3) {
        lateinit var native: LogseqNativeBridge
        val backend = LuiBackend(onEvent = { dispatchFixtureEvent(it, native) },
            extensions = logseqExtensionRegistry { it }, icons = logseqIconResolver)
        filter = LuiPatchFilter(backend)
        native = LogseqNativeBridge(onPatch = { if (it.isNotEmpty()) filter.applyJson(it) })
        bridge = native
        val root = native.initialize(authenticationCode = authenticationCode)
        val result = JSONObject().put("graphName", "Recording graph")
            .put("selectedGraphId", "recording").put("isGraphUnlocked", true)
            .put("syncConnected", false).put("selectedPage", JSONObject.NULL)
            .put("nodeRoutes", JSONArray()).put("outlinerRows", JSONArray())
        projection.keys().forEach { result.put(it, projection.get(it)) }
        native.applySnapshot(JSONObject().put("ok", true).put("result", result).toString())
            .takeIf { it.isNotEmpty() }?.let(filter::applyJson)
        ui.setContent { MaterialExpressiveTheme(colorScheme = LogseqTheme.lightScheme, typography = LogseqTheme.typography) {
            Box(Modifier.fillMaxSize().background(androidx.compose.material3.MaterialTheme.colorScheme.background)
                .logseqContentHostInsets()) { backend.Content(root) }
        } }
        pause()
    }
    @After fun close() { if (::bridge.isInitialized) ui.runOnIdle { bridge.close() } }
    @Test fun recordFeedbackScenario() {
        instrumentation.sendStatus(2, Bundle().apply { putString("feedback-start", scenario) })
        var succeeded = false
        try {
            recordCase()
            succeeded = true
        } finally {
            instrumentation.sendStatus(2, Bundle().apply {
                putString("feedback-end", scenario)
                putString("feedback-success", succeeded.toString())
            })
        }
    }
    private fun recordCase() {
        when (scenario) {
            "login-progress" -> {
                mountProjection(JSONObject().put("selectedGraphId", JSONObject.NULL), authenticationCode = 1)
                ui.onNodeWithTag("button.sign-in").performClick()
                ui.onNodeWithTag("field.auth.email").performTextInput("tester@example.com")
                ui.onNodeWithTag("field.auth.password").performTextInput("fixture-password")
                instrumentation.runOnMainSync {
                    val activity = ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).first()
                    androidx.core.view.WindowCompat.getInsetsController(activity.window, activity.window.decorView)
                        .hide(androidx.core.view.WindowInsetsCompat.Type.ime())
                }
                ui.onNodeWithTag("button.auth.submit").performClick()
                pauseWithoutDrain()
                ui.onNodeWithTag("auth.loading", useUnmergedTree = true).assertIsDisplayed()
                if (verify) ui.onNodeWithTag("sign-in.loading", useUnmergedTree = true).assertDoesNotExist()
            }
            "search-empty-alignment" -> {
                mount(1, dark = true)
                ui.onNodeWithTag("button.search").performClick()
                pause()
                val screen = ui.onNodeWithTag("native-search-presentation", useUnmergedTree = true)
                    .getUnclippedBoundsInRoot()
                val icon = ui.onNodeWithTag("search.empty.icon", useUnmergedTree = true)
                    .assertIsDisplayed().getUnclippedBoundsInRoot()
                if (verify) assertEquals("Center the empty state across the search viewport",
                    (screen.left + screen.right).value / 2, (icon.left + icon.right).value / 2, 1f)
            }
            "confirmation-spacing" -> {
                mount(1, dark = true)
                fun checkDialog(title: String, dialogTag: String, actionTag: String) {
                    pause()
                    ui.onNodeWithText(title).assertIsDisplayed()
                    val dialog = ui.onNodeWithTag(dialogTag, useUnmergedTree = true)
                        .assertIsDisplayed().getUnclippedBoundsInRoot()
                    val action = ui.onNodeWithTag(actionTag, useUnmergedTree = true)
                        .assertIsDisplayed().getUnclippedBoundsInRoot()
                    if (verify) assertTrue("Use standard alert padding below the buttons",
                        dialog.bottom - action.bottom <= 32.dp)
                }
                ui.onNodeWithTag("button.overflow-menu").performClick()
                ui.onNodeWithTag("button.page.delete").performClick()
                checkDialog("Delete page?", "dialog.page-delete", "button.page-delete.confirm")
                ui.onNodeWithTag("button.page-delete.cancel").performClick()
                ui.onNodeWithTag("button.outliner.zoom.${uuid(11)}.Journal content").performClick()
                pause()
                ui.onNodeWithTag("button.overflow-menu").performClick()
                ui.onNodeWithTag("button.block.delete").performClick()
                checkDialog("Delete block?", "dialog.page-delete", "button.page-delete.confirm")
                ui.onNodeWithTag("button.page-delete.cancel").performClick()
                ui.onNodeWithTag("button.navigation.back").performClick()
                drain()
                ui.onNodeWithTag("button.sidebar").performClick()
                ui.onNodeWithTag("button.sidebar.settings").performClick()
                ui.onNodeWithTag("button.sign-out").performScrollTo().performClick()
                checkDialog("Sign out?", "dialog.sign-out", "button.sign-out.confirm")
                ui.onNodeWithTag("button.sign-out.cancel").performClick()
            }
            "recent-navigation" -> {
                mount(1, dark = true)
                val sidebar = request("loadSidebar")
                val before = JSONObject(sidebar).getJSONObject("result").getJSONArray("recentPages")
                apply(sidebar)
                ui.onNodeWithTag("button.search").performClick()
                ui.onNodeWithTag("field.search").performTextInput("Formula")
                val hits = JSONObject(request("searchNodes", "Formula")).getJSONObject("result").getJSONArray("searchResults")
                val page = (0 until hits.length()).map(hits::getJSONObject).single { it.getBoolean("isPage") }
                val target = page.getString("uuid")
                waitForSearchResult(target)
                pause()
                ui.onNodeWithTag("search.result.$target").performClick()
                pause()
                ui.onNodeWithTag("button.search.close").performClick()
                ui.onNodeWithTag("button.sidebar").performClick()
                pause()
                if (verify) {
                    val result = JSONObject(request("loadSidebar")).getJSONObject("result")
                    assertTrue((0 until before.length()).any { before.getJSONObject(it).getString("uuid") == target })
                    assertEquals(before.toString(), result.getJSONArray("recentPages").toString())
                    ui.onNodeWithTag("link.sidebar.page.$target").assertIsDisplayed()
                }
            }
            "liquid-chrome" -> {
                mount(1, dark = true, darkTheme = "black")
                ui.onNodeWithTag("button.search").assertIsDisplayed()
                ui.onNodeWithTag("button.overflow-menu").assertIsDisplayed()
                ui.onNodeWithTag("tab.bottom.tasks").performClick()
                pause()
            }
            "slash-template" -> {
                mount(1)
                ignoreAdjustResize()
                apply(request("outlinerEvent", JSONObject().put("type", "tapBlock").put("uuid", uuid(11)).toString()))
                drain()
                val changed = request("outlinerEvent", JSONObject().put("type", "textChanged")
                    .put("title", "/").put("caretUTF16Offset", 1).toString())
                apply(changed)
                pause()
                val options = JSONObject(changed).getJSONObject("result").getJSONArray("outlinerAutocompleteCandidates")
                val index = (0 until options.length()).single { options.getJSONObject(it).getString("label") == "Template" }
                apply(request("outlinerEvent", JSONObject().put("type", "chooseAutocomplete")
                    .put("value", options.getJSONObject(index).getString("value")).toString()))
                apply(request("refresh"))
                ui.waitUntil(10_000) {
                    drain()
                    runCatching { ui.onNodeWithTag("sheet.outliner.autocomplete").assertExists() }.isSuccess
                }
                pause()
            }
            "cursor-dark" -> {
                mount(1, dark = true)
                apply(request("outlinerEvent", JSONObject().put("type", "tapBlock").put("uuid", uuid(11)).toString()))
                drain()
                ui.onNodeWithTag("field.outliner.block." + uuid(11)).performTextReplacement("Find the blinking cursor")
                pause()
            }
            "deadline-calendar" -> {
                ignoreAdjustResize()
                val block = JSONObject().put("uuid", uuid(11)).put("title", "TODO Pick a deadline")
                    .put("markup", JSONArray().put(JSONObject().put("type", "text").put("text", "TODO Pick a deadline")))
                val state = JSONObject().put("editing", JSONObject().put("uuid", uuid(11))
                    .put("title", "TODO Pick a deadline").put("caretUTF16Offset", 20))
                    .put("selectedBlockIds", JSONArray()).put("collapsedBlockIds", JSONArray())
                    .put("zoomedBlockIds", JSONArray()).put("autocomplete", JSONObject()
                        .put("kind", "deadline").put("query", ""))
                mountProjection(JSONObject().put("outlinerRows", JSONArray().put(JSONObject()
                    .put("depth", 0).put("block", block))).put("outlinerState", state))
                ui.onNodeWithTag("sheet.outliner.autocomplete").assertExists()
                pause()
            }
            "link-only-edit" -> {
                mount(1)
                ui.onAllNodesWithText("[[Formula]]").onFirst().performTouchInput { longClick() }
                pause()
            }
            "journal-references" -> {
                if (verify) {
                    mount(1)
                    pause()
                } else {
                    mount(2)
                    ui.onNodeWithTag("button.sidebar").performClick()
                    ui.onNodeWithTag("link.sidebar.home").performClick()
                    pause()
                }
            }
            "flashcard-categories" -> {
                val cardClass = JSONObject().put("uuid", "00000002-1358-2811-0900-000000000000").put("title", "Card")
                val sailing = JSONObject().put("uuid", uuid(60)).put("title", "Sailing")
                val card = JSONObject().put("block", JSONObject().put("uuid", uuid(61))
                    .put("title", "What makes a good tack?")
                    .put("references", JSONArray().put(cardClass).put(sailing)))
                    .put("children", JSONArray()).put("due", 1).put("repetitions", 0)
                    .put("lapses", 0).put("state", "new")
                mountProjection(JSONObject().put("flashcards", JSONArray().put(card))
                    .put("flashcardDecks", JSONObject().put("totalCards", 1).put("completed", false)))
                ui.onNodeWithTag("button.sidebar").performClick()
                ui.onNodeWithTag("link.sidebar.flashcards").performClick()
                pauseWithoutDrain()
            }
            "image-performance" -> {
                mount(3)
                val file = File(context.cacheDir, "large-feedback-image.png")
                val bitmap = Bitmap.createBitmap(5000, 5000, Bitmap.Config.ARGB_8888)
                Canvas(bitmap).apply {
                    drawColor(android.graphics.Color.rgb(25, 95, 145))
                    drawText("Large image preview", 280f, 2550f, Paint().apply {
                        color = android.graphics.Color.WHITE; textSize = 180f
                    })
                }
                file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                bitmap.recycle()
                val response = request("addAsset", JSONObject().put("uuid", uuid(62))
                    .put("title", "Large image preview.png").put("assetType", "png")
                    .put("assetSize", file.length()).put("assetChecksum", "large-feedback-image")
                    .put("localPath", file.path).put("targetBlockId", uuid(13)).toString())
                apply(response)
                pause()
                apply(request("selectPage", uuid(1)))
                pause()
                apply(request("selectPage", uuid(3)))
                pause()
            }
            "responsiveness" -> {
                mount(1)
                request("configure", JSONObject().put("graphId", "").put("baseUrl", args.getString("feedbackCatalogUrl"))
                    .put("token", "feedback-test-token").toString())
                var workerError: Throwable? = null
                val worker = kotlin.concurrent.thread {
                    try {
                        if (verify) runBlocking { GraphCatalogClient(bridge::callCore).refresh() }
                        else request("refreshGraphCatalog")
                    } catch (error: Throwable) { workerError = error }
                }
                Thread.sleep(300)
                val started = android.os.SystemClock.elapsedRealtime()
                ui.onNodeWithTag("button.sidebar").performClick()
                drain()
                ui.waitUntil(10000) { drain(); runCatching { ui.onNodeWithTag("button.sidebar.settings").assertIsDisplayed() }.isSuccess }
                ui.onNodeWithTag("button.sidebar.settings").performClick()
                drain()
                ui.waitUntil(10000) { drain(); runCatching { ui.onNodeWithTag("button.connection.apply").assertIsDisplayed() }.isSuccess }
                val elapsed = android.os.SystemClock.elapsedRealtime() - started
                val requestStillPending = worker.isAlive
                println("SETTINGS_OPEN_MS=$elapsed")
                instrumentation.sendStatus(2, Bundle().apply {
                    putString("settings-open-ms", elapsed.toString())
                    putString("request-pending-when-settings-open", requestStillPending.toString())
                })
                pause(); worker.join(10000)
                workerError?.let { throw AssertionError("Catalog refresh failed", it) }
                if (verify) assertTrue("Settings must open before the delayed HTTP request completes ($elapsed ms)", requestStillPending)
            }
            "navigation" -> {
                mount(1); host("open-node", JSONObject.quote(uuid(1))); pause()
                ui.onAllNodesWithTag("outliner-block-content-" + uuid(21)).onLast().performTouchInput { click(Offset(20f, center.y)) }; pause()
                if (verify) {
                    val titleBounds = ui.onAllNodesWithTag("title.node").onLast().getUnclippedBoundsInRoot()
                    assertTrue("Hidden pages must not leave a blank area above the current page", titleBounds.top < 160.dp)
                    val oldRows = ui.onAllNodesWithText("Journal content")
                    oldRows.fetchSemanticsNodes().indices.forEach { oldRows[it].assertIsNotDisplayed() }
                }
                ui.onAllNodesWithTag("button.navigation.back").onLast().performClick(); pause()
                if (verify) {
                    val journalRows = ui.onAllNodesWithText("Journal content")
                    assertTrue("Returning reveals the journal page", journalRows.fetchSemanticsNodes().indices.any {
                        runCatching { journalRows[it].assertIsDisplayed() }.isSuccess
                    })
                }
            }
            "attachment-refresh", "image-parent", "image-retry" -> {
                mount(3)
                ui.onNodeWithTag("outliner-block-content-" + uuid(13)).performClick(); pause()
                ui.onNodeWithTag("button.outliner.editor.more").performClick()
                val attachmentButton = ui.onNodeWithTag(if (scenario == "image-parent") "button.outliner.editor.attachment" else "button.outliner.editor.camera")
                attachmentButton.performClick(); pause()
                val file = File(context.cacheDir, "captured.png")
                val bitmap = Bitmap.createBitmap(640, 360, Bitmap.Config.ARGB_8888)
                Canvas(bitmap).apply { drawColor(android.graphics.Color.rgb(40, 130, 100)); drawText("Captured photo", 55f, 190f,
                    Paint().apply { color = android.graphics.Color.WHITE; textSize = 55f }) }
                file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }; bitmap.recycle()
                val response = request("addAsset", JSONObject().put("uuid", uuid(30)).put("title", "Captured photo.png").put("assetType", "png")
                    .put("assetSize", file.length()).put("assetChecksum", "feedback-photo").put("localPath", file.path).put("targetBlockId", uuid(13)).toString())
                apply(response); pause()
                if (verify) {
                    assertTrue(response, JSONObject(response).optBoolean("ok"))
                    ui.onNodeWithTag("field.outliner.block." + uuid(13)).assertDoesNotExist()
                    ui.onNodeWithTag("asset.preview.image").assertIsDisplayed()
                    val rows = JSONObject(response).getJSONObject("result").getJSONArray("outlinerRows")
                    assertEquals("An empty image target is replaced, without a blank parent", 1, rows.length())
                    val block = rows.getJSONObject(0).getJSONObject("block")
                    assertTrue(block.getBoolean("isAsset"))
                    assertTrue("Offline preview uses the imported local file", File(block.getString("localPath")).isFile)
                    val preview = JSONObject(request("prepareAssetDownload", JSONObject().put("uuid", block.getString("uuid")).put("assetType", "png").toString())).getJSONObject("result")
                    assertEquals(block.getString("localPath"), preview.getString("localPath"))
                    assertFalse("A local import must not request a remote download", preview.has("request"))
                }
            }
            "numbered-lists" -> {
                mount(3)
                ui.onNodeWithTag("outliner-block-content-" + uuid(13)).performClick()
                pause()
                fun editingId(): String = JSONObject(request("refresh")).getJSONObject("result")
                    .getJSONObject("outlinerState").getJSONObject("editing").getString("uuid")
                fun editor(id: String) = ui.onNodeWithTag("field.outliner.block.$id", useUnmergedTree = true)
                val source = editor(uuid(13))
                source.performTextInput("Release checklist")
                ui.mainClock.autoAdvance = false
                try {
                    source.performKeyInput { pressKey(Key.Enter) }
                    source.performTextInput("1. Draft release notes")
                } finally {
                    ui.mainClock.autoAdvance = true
                }
                pause()
                val firstId = editingId()
                val first = editor(firstId).assertIsFocused()
                // Return commits any word the IME is still composing, including batched input.
                first.performKeyInput { pressKey(Key.Enter) }
                pause()
                ui.onNodeWithTag("outliner.number.$firstId", useUnmergedTree = true).assertTextEquals("1.")
                val secondId = editingId()
                editor(secondId).assertIsFocused().performTextInput("Publish the build")
                pause()
                ui.onNodeWithTag("button.outliner.editor.hideKeyboard").performClick()
                pause()
                val response = request("selectPage", uuid(3))
                apply(response)
                pause()
                ui.onNodeWithText("Draft release notes").assertIsDisplayed()
                ui.onNodeWithText("Publish the build").assertIsDisplayed()
                ui.onNodeWithTag("outliner.number.$firstId", useUnmergedTree = true).assertTextEquals("1.")
                ui.onNodeWithTag("outliner.number.$secondId", useUnmergedTree = true).assertTextEquals("2.")
            }
            "special-block", "android-controls" -> {
                mount(2); ui.onNodeWithText("print(42)").performTouchInput { click() }; pause()
                if (verify) ui.onNodeWithTag("button.outliner.placeholder." + uuid(2)).assertIsDisplayed()
            }
            "code-language" -> {
                mount(2)
                if (verify) {
                    ui.onNodeWithTag("button.outliner.code-language." + uuid(12)).performClick(); pause()
                    ui.onNodeWithTag("button.outliner.code-language.option.python").performClick(); pause()
                }
            }
            "calculator-live", "calculator-toolbar" -> {
                mount(2)
                val configured = request("nodeProperty", JSONObject().put("action", "setCodeLanguage")
                    .put("blockUuid", uuid(12)).put("value", "calc").toString())
                assertTrue(configured, JSONObject(configured).optBoolean("ok"))
                apply(configured)
                pause()
                val content = ui.onNodeWithTag("outliner.code.content." + uuid(12), useUnmergedTree = true)
                content.assertExists(ui.onRoot(useUnmergedTree = true).printToString())
                content.assertIsDisplayed().performClick()
                pause()
                val editor = ui.onNodeWithTag("field.outliner.block." + uuid(12), useUnmergedTree = true)
                editor.assertExists(ui.onRoot(useUnmergedTree = true).printToString())
                val results = ui.onNodeWithTag("outliner.calculator.results." + uuid(12), useUnmergedTree = true)
                editor.performTextReplacement("6*7\nlast*3")
                ui.waitUntil(10_000) {
                    drain()
                    runCatching { results.assertTextEquals("42\n126") }.isSuccess
                }
                val inputBounds = editor.getUnclippedBoundsInRoot()
                val outputBounds = results.getUnclippedBoundsInRoot()
                assertTrue("Calculator results occupy the right column", outputBounds.left >= inputBounds.right)
                editor.performKeyInput { pressKey(Key.Enter) }
                editor.assertTextEquals("6*7\nlast*3\n")
                drain()
                val beforeCount = JSONObject(configured).getJSONObject("result").getJSONArray("outlinerRows").length()
                assertEquals("Enter stays inside Calculator", beforeCount,
                    JSONObject(request("refresh")).getJSONObject("result").getJSONArray("outlinerRows").length())
                if (scenario == "calculator-toolbar") {
                    ui.mainClock.autoAdvance = false
                    try {
                        editor.performTextInput("pending🙂")
                        ui.onNodeWithTag("button.outliner.editor.newBlock").performClick()
                        drain()
                    } finally {
                        ui.mainClock.autoAdvance = true
                    }
                } else {
                    editor.performKeyInput { keyDown(Key.ShiftLeft); pressKey(Key.Enter); keyUp(Key.ShiftLeft) }
                }
                ui.waitUntil(10_000) {
                    drain()
                    runCatching { editor.assertDoesNotExist() }.isSuccess
                }
                val after = JSONObject(request("refresh")).getJSONObject("result").getJSONArray("outlinerRows")
                assertEquals("Shift+Enter creates exactly one new block", beforeCount + 1, after.length())
                if (scenario == "calculator-toolbar") {
                    val source = (0 until after.length()).map { after.getJSONObject(it).getJSONObject("block") }
                        .single { it.getString("uuid") == uuid(12) }
                    assertEquals("The toolbar preserves typing that has not reached the debounced core update",
                        "6*7\nlast*3\npending🙂", source.getString("title"))
                }
                content.performTouchInput { longClick() }
                ui.waitUntil(10_000) {
                    drain()
                    runCatching { ui.onNodeWithTag("button.outliner.selection.copy").assertIsDisplayed() }.isSuccess
                }
                pause()
            }
            "add-property", "block-deadline", "block-scheduled", "add-fourth" -> {
                mount(1)
                val block = uuid(11)
                ui.onNodeWithTag("button.outliner.properties.$block").assertDoesNotExist()
                if (scenario == "add-fourth") {
                    for (label in listOf("A", "B", "C")) {
                        val result = request("nodeProperty", JSONObject().put("blockUuid", block)
                            .put("action", "create").put("title", "Field $label").toString())
                        check(JSONObject(result).getBoolean("ok")) { "$label: " + result.take(300) }
                        apply(result)
                    }
                }
                ui.onNodeWithTag("button.outliner.zoom.$block.Journal content").performClick()
                pause()
                ui.onNodeWithTag("button.overflow-menu").performClick()
                ui.onNodeWithTag("property.add.$block").performClick()
                pause()
                val field = if (scenario.startsWith("block-")) scenario.removePrefix("block-") else "description"
                val attr = "logseq.property/$field"
                ui.onNodeWithTag("property.add.option.$block.$attr").performScrollTo().performClick()
                pause()
                if (field != "description") {
                    ui.onNodeWithTag("task-dates.input").performTextInput("January 1, 2030")
                    ui.onNodeWithTag("task-dates.submit").performClick()
                    pause()
                    val properties = JSONObject(request("nodeProperties", block)).getJSONObject("result")
                        .getJSONObject("nodeProperties").getJSONArray("properties")
                    val rows = (0 until properties.length()).map(properties::getJSONObject)
                    val refreshed = JSONObject(request("refresh")).getJSONObject("result").getJSONArray("outlinerRows")
                    val saved = (0 until refreshed.length()).map { refreshed.getJSONObject(it).getJSONObject("block") }
                        .single { it.getString("uuid") == block }
                    assertTrue("Saving $field must apply the Task tag", saved.getBoolean("isTask"))
                    assertTrue("No $field", rows.single { it.getString("attr") == attr }.optString("editorValue").isNotBlank())
                }
                if (field == "description") ui.onNodeWithTag("property.value.$block.$attr").assertIsDisplayed()
                else ui.onNodeWithTag("property.inline.$block.$attr").assertIsDisplayed()
                if (scenario == "block-deadline") {
                    ui.onNodeWithTag("properties.expand.$block").performClick()
                    val scheduled = ui.onNodeWithTag("property.inline.$block.logseq.property/scheduled")
                    scheduled.assertDoesNotExist()
                    ui.onNode(hasTestTag("property.value.$block.$attr") and
                        hasAnyAncestor(hasTestTag("property.inline.$block.$attr"))).performClick()
                    pause()
                    ui.onNodeWithTag("task-dates.input").performTextReplacement("January 2, 2030")
                    ui.onNodeWithTag("task-dates.submit").performClick()
                    pause()
                    scheduled.assertDoesNotExist()
                }
                if (scenario == "add-property") {
                    ui.onNodeWithTag("button.navigation.back").performClick()
                    pause()
                    ui.onNodeWithTag("button.outliner.properties.$block").assertIsDisplayed().performClick()
                    pause()
                    ui.onNodeWithTag("property.value.$block.$attr").assertIsDisplayed()
                }
            }
            "graph-profile" -> {
                mount(1)
                val target = JSONObject().put("graphId", "feedback")
                fun read() = JSONObject(request("graphProfile", target.toString())).getJSONObject("result")
                fun save(actor: String, name: String, hide: Boolean) = JSONObject(request("setGraphProfile",
                    JSONObject().put("graphId", "feedback").put("actorUuid", actor)
                        .put("displayName", name).put("hidePhoto", hide).toString())).getBoolean("ok")
                assertEquals(uuid(31), read().getString("actorUuid"))
                assertFalse(save(uuid(32), "Different author", true))
                assertTrue(save(uuid(31), "Graph alias", true))
                assertEquals("Graph alias", read().getString("displayName"))
                assertTrue(read().getBoolean("hidePhoto"))
                assertTrue(save(uuid(31), "", false))
                assertEquals("", read().getString("displayName"))
                assertFalse(read().getBoolean("hidePhoto"))
            }
            "editor-date", "slash-date" -> {
                mount(1)
                val block = uuid(11)
                ui.onNodeWithTag("outliner-block-content-$block").performClick()
                pause()
                val editor = ui.onNodeWithTag("field.outliner.block.$block", useUnmergedTree = true)
                val field = if (scenario == "slash-date") "deadline" else "scheduled"
                if (scenario == "slash-date") {
                    editor.performTextReplacement("Edited ")
                    pause()
                    editor.performTextInput("/")
                    pause()
                    editor.performTextInput("dead")
                    ui.runOnIdle { NativeEditorInput.flush() }
                    ui.waitUntil(5000) {
                        drain()
                        ui.onAllNodesWithTag("button.outliner.autocomplete.0").fetchSemanticsNodes().isNotEmpty()
                    }
                    pause()
                    ui.onNodeWithTag("button.outliner.autocomplete.0").performClick()
                } else {
                    ui.onNodeWithTag("button.outliner.editor.task").performClick()
                    pause()
                    editor.performTextReplacement("Edited")
                    ui.onNodeWithTag("button.outliner.editor.scheduled").performClick()
                }
                pause()
                ui.onNodeWithTag("task-dates.input").performTextInput("January 1, 2030")
                ui.onNodeWithTag("task-dates.submit").performClick()
                pause()
                val properties = JSONObject(request("nodeProperties", uuid(11))).getJSONObject("result")
                    .getJSONObject("nodeProperties").getJSONArray("properties")
                assertTrue("Saved $field", (0 until properties.length()).map(properties::getJSONObject)
                    .any { it.getString("attr") == "logseq.property/$field" && it.optString("editorValue").isNotBlank() })
                editor.assertTextContains("Edited", substring = true)
            }
            "natural-date" -> {
                mount(1)
                fun event(type: String, fields: JSONObject = JSONObject()): JSONObject {
                    val response = request("outlinerEvent", fields.put("type", type).toString())
                    assertTrue(response, JSONObject(response).optBoolean("ok"))
                    return JSONObject(response).getJSONObject("result")
                }
                fun command(label: String) {
                    event("tapBlock", JSONObject().put("uuid", uuid(11)))
                    val result = event("textChanged", JSONObject().put("title", "/").put("caretUTF16Offset", 1))
                    val options = result.getJSONArray("outlinerAutocompleteCandidates")
                    val option = (0 until options.length()).map(options::getJSONObject).single { it.getString("label") == label }
                    event("chooseAutocomplete", JSONObject().put("value", option.getString("value")))
                }
                command("Date picker")
                event("submitAutocomplete", JSONObject().put("value", "January 1, 2000"))
                event("saveEditing")
                drain()
                val saved = request("refresh")
                assertTrue("The native date command creates a Journal reference", saved.contains("00000001-2000-0101-0000-000000000000"))
                command("Scheduled")
                event("submitAutocomplete", JSONObject().put("value", "January 1, 2000 at 3pm"))
                event("saveEditing")
                val properties = JSONObject(request("nodeProperties", uuid(11))).getJSONObject("result").getJSONObject("nodeProperties").getJSONArray("properties")
                val scheduled = (0 until properties.length()).map(properties::getJSONObject)
                    .single { it.getString("attr") == "logseq.property/scheduled" }
                val expected = java.util.GregorianCalendar(2000, 0, 1, 15, 0, 0).apply {
                    set(java.util.Calendar.MILLISECOND, 0)
                }.timeInMillis
                assertEquals("NLP date-time input uses the device's local time", expected.toString(), scheduled.getString("editorValue"))
            }
            "language" -> {
                mount(1); host("settings", """{"appearance":"system","language":"system","systemLanguage":"zh-CN","spellCheck":true,"autoCorrection":true,"sidebarTabs":[],"baseURL":"http://127.0.0.1:1","version":"QA","revision":"feedback"}""")
                ui.onNodeWithTag("button.sidebar").performClick(); pause()
                ui.onNodeWithTag("button.sidebar.settings").performClick(); pause()
                if (verify) ui.onNodeWithText("设置").assertExists()
            }
            "comments", "reactions" -> {
                mount(7, dark = true)
                val comment = ui.onNodeWithTag("outliner.comment." + uuid(19))
                if (scenario == "comments") {
                    comment.assertDoesNotExist()
                    ui.onNodeWithTag("comments.toggle." + uuid(17)).performClick()
                    pause()
                    comment.assertExists()
                    ui.onNodeWithTag("comments.toggle." + uuid(17)).performClick()
                } else {
                    val existing = ui.onNodeWithTag("reaction.block.${uuid(17)}.+1").assertIsDisplayed()
                    val inlineAdd = ui.onNodeWithTag("reaction.add." + uuid(17)).assertIsDisplayed()
                    assertTrue(existing.getUnclippedBoundsInRoot().right <= inlineAdd.getUnclippedBoundsInRoot().left)
                    inlineAdd.performClick()
                    ui.onNodeWithTag("reaction.search").assertIsDisplayed()
                    ui.onNodeWithTag("reaction.close").performClick()
                    pause()
                    val block = ui.onNodeWithText("A note with a discussion")
                    block.performTouchInput { longClick() }
                    pause()
                    val thumbs = ui.onNodeWithTag("reaction.quick.+1")
                    val heart = ui.onNodeWithTag("reaction.quick.heart")
                    val shortcuts = listOf("+1", "heart", "tada", "joy", "eyes").map {
                        ui.onNodeWithTag("reaction.quick.$it").assertIsDisplayed().getUnclippedBoundsInRoot()
                    }
                    assertTrue(shortcuts.zipWithNext().all { (a, b) -> a.left < b.left && a.top == b.top })
                    ui.onNodeWithTag("reaction.more").assertIsDisplayed()
                    heart.performClick()
                    pause()
                    ui.onNodeWithTag("reaction.block.${uuid(17)}.heart").assertIsDisplayed()
                    block.performTouchInput { longClick() }
                    pause()
                    assertTrue(heart.getUnclippedBoundsInRoot().left < thumbs.getUnclippedBoundsInRoot().left)
                    heart.assertIsSelected()
                    ui.onNodeWithTag("reaction.more").performClick()
                    pause()
                    assertTrue(ui.onNodeWithTag("reaction.heart").getUnclippedBoundsInRoot().top <
                        ui.onNodeWithTag("reaction.+1").getUnclippedBoundsInRoot().top)
                    val search = ui.onNodeWithTag("reaction.search")
                    search.performTextInput("rocket")
                    pause()
                    ui.onNodeWithTag("reaction.rocket").performClick()
                    pause()
                    ui.onNodeWithTag("reaction.block.${uuid(17)}.rocket").assertIsDisplayed()
                }
                ui.onNodeWithText("A note with a discussion").performTouchInput { longClick() }
                ui.onNodeWithText("Select").performClick()
                pause()
                val action = if (scenario == "comments") "comment" else "reaction"
                ui.onNodeWithTag("button.outliner.selection.$action").performClick()
                pause()
                if (scenario == "comments") {
                    val draft = "I'll add the **checklist**."
                    ui.onNodeWithTag("button.comment.post").assertIsNotEnabled()
                    val field = ui.onNodeWithTag("field.comment")
                    field.performTextInput(draft)
                    ui.onNodeWithTag("surface.composer.dismiss").performClick()
                    pause()
                    field.assertDoesNotExist()
                    ui.onNodeWithTag("button.outliner.selection.comment").performClick()
                    pause()
                    field.assertTextEquals(draft)
                    ui.onNodeWithTag("button.comment.post").performClick()
                    pause()
                    ui.onNodeWithText("I'll add the checklist.").assertIsDisplayed()
                } else {
                    val rocket = ui.onNodeWithTag("reaction.rocket")
                    val heart = ui.onNodeWithTag("reaction.heart")
                    assertTrue(rocket.getUnclippedBoundsInRoot().top < heart.getUnclippedBoundsInRoot().top)
                    rocket.assertContentDescriptionEquals("Remove reaction Rocket")
                    heart.performClick()
                    pause()
                    ui.onNodeWithTag("reaction.block.${uuid(17)}.heart").assertDoesNotExist()
                    ui.onNodeWithTag("comments.toggle." + uuid(17)).performClick()
                    pause()
                    ui.onNodeWithTag("reaction.add." + uuid(19)).performClick()
                    pause()
                    ui.onNodeWithTag("reaction.heart").performClick()
                    pause()
                    ui.onNodeWithTag("reaction.block.${uuid(19)}.heart").assertIsDisplayed()
                }
            }
            "tasks-empty" -> {
                mount(1, dark = true)
                ui.onNodeWithTag("tab.bottom.tasks").performClick()
                pause()
                val empty = ui.onNodeWithTag("tasks.empty", useUnmergedTree = true)
                fun assertCentered(message: String) {
                    val bounds = empty.assertIsDisplayed().assertTextEquals(message).getUnclippedBoundsInRoot()
                    val viewport = ui.onRoot().getUnclippedBoundsInRoot()
                    assertEquals("Empty task state is vertically centered",
                        (viewport.top.value + viewport.bottom.value) / 2,
                        (bounds.top.value + bounds.bottom.value) / 2,
                        (viewport.bottom.value - viewport.top.value) * 0.08f)
                }
                assertCentered("No tasks to show")
                ui.onNodeWithTag("tasks.tab.upcoming").performClick()
                pause()
                assertCentered("No upcoming tasks")
            }
            "notifications" -> {
                mount(7, dark = true)
                val notifications = ui.onNodeWithTag("tab.bottom.notifications")
                ui.onNodeWithTag("tab.bottom.flashcards").assertDoesNotExist()
                ui.onNodeWithTag("notifications.unread-dot", useUnmergedTree = true).assertExists()
                notifications.performClick()
                pause()
                notifications.assertIsSelected()
                ui.onNodeWithTag("screen.notifications").assertIsDisplayed()
                ui.onNodeWithTag("notification.feed-old").assertDoesNotExist()
                ui.onNodeWithTag("notification.feed-follow-up-39").assertDoesNotExist()
                ui.onNodeWithTag("asset.preview.image", useUnmergedTree = true).assertIsDisplayed()
                ui.onNodeWithText("Release plan", substring = true, useUnmergedTree = true).assertIsDisplayed()
                ui.onNodeWithText("f0000000-0000-4000-8000", substring = true, useUnmergedTree = true).assertDoesNotExist()
                ui.onNodeWithText("The checklist is ready.", useUnmergedTree = true).assertIsDisplayed()
                ui.onNodeWithText("Reacted", substring = true, useUnmergedTree = true).assertDoesNotExist()
                ui.onNodeWithText("Commented", substring = true, useUnmergedTree = true).assertDoesNotExist()
                val commentTime = checkNotNull(notificationFixture).getJSONObject(1).getLong("createdAt")
                val date = SimpleDateFormat("MMM d HH:mm", Locale.US).format(Date(commentTime))
                ui.onNodeWithTag("notification.meta.feed-comment", useUnmergedTree = true).assertTextEquals("Robin · $date")
                val author = ui.onNodeWithTag("notification.meta.feed-comment", useUnmergedTree = true).getUnclippedBoundsInRoot()
                val content = ui.onNodeWithTag("notification.preview.feed-comment", useUnmergedTree = true).getUnclippedBoundsInRoot()
                assertTrue("Author metadata sits above the preview", author.bottom <= content.top)
                ui.onNodeWithTag("asset.preview.image", useUnmergedTree = true).performTouchInput { click(center) }
                pause()
                ui.onNodeWithTag("screen.node").assertIsDisplayed()
                ui.onNodeWithTag("button.navigation.back").performClick()
                pause()
                ui.onNodeWithTag("button.notifications.more").performClick()
                ui.onNodeWithText("Mark all as read").assertIsDisplayed()
                ui.onNodeWithText("Mark all as read").performClick()
                pause()
                ui.onNodeWithTag("notification.feed-comment").performClick()
                pause()
                ui.onNode(hasTestTag("outliner.comment." + uuid(19)) and
                    hasAnyAncestor(hasTestTag("screen.node"))).assertIsDisplayed()
                instrumentation.runOnMainSync {
                    val activity = ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED)
                        .single() as androidx.activity.ComponentActivity
                    activity.onBackPressedDispatcher.onBackPressed()
                }
                pause()
                ui.onNodeWithTag("screen.notifications").assertIsDisplayed()
                notifications.assertIsSelected()
                ui.onNodeWithTag("notifications.unread-dot", useUnmergedTree = true).assertDoesNotExist()
                ui.onNodeWithTag("notification.feed-page").performClick()
                pause()
                ui.onNodeWithTag("screen.node").assertIsDisplayed()
                ui.onNodeWithTag("sheet.comments").assertDoesNotExist()
                ui.onNodeWithTag("button.navigation.back").performClick()
                pause()
                val list = ui.onNodeWithTag("screen.notifications")
                list.performScrollToIndex(30)
                val retainedRow = ui.onNodeWithTag("notification.feed-follow-up-26").assertIsDisplayed()
                val before = retainedRow.getUnclippedBoundsInRoot().top
                ui.onNodeWithTag("tab.bottom.home").performClick()
                pause()
                notifications.performClick()
                pause()
                assertEquals("Switching tabs keeps the same scroll position", before.value,
                    retainedRow.assertIsDisplayed().getUnclippedBoundsInRoot().top.value, 2f)

                val inbox = checkNotNull(notificationFixture)
                notificationFixture = JSONArray().apply {
                    for (index in 0 until inbox.length()) {
                        val item = inbox.getJSONObject(index)
                        if (item.optInt("ageDays") > 30) put(item)
                    }
                }
                val patch = JSONObject(selectedSnapshot).apply {
                    getJSONObject("result").put("isCollaborationPatch", true)
                }
                apply(patch.toString())
                pause()
                val empty = ui.onNodeWithTag("notifications.empty", useUnmergedTree = true)
                val emptyBounds = empty.assertIsDisplayed().getUnclippedBoundsInRoot()
                val viewport = ui.onRoot().getUnclippedBoundsInRoot()
                assertEquals("Empty state is vertically centered",
                    (viewport.top.value + viewport.bottom.value) / 2,
                    (emptyBounds.top.value + emptyBounds.bottom.value) / 2,
                    (viewport.bottom.value - viewport.top.value) * 0.08f)
                val more = ui.onNodeWithTag("button.notifications.more")
                val recentOnly = ui.onNodeWithTag("button.notifications.recent-only")
                more.performClick()
                recentOnly.assertIsSelected()
                pause()
                recentOnly.performClick()
                pause()
                empty.assertDoesNotExist()
                ui.onNodeWithTag("notification.feed-old").assertIsDisplayed()
                ui.onNodeWithTag("notification.feed-archive").assertDoesNotExist()
                more.performClick()
                recentOnly.assertIsNotSelected()
                pause()
                recentOnly.performClick()
                pause()
                empty.assertIsDisplayed()
            }
            "account-settings" -> {
                mount(1, dark = true)
                ui.onNodeWithTag("button.sidebar").performClick()
                pause()
                ui.onNodeWithTag("button.sidebar.settings").performClick()
                pause()
                ui.onNodeWithTag("label.settings.account").assertIsDisplayed()
                ui.onNodeWithTag("button.settings.account-profile").assertIsDisplayed()
                ui.onNodeWithTag("button.sign-out").performScrollTo().assertIsDisplayed()
                pause()
            }
            "notification-settings" -> {
                val push = AndroidDiscussionPush(pushTestContext)
                runBlocking { push.setPreferences(DiscussionPushPreferences(false, true, true), "", null) }
                mount(1, dark = true)
                host("push-preference", push.preferences.json().toString())
                ui.onNodeWithTag("button.sidebar").performClick()
                pause()
                ui.onNodeWithTag("button.sidebar.settings").performClick()
                pause()
                val comments = ui.onNodeWithTag("switch.settings.push.comments")
                val reactions = ui.onNodeWithTag("switch.settings.push.reactions")
                reactions.performScrollTo().assertIsOn()
                comments.assertIsOn()
                pause()
                comments.performClick()
                pause()
                assertEquals(DiscussionPushPreferences(false, false, true), push.preferences)
                reactions.performClick()
                pause()
                comments.performClick()
                pause()
                val restored = AndroidDiscussionPush(pushTestContext).preferences
                assertEquals(DiscussionPushPreferences(false, true, false), restored)
                host("push-preference", restored.json().toString())
                comments.assertIsOn()
                reactions.assertIsOff()
            }
            "journal-layout" -> {
                val imagePath = File(context.cacheDir, "journal-layout.png")
                val bitmap = Bitmap.createBitmap(260, 170, Bitmap.Config.ARGB_8888)
                bitmap.eraseColor(android.graphics.Color.rgb(234, 104, 36))
                imagePath.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                bitmap.recycle()
                fun row(id: String, title: String, depth: Int = 0, older: Boolean = false,
                        hasChildren: Boolean = false, fields: JSONObject.() -> Unit = {}): JSONObject {
                    val block = JSONObject().put("uuid", id).put("title", title)
                        .put("pageId", if (older) "older" else "today")
                        .put("journalDay", if (older) 20261124 else 20261125)
                        .put("journalTitle", if (older) "Nov 24th, 2026" else "Nov 25th, 2026")
                        .apply(fields)
                    return JSONObject().put("depth", depth).put("hasChildren", hasChildren).put("block", block)
                }
                val rows = JSONArray().put(row("root", "Release checklist", hasChildren = true))
                    .put(row("parent", "Mobile", depth = 1, hasChildren = true))
                    .put(row("nested", "Review screenshots", depth = 2) {
                        put("status", JSONObject().put("uuid", "todo").put("title", "Todo")
                            .put("ident", "logseq.property/status.todo"))
                        put("taskDates", JSONObject().put("ownerUuid", "nested").put("properties", JSONArray()
                            .put(JSONObject().put("attr", "logseq.property/deadline").put("text", "Nov 27"))))
                    }).put(row("photo", "Reference.png") {
                        put("isAsset", true).put("assetType", "image/png").put("localPath", imagePath.path)
                    }).put(row("older", "Earlier note", older = true))
                mountProjection(JSONObject().put("outlinerRows", rows))
                val root = ui.onNodeWithText("Release checklist").getUnclippedBoundsInRoot()
                val parent = ui.onNodeWithText("Mobile").getUnclippedBoundsInRoot()
                val heading = ui.onNodeWithTag("button.journal.today").getUnclippedBoundsInRoot()
                assertTrue("The root is indented by one bullet slot", root.left - heading.left <= 30.dp)
                assertEquals("Each depth adds one indent", 22f, (parent.left - root.left).value, 2f)
                val status = ui.onNodeWithTag("outliner.task-status-icon.nested", useUnmergedTree = true)
                val deadline = ui.onNodeWithTag("property.label.nested.logseq.property/deadline", useUnmergedTree = true)
                fun centerX(node: SemanticsNodeInteraction): Float = node.getUnclippedBoundsInRoot().let {
                    (it.left.value + it.right.value) / 2
                }
                assertEquals("Deadline icon aligns with the nested status icon",
                    centerX(status), centerX(deadline), 5f)
                val photo = ui.onNodeWithTag("asset.preview.image", useUnmergedTree = true)
                    .assertIsDisplayed().getUnclippedBoundsInRoot()
                val olderHeading = ui.onNodeWithTag("button.journal.older").getUnclippedBoundsInRoot()
                assertTrue("The next journal starts below the loaded image", photo.bottom <= olderHeading.top)
                ui.onNodeWithTag("button.journal-calendar").assertDoesNotExist()
                ui.onNodeWithTag("button.journals.more").performClick()
                captureFrame()
                ui.onNodeWithText("Go to journal").assertIsDisplayed()
            }
            "bottom-navigation" -> {
                mount(7, dark = true)
                val home = ui.onNodeWithTag("tab.bottom.home")
                val search = ui.onNodeWithTag("button.search")
                val capture = ui.onNodeWithTag("button.composer.expand")
                ui.onNodeWithText("Home").assertDoesNotExist()
                home.assertContentDescriptionContains("Home")
                assertEquals(home.getUnclippedBoundsInRoot().top, search.getUnclippedBoundsInRoot().top)
                assertTrue(search.getUnclippedBoundsInRoot().right <= capture.getUnclippedBoundsInRoot().left)
                search.performClick()
                pause()
                ui.onNodeWithTag("field.search").assertIsDisplayed()
                ui.onNodeWithTag("button.search.close").performClick()
                pause()
                ui.onNodeWithTag("tab.bottom.tasks").performClick()
                pause()
                capture.performClick()
                pause()
                ui.onNodeWithTag("field.composer").assertIsDisplayed()
                ui.onNodeWithTag("button.task-status").assertIsSelected()
                ui.onNodeWithTag("surface.composer.dismiss").performClick()
                pause()
                ui.onNodeWithTag("tab.bottom.tasks").assertIsSelected()
            }
            "youtube" -> {
                mount(4); pause()
                if (verify) assertEquals("video", JSONObject(selectedSnapshot).getJSONObject("result").getJSONArray("outlinerRows")
                    .getJSONObject(0).getJSONObject("block").getJSONArray("markup").getJSONObject(0).getString("type"))
            }
            "math" -> {
                mount(5); pause()
                if (verify) ui.onNodeWithText("For each mouse", substring = true)
                    .assertTextContains("be heteroplasmy in tissue t at culling.", substring = true)
            }
            "search-tags" -> {
                mount(1); ui.onNodeWithTag("button.search").performClick(); pause()
                ui.onNodeWithTag("field.search").performTextInput("#code"); pause()
                if (verify) ui.onNodeWithText("Code", ignoreCase = true).assertExists()
            }
            "search-toolbar" -> {
                mount(1); ui.onNodeWithTag("button.search").performClick(); pause()
                ui.onNodeWithTag("field.search").performTextInput("print"); pause()
                ui.onNodeWithTag("search.result." + uuid(12)).performClick(); pause()
                ui.onNodeWithTag("outliner-block-content-" + uuid(12)).performClick(); pause()
                if (verify) {
                    ui.onNodeWithTag("field.search").assertDoesNotExist()
                    ui.onNodeWithTag("toolbar.outliner.editor").assertIsDisplayed()
                }
            }
            else -> error("Unknown feedback scenario: $scenario")
        }
    }
}
