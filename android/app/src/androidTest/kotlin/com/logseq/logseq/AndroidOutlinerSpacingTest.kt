package com.logseq.logseq

import android.accessibilityservice.AccessibilityService
import android.util.Log
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.inspector.WindowInspector
import android.webkit.WebView
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTouchHeightIsEqualTo
import androidx.compose.ui.test.assertTouchWidthIsEqualTo
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.click
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextInputSelection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import com.logseq.logseq.runtime.LogseqNativeBridge
import com.logseq.logseq.runtime.LuiPatchFilter
import com.logseq.logseq.runtime.dispatchLuiEvent
import com.logseq.logseq.runtime.logseqIconResolver
import com.logseq.logseq.ui.LogseqTheme
import com.logseq.logseq.ui.logseqContentHostInsets
import com.logseq.logseq.ui.extensions.logseqExtensionRegistry
import dev.lui.LuiBackend
import dev.lui.LuiEvent
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.io.path.createTempDirectory
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AndroidOutlinerSpacingTest {
    @get:Rule val ui = createComposeRule()
    private var bridge: LogseqNativeBridge? = null
    private lateinit var filter: LuiPatchFilter
    private lateinit var host: View
    private val events = mutableListOf<LuiEvent>()
    private val journal = "Oct 22nd, 2026"
    private var swipeFixture: File? = null

    @After fun closeBridge() {
        bridge?.let { ui.runOnIdle { it.close() } }
        swipeFixture?.deleteRecursively()
    }

    private fun snapshot(editing: Boolean = false, priority: Boolean = false, status: Boolean = false, dates: Boolean = false, hasChildren: Boolean = true, editingUuid: String = "parent"): String {
        fun row(id: String, text: String, depth: Int): JSONObject {
            val block = JSONObject().put("uuid", id).put("title", text).put("pageId", "spacing-journal")
                .put("journalTitle", journal).put("journalDay", 20261022)
            if (priority && id == "parent") block.put("priority", JSONObject()
                .put("uuid", "priority-high").put("ident", "logseq.property.priority/high").put("title", "High"))
            if (status && id == "parent") block.put("status", JSONObject()
                .put("uuid", "todo").put("ident", "logseq.property.status/todo").put("title", "Todo"))
            if (dates) block.put("taskDates", JSONObject().put("ownerUuid", id).put("properties", JSONArray().apply {
                for (name in listOf("scheduled", "deadline")) put(JSONObject()
                    .put("attr", "logseq.property/$name").put("title", name.replaceFirstChar { it.uppercase() }).put("kind", "datetime")
                    .put("text", "Oct 23, 09:30").put("editorValue", "1792719000000").put("editable", true))
            }))
            return JSONObject().put("depth", depth).put("hasChildren", depth == 0 && hasChildren).put("block", block)
        }
        val state = JSONObject()
        if (editing) state.put("editing", JSONObject().put("uuid", editingUuid)
            .put("title", if (editingUuid == "parent") "Parent note" else "Child note").put("caretUTF16Offset", 0))
        return JSONObject().put("ok", true).put("result", JSONObject()
            .put("graphName", "Spacing test").put("selectedGraphId", "spacing-test")
            .put("isGraphUnlocked", true).put("outlinerState", state)
            .put("outlinerRows", JSONArray().put(row("parent", "Parent note", 0))
                .put(row("child", "Child note", 1)))).toString()
    }

    private fun render(
        editing: Boolean = false,
        applyHostInsets: Boolean = false,
        initialSnapshot: (LogseqNativeBridge) -> String = { snapshot(editing) },
    ) {
        lateinit var native: LogseqNativeBridge
        val backend = LuiBackend(onEvent = { events.add(it); dispatchLuiEvent(it, native) },
            extensions = logseqExtensionRegistry { it }, icons = logseqIconResolver)
        filter = LuiPatchFilter(backend)
        native = LogseqNativeBridge(onPatch = { filter.applyJson(it) })
        bridge = native
        val root = native.initialize(authenticationCode = 3)
        filter.applyJson(native.applySnapshot(initialSnapshot(native)))
        ui.setContent {
            host = LocalView.current
            MaterialExpressiveTheme(colorScheme = LogseqTheme.lightScheme, typography = LogseqTheme.typography) {
                val modifier = Modifier.fillMaxSize()
                Box(if (applyHostInsets) modifier.logseqContentHostInsets() else modifier) { backend.Content(root) }
            }
        }
    }

    private fun requestCore(native: LogseqNativeBridge, action: String? = null, payload: String? = null, path: String? = null): String =
        runBlocking {
            val params = JSONObject().put("action", action).put("payload", payload).put("path", path)
            val method = if (action == null) "open" else "dispatch"
            native.callCore(JSONObject().put("apiVersion", 1).put("method", method).put("params", params).toString())
                .also { assertTrue(it, JSONObject(it).getBoolean("ok")) }
        }

    private fun openSwipeTask(native: LogseqNativeBridge, uuid: String): String {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val directory = createTempDirectory(instrumentation.targetContext.cacheDir.toPath(), "swipe-task").toFile()
        swipeFixture = directory
        val database = File(directory, "graph.sqlite")
        val checkpoint = File(directory, "sync.checkpoint")
        for (file in listOf(database, checkpoint)) {
            instrumentation.context.assets.open("feedback/${file.name}").use { input ->
                file.outputStream().use(input::copyTo)
            }
        }
        requestCore(native, path = File(directory, "logseq.sqlite").path)
        requestCore(native, "configure", """{"graphId":"feedback","baseUrl":"http://127.0.0.1:1","token":""}""")
        requestCore(native, "openGraph", JSONObject().put("graphId", "feedback")
            .put("activePath", database.path).put("checkpointPath", checkpoint.path).put("isEncrypted", false).toString())
        requestCore(native, "selectPage", "f0000000-0000-4000-8000-000000000001")
        requestCore(native, "outlinerEvent", JSONObject()
            .put("type", "setTaskStatus").put("uuid", uuid)
            .put("statusIdent", "logseq.property/status.doing").toString())
        return requestCore(native, "refresh")
    }

    private fun gap(editing: Boolean = false) =
        (if (editing) ui.onNodeWithTag("field.outliner.block.parent") else ui.onNodeWithText("Parent note"))
            .getUnclippedBoundsInRoot().left -
            ui.onNodeWithTag("outliner.bullet-glyph.parent", useUnmergedTree = true).getUnclippedBoundsInRoot().right

    @Test fun ordinaryTextDoesNotReserveAnEmptyPriorityGap() {
        render()
        assertTrue("Compact document text follows the bullet slot: ${gap()}", gap() in 0.dp..4.dp)
    }

    @Test fun selectionSwipeMovesTheTaskMarkersWithTheText() {
        val uuid = "f0000000-0000-4000-8000-000000000011"
        render { openSwipeTask(it, uuid) }
        val body = ui.onNodeWithTag("outliner-block-content-$uuid")
        val bullet = ui.onNodeWithTag("outliner.bullet-glyph.$uuid", useUnmergedTree = true)
        val parts = listOf(
            bullet,
            ui.onNodeWithTag("outliner.task-status-icon.$uuid"),
            ui.onNodeWithText("Journal content"),
        )
        fun positions() = parts.map { it.getUnclippedBoundsInRoot().left }
        val resting = positions()
        fun assertMarkersFollow() {
            val displacement = resting.zip(positions()) { before, during -> before - during }
            assertTrue("The bullet follows the active drag", displacement.first() > 4.dp)
            assertTrue("The bullet, status and text share the same displacement: $displacement",
                displacement.all { it in (displacement.first() - 1.dp)..(displacement.first() + 1.dp) })
        }
        body.performTouchInput {
            down(center)
            moveTo(center - Offset(width * .04f, 0f))
            moveTo(center - Offset(width * .08f, 0f))
        }
        assertMarkersFollow()
        body.performTouchInput { cancel() }
        assertEquals(resting, positions())
        ui.onNodeWithTag("toolbar.outliner.selection").assertDoesNotExist()

        body.performTouchInput {
            down(center)
            moveTo(center - Offset(width * .20f, 0f))
            moveTo(center - Offset(width * .40f, 0f))
        }
        assertMarkersFollow()
        val bulletBounds = bullet.getUnclippedBoundsInRoot()
        assertTrue("The bullet remains inside the viewport at full travel",
            (bulletBounds.left + bulletBounds.right) / 2 >= 8.5.dp)
        body.performTouchInput { up() }

        val native = requireNotNull(bridge)
        val effect = ui.runOnIdle {
            assertEquals(listOf(uuid), events.filterIsInstance<LuiEvent.Extension>()
                .filter { it.name == "toggle-selection" }.map { it.values["uuid"] })
            generateSequence { native.takeEffect().takeIf { it.isNotEmpty() } }
                .map { JSONObject(it) }
                .onEach { it.optString("patch").takeIf { patch -> patch.isNotEmpty() }?.let(filter::applyJson) }
                .mapNotNull { it.optJSONObject("effect") }
                .first { it.getString("kind") == "editor-outliner-event" }
        }
        val response = requestCore(native, "executeEffect", effect.toString())
        val selected = JSONObject(response).getJSONObject("result").getJSONObject("outlinerState")
            .getJSONArray("selectedBlockIds")
        assertEquals(1, selected.length())
        assertEquals(uuid, selected.getString(0))
        ui.runOnIdle {
            native.applySnapshot(response).takeIf { it.isNotEmpty() }?.let(filter::applyJson)
            native.resolveEffect(effect.getLong("id"), true, "").takeIf { it.isNotEmpty() }?.let(filter::applyJson)
        }
        ui.onNodeWithTag("toolbar.outliner.selection").assertIsDisplayed()
    }

    @Test fun editingKeepsTheSameCompactTextColumn() {
        render(editing = true)
        assertTrue("Editing does not reserve an empty priority gap: ${gap(true)}", gap(true) in 0.dp..4.dp)
    }

    @Test fun tappingBlockTextKeepsTheTextLayoutWhenTheEditorOpens() {
        render()
        val content = ui.onNodeWithTag("outliner-block-content-parent")
        val body = ui.onNodeWithText("Parent note")
        val before = mutableListOf<TextLayoutResult>()
        body.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(before) }
        val initialLeft = body.getUnclippedBoundsInRoot().left
        content.performTouchInput { click(center) }
        ui.runOnIdle {
            assertTrue(events.filterIsInstance<LuiEvent.Extension>().any { it.name == "edit" })
            filter.applyJson(requireNotNull(bridge).applySnapshot(snapshot(editing = true)))
        }
        val editor = ui.onNodeWithTag("field.outliner.block.parent").assertIsFocused()
        val after = mutableListOf<TextLayoutResult>()
        editor.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(after) }
        assertEquals(initialLeft, editor.getUnclippedBoundsInRoot().left)
        assertEquals(before.single().getLineRight(0), after.single().getLineRight(0), 0.5f)
        assertEquals(before.single().firstBaseline, after.single().firstBaseline, 0.5f)
    }

    @Test fun tappingBetweenBlocksKeepsEachTitleInTheFirstEditorFrame() {
        render(editing = true)
        val editorId = ui.onNodeWithTag("field.outliner.block.parent").assertIsFocused().fetchSemanticsNode().id
        for (uuid in listOf("child", "parent", "child")) {
            ui.onNodeWithTag("outliner-block-content-$uuid").performTouchInput { click(center) }
            ui.mainClock.autoAdvance = false
            try {
                ui.runOnUiThread {
                    filter.applyJson(requireNotNull(bridge).applySnapshot(snapshot(editing = true, editingUuid = uuid)))
                }
                ui.mainClock.advanceTimeByFrame()
                val editor = ui.onNodeWithTag("field.outliner.block.$uuid").assertIsFocused()
                    .assertTextEquals(if (uuid == "parent") "Parent note" else "Child note")
                assertEquals("Switching blocks reuses the native editor", editorId, editor.fetchSemanticsNode().id)
                ui.onNodeWithTag("outliner-block-content-${if (uuid == "parent") "child" else "parent"}").assertIsDisplayed()
            } finally { ui.mainClock.autoAdvance = true }
        }
    }

    @Test fun steppingBetweenVisibleMatchesUpdatesBoundsWithinTheSameEditor() {
        render(editing = true, applyHostInsets = true)
        val find = com.logseq.logseq.ui.DocumentFind
        val editor = ui.onNodeWithTag("field.outliner.block.parent").assertIsFocused()
        try {
            ui.runOnIdle {
                assertTrue(find.open())
                find.change("e")
                // This host renders a snapshot without an open graph. Answer the
                // native title request from the same two rows as the editor.
                val native = requireNotNull(bridge)
                val response = JSONObject(snapshot(editing = true))
                val result = response.getJSONObject("result")
                val rows = result.getJSONArray("outlinerRows")
                val titles = JSONArray()
                for (i in 0 until rows.length()) {
                    val block = rows.getJSONObject(i).getJSONObject("block")
                    titles.put(JSONArray().put(block.getString("uuid")).put(block.getString("title")))
                }
                while (true) {
                    val envelope = JSONObject(native.takeEffect())
                    val effect = envelope.getJSONObject("effect")
                    envelope.optString("patch").takeIf { it.isNotEmpty() }?.let(filter::applyJson)
                    val id = effect.getLong("id")
                    val read = effect.getString("kind") == "document-titles"
                    if (read) {
                        result.put("documentRequest", id).put("documentTitles", titles.toString())
                        filter.applyJson(native.applySnapshot(response.toString()))
                    }
                    native.resolveEffect(id, true, "").takeIf { it.isNotEmpty() }?.let(filter::applyJson)
                    if (read) break
                }
            }
            ui.waitUntil(5_000) { find.matchBoundsInRoot != null }
            val first = requireNotNull(find.matchBoundsInRoot)
            val position = editor.getUnclippedBoundsInRoot()
            ui.runOnIdle { find.step(false) }
            ui.waitUntil(5_000) { (find.matchBoundsInRoot?.left ?: 0f) > first.left }
            assertEquals("parent", find.match?.uuid)
            assertEquals(position, editor.getUnclippedBoundsInRoot())
        } finally {
            ui.runOnIdle { find.close() }
        }
    }

    @Test fun wrappedCaretStaysAboveTheEditorToolbarInAnOversizedBlock() {
        render(editing = true, applyHostInsets = true)
        val editor = ui.onNodeWithTag("field.outliner.block.parent").assertIsFocused()
        val toolbar = ui.onNodeWithTag("container.outliner.editor-chrome", useUnmergedTree = true)
        val list = ui.onNodeWithTag("list.outliner", useUnmergedTree = true)
        val text = "Parent note" + " wrapped words".repeat(1200)
        editor.performTextInputSelection(TextRange("Parent note".length))
        editor.performTextInput(text.removePrefix("Parent note"))
        editor.assertTextEquals(text)
        fun checkLine(offset: Int, covered: Boolean = false): Float {
            val layouts = mutableListOf<TextLayoutResult>()
            editor.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            val layout = layouts.single()
            val bounds = editor.getUnclippedBoundsInRoot()
            val visibleTop = list.getUnclippedBoundsInRoot().top
            val visibleBottom = toolbar.assertIsDisplayed().getUnclippedBoundsInRoot().top
            assertTrue("Expected oversized editor $bounds in $visibleTop..$visibleBottom, ${layout.lineCount} lines",
                bounds.bottom - bounds.top > visibleBottom - visibleTop)
            val caret = layout.getCursorRect(offset)
            val top = bounds.top + with(ui.density) { caret.top.toDp() }
            val bottom = bounds.top + with(ui.density) { caret.bottom.toDp() }
            if (covered) {
                assertTrue("Manual scrolling should leave the line under the toolbar", bottom > visibleBottom)
            } else {
                assertTrue("Cursor line $top..$bottom outside $visibleTop..$visibleBottom",
                    top >= visibleTop - 1.dp && bottom <= visibleBottom + 1.dp)
            }
            return with(ui.density) { (bottom - visibleBottom).toPx() }
        }
        checkLine(text.length)
        editor.performTextInputSelection(TextRange(0))
        checkLine(0)
        val middle = text.length / 2
        editor.performTextInputSelection(TextRange(middle))
        // A manual scroll must be respected until the next edit, even if it
        // doesn't add a line or change the height of the text field.
        fun coverLine(offset: Int) {
            val distance = checkLine(offset)
            list.performSemanticsAction(SemanticsActions.ScrollBy) {
                it(0f, distance - with(ui.density) { 6.dp.toPx() })
            }
            checkLine(offset, covered = true)
        }
        coverLine(middle)
        editor.performTextInput("x")
        checkLine(middle + 1)

        // Replacing x with x collapses the selection without moving its end
        // or changing the glyph width, regardless of the device's typeface.
        editor.performTextInputSelection(TextRange(middle, middle + 1))
        coverLine(middle + 1)
        editor.performTextInput("x")
        checkLine(middle + 1)
    }

    // Measure the app side only. Hardware scan, IME delivery and panel refresh
    // are outside the interval from key dispatch to the next submitted frame.
    @SdkSuppress(minSdkVersion = 29)
    @Test fun keyBurstsReachTheEditorAndSubmitFrames() = measureTyping("")

    @SdkSuppress(minSdkVersion = 29)
    @Test fun keyBurstsInLongWrappedBlock() = measureTyping(" wrapped words".repeat(1200))

    @androidx.annotation.RequiresApi(29)
    private fun measureTyping(suffix: String) {
        render(editing = true, applyHostInsets = true)
        val editor = ui.onNodeWithTag("field.outliner.block.parent").assertIsFocused()
        org.junit.Assume.assumeTrue(ui.runOnIdle { host.isHardwareAccelerated })
        var expected = "Parent note"
        editor.performTextInputSelection(TextRange(expected.length))
        if (suffix.isNotEmpty()) {
            editor.performTextInput(suffix)
            expected += suffix
            editor.assertTextEquals(expected)
        }
        fun lineCount(): Int {
            val layouts = mutableListOf<TextLayoutResult>()
            editor.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            return layouts.single().lineCount
        }
        var lines = lineCount()
        for (burst in listOf(1, 5)) {
            val wraps = mutableListOf<Int>()
            val samples = List(23) {
                val submitted = CountDownLatch(1)
                var elapsed = 0L
                var dispatch = 0L
                ui.runOnIdle {
                    val start = System.nanoTime()
                    host.viewTreeObserver.registerFrameCommitCallback {
                        elapsed = System.nanoTime() - start
                        submitted.countDown()
                    }
                    repeat(burst) {
                        host.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_X))
                        host.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_X))
                    }
                    dispatch = System.nanoTime() - start
                }
                expected += "x".repeat(burst)
                editor.assertTextEquals(expected)
                assertTrue("No frame submitted", submitted.await(3, TimeUnit.SECONDS))
                val newLines = lineCount()
                if (newLines > lines && it >= 3) wraps.add(it - 3)
                lines = newLines
                dispatch / 1_000_000.0 to elapsed / 1_000_000.0
            }.drop(3)
            val label = "extraChars=${suffix.length} keys=$burst n=${samples.size}"
            Log.i("DeltosEditorFrame", "$label ms=${samples.map { it.second }} wraps=$wraps")
            Log.i("DeltosEditorFrame", "$label dispatchMs=${samples.map { it.first }}")
        }
    }

    @Test fun theBulletCenterAlignsWithTheJournalTitleLeadingEdge() {
        render()
        val heading = ui.onAllNodesWithText(journal, useUnmergedTree = true).fetchSemanticsNodes()
            .maxBy { it.boundsInRoot.height }.boundsInRoot
        val bullet = ui.onNodeWithTag("outliner.bullet-glyph.parent", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        assertEquals("The heading and top-level bullet share one vertical guide", heading.left,
            bullet.center.x, with(ui.density) { 1.dp.toPx() })
    }

    @Test fun pageHeadingAndTaskGlyphAlignWithTheirOutlinerColumns() {
        render {
            val response = JSONObject(snapshot(status = true))
            val result = response.getJSONObject("result")
            result.put("selectedPage", JSONObject().put("uuid", "spacing-journal").put("title", "Project notes"))
            result.getJSONArray("outlinerRows").getJSONObject(1).put("depth", 0)
            response.toString()
        }
        val heading = ui.onNodeWithTag("title.selected-page", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val bullet = ui.onNodeWithTag("outliner.bullet-glyph.parent", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val glyph = ui.onNodeWithTag("outliner.task-status-icon.parent").fetchSemanticsNode().boundsInRoot
        val plainText = ui.onNodeWithText("Child note").fetchSemanticsNode().boundsInRoot
        val tolerance = with(ui.density) { 1.dp.toPx() }
        assertEquals("Top-level bullets align with the page title", heading.left, bullet.center.x, tolerance)
        assertEquals("Visible status icons align with ordinary block text", plainText.left, glyph.left, tolerance)
    }

    @Test fun compactLongPressMenuHighlightsTheBulletAndSelectKeepsItHighlighted() {
        render()
        val bullet = ui.onNodeWithTag("outliner.bullet-glyph.parent", useUnmergedTree = true)
        fun bulletBackground(): Int {
            val image = bullet.captureToImage().asAndroidBitmap()
            return image.getPixel(image.width / 4, image.height / 2)
        }
        val resting = bulletBackground()
        ui.onNodeWithTag("outliner-block-content-parent").performTouchInput { longClick() }
        val menu = ui.onNodeWithTag("outliner.block.menu").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertEquals(256f, (menu.right - menu.left).value, 1f)
        assertTrue("The first menu level fits its primary actions", menu.bottom - menu.top < 380.dp)
        assertTrue("The long press highlights the bullet gutter", bulletBackground() != resting)
        ui.onNodeWithText("Select").performClick()
        ui.runOnIdle {
            val event = events.filterIsInstance<LuiEvent.Extension>().last()
            assertEquals("menu-action", event.name)
            assertEquals("select", event.values["payload"])
            val response = JSONObject(snapshot())
            response.getJSONObject("result").getJSONObject("outlinerState")
                .put("selectedBlockIds", JSONArray().put("parent"))
            filter.applyJson(requireNotNull(bridge).applySnapshot(response.toString()))
        }
        assertTrue("The selection still covers the bullet after dismissal", bulletBackground() != resting)
    }

    @Test fun holdingDirectlyOnALinkOpensTheBlockMenu() {
        render {
            val response = JSONObject(snapshot())
            val block = response.getJSONObject("result").getJSONArray("outlinerRows")
                .getJSONObject(0).getJSONObject("block")
            block.put("title", "Parent reference").put("markup", JSONArray().put(
                JSONObject().put("type", "nodeReference").put("title", "Parent reference").put("uuid", "target"),
            ))
            response.toString()
        }
        val link = ui.onNodeWithText("[[Parent reference]]", useUnmergedTree = true)
        val menu = ui.onNodeWithTag("outliner.block.menu")
        for (drift in listOf(false, true)) {
            link.performTouchInput {
                val start = Offset(6.dp.toPx(), center.y)
                down(start)
                if (drift) {
                    advanceEventTime(100)
                    moveTo(start + Offset(2.dp.toPx(), 1.dp.toPx()))
                }
                advanceEventTime(700)
                up()
            }
            menu.assertIsDisplayed()
            assertTrue(InstrumentationRegistry.getInstrumentation().uiAutomation
                .performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK))
            // The system dispatches Back asynchronously to the popup window.
            ui.waitUntil(5_000) { ui.onAllNodesWithTag("outliner.block.menu").fetchSemanticsNodes().isEmpty() }
            menu.assertDoesNotExist()
        }
        ui.runOnIdle {
            assertTrue(events.filterIsInstance<LuiEvent.Extension>().none { it.name == "open-node" })
        }
        link.performTouchInput { click(Offset(6.dp.toPx(), center.y)) }
        ui.runOnIdle {
            val opened = events.filterIsInstance<LuiEvent.Extension>().single { it.name == "open-node" }
            assertEquals("target", opened.values["uuid"])
        }
    }

    @Test fun nestedBulletsAndTextUseTheSameIndentStep() {
        render()
        val parent = ui.onNodeWithTag("outliner.bullet-glyph.parent", useUnmergedTree = true).getUnclippedBoundsInRoot()
        val child = ui.onNodeWithTag("outliner.bullet-glyph.child", useUnmergedTree = true).getUnclippedBoundsInRoot()
        val textIndent = ui.onNodeWithText("Child note").getUnclippedBoundsInRoot().left -
            ui.onNodeWithText("Parent note").getUnclippedBoundsInRoot().left
        assertTrue("Child rows remain visibly indented", child.left > parent.left)
        assertEquals((child.left - parent.left).value, textIndent.value, 0.5f)
    }

    @Test fun addingAndRemovingPriorityDoesNotLeaveAnEmptyColumn() {
        render()
        val initial = gap()
        ui.runOnIdle { filter.applyJson(requireNotNull(bridge).applySnapshot(snapshot(priority = true))) }
        assertTrue("A visible priority retains its own space", gap() > initial)
        ui.runOnIdle { filter.applyJson(requireNotNull(bridge).applySnapshot(snapshot())) }
        assertTrue("Removing priority returns to compact spacing", gap() in 0.dp..4.dp)
    }


    @Test fun disclosureDoesNotAddABlankLineBeforeChildren() {
        render()
        val collapse = ui.onNodeWithTag("button.outliner.collapse.parent")
        collapse.assertTouchWidthIsEqualTo(48.dp).assertTouchHeightIsEqualTo(48.dp)
        val before = ui.onNodeWithText("Child note").getUnclippedBoundsInRoot().top -
            ui.onNodeWithText("Parent note").getUnclippedBoundsInRoot().top
        ui.runOnIdle { filter.applyJson(requireNotNull(bridge).applySnapshot(snapshot(hasChildren = false))) }
        val after = ui.onNodeWithText("Child note").getUnclippedBoundsInRoot().top -
            ui.onNodeWithText("Parent note").getUnclippedBoundsInRoot().top
        assertEquals("A disclosure must not change document row spacing", after.value, before.value, 0.5f)
    }

    @Test fun deeplyNestedEmbedsKeepTheDisclosureInTheTrailingGutter() {
        fun embedSnapshot(type: String, collapsed: Boolean = false): String {
            val response = JSONObject(snapshot())
            val rows = response.getJSONObject("result").getJSONArray("outlinerRows")
            val embed = rows.getJSONObject(0).put("depth", 24).put("isCollapsed", collapsed)
            embed.getJSONObject("block").put("markup", JSONArray().put(JSONObject()
                .put("type", type).put("embedURL", "https://127.0.0.1:1")))
            if (collapsed) rows.remove(1) else rows.getJSONObject(1).put("depth", 25)
            return response.toString()
        }
        fun findWebView(view: View): WebView? = when (view) {
            is WebView -> view
            is ViewGroup -> (0 until view.childCount).firstNotNullOfOrNull { findWebView(view.getChildAt(it)) }
            else -> null
        }
        render()
        val disclosure = ui.onNodeWithTag("button.outliner.collapse.parent")
        val rowEnd = disclosure.getUnclippedBoundsInRoot().right
        for (type in listOf("iframe", "video")) {
            ui.runOnIdle {
                filter.applyJson(requireNotNull(bridge).applySnapshot(embedSnapshot(type)))
            }
            val media = ui.onNodeWithTag("media.webview.loaded", useUnmergedTree = true)
            media.assertIsDisplayed()
            disclosure.assertIsDisplayed()
            val buttonBounds = disclosure.getUnclippedBoundsInRoot()
            assertTrue("The $type disclosure ends at the row edge",
                buttonBounds.right in (rowEnd - 1.dp)..(rowEnd + 1.dp))
            val webView = ui.runOnIdle {
                requireNotNull(WindowInspector.getGlobalWindowViews().firstNotNullOfOrNull(::findWebView))
                    .also { it.loadDataWithBaseURL(null, """
                        <meta name="viewport" content="width=device-width, initial-scale=1">
                        <title>Wide $type fixture</title>
                        <body style="margin:0;background:teal">
                          <video controls width="1600" height="180"></video>
                        </body>
                    """.trimIndent(), "text/html", "UTF-8", null) }
            }
            ui.waitUntil(5_000) { ui.runOnIdle { webView.title == "Wide $type fixture" } }
            assertTrue("The $type leaves room for the disclosure",
                media.getUnclippedBoundsInRoot().right <= buttonBounds.left + 1.dp)
            disclosure.performTouchInput { click(center) }
            ui.runOnIdle {
                assertTrue(events.filterIsInstance<LuiEvent.Extension>().any { it.name == "collapse" })
                events.clear()
                filter.applyJson(requireNotNull(bridge).applySnapshot(embedSnapshot(type, collapsed = true)))
            }
            ui.onNodeWithText("Child note").assertDoesNotExist()
            disclosure.assertIsDisplayed()
        }
    }

    @Test fun taskDatePropertiesAlignWithBlockText() {
        render()
        for (variant in 0..3) {
            ui.runOnIdle { filter.applyJson(requireNotNull(bridge).applySnapshot(
                snapshot(priority = variant and 1 != 0, status = variant and 2 != 0, dates = true))) }
            val rows = listOf("parent" to "Parent note", "child" to "Child note")
            for ((id, text) in rows) {
                val label = ui.onNodeWithTag("property.label.$id.logseq.property/scheduled", useUnmergedTree = true)
                    .getUnclippedBoundsInRoot()
                if (id != "parent" || variant and 2 == 0) {
                    val title = ui.onNodeWithText(text).getUnclippedBoundsInRoot()
                    assertEquals("Task dates follow the text edge for variant $variant, $id", title.left.value, label.left.value, 1f)
                } else {
                    // The 16dp date glyph is centered on the 24dp status control.
                    val status = ui.onNodeWithTag("button.block-task-status", useUnmergedTree = true)
                        .getUnclippedBoundsInRoot()
                    assertEquals("Task dates align with the status control for variant $variant, $id",
                        ((status.left + status.right) / 2).value, ((label.left + label.right) / 2).value, 1f)
                }
                val deadline = ui.onNodeWithTag("property.label.$id.logseq.property/deadline", useUnmergedTree = true)
                    .getUnclippedBoundsInRoot()
                assertEquals("Scheduled and deadline share one line", ((label.top + label.bottom) / 2).value, ((deadline.top + deadline.bottom) / 2).value, 1f)
            }
            val guide = ui.onNodeWithTag("outliner.metadata.guides.parent").captureToImage().asAndroidBitmap()
            val x = with(ui.density) { 12.dp.roundToPx() }
            val reference = guide.getPixel(0, guide.height / 2)
            for (y in 0 until guide.height) {
                assertTrue("The child guide spans the entire metadata region", guide.getPixel(x, y) != reference)
            }
        }
    }

    @Test fun compactBulletsKeepNativeTouchTargetsAndOneZoomAction() {
        render()
        val zoom = ui.onNodeWithTag("button.outliner.zoom.parent.Parent note")
        zoom.assertIsDisplayed().assertTouchWidthIsEqualTo(48.dp).assertTouchHeightIsEqualTo(48.dp)
        val bullet = zoom.getUnclippedBoundsInRoot()
        val journal = ui.onNodeWithTag("list.outliner")
        val viewport = journal.getUnclippedBoundsInRoot()
        ui.runOnIdle { events.clear() }
        journal.performTouchInput {
            click(Offset(
                (bullet.left - viewport.left - 4.dp).toPx(),
                ((bullet.top + bullet.bottom) / 2 - viewport.top).toPx(),
            ))
        }
        ui.runOnIdle {
            assertEquals(listOf("parent"), events.filterIsInstance<LuiEvent.Extension>()
                .filter { it.name == "open-node" }.map { it.values["uuid"] })
        }
    }
}
