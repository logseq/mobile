package com.logseq.logseq

import android.view.KeyEvent
import androidx.compose.ui.platform.LocalView
import com.logseq.logseq.ui.editorShortcuts
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.logseq.logseq.ui.DeltosEPaperDialog
import com.logseq.logseq.ui.DeltosUiLanguage
import com.logseq.logseq.ui.DocumentFindBar
import com.logseq.logseq.ui.DocumentFindOverlayHost
import com.logseq.logseq.ui.EditorAppearanceDialog
import com.logseq.logseq.ui.LocalAppUnscaledDensity
import com.logseq.logseq.ui.ShortcutHelpDialog
import com.logseq.logseq.ui.documentFindStrings
import com.logseq.logseq.ui.rememberEditorAppearanceStrings
import com.logseq.logseq.ui.rememberScaledAppDensity
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AndroidKeyboardWorkspaceUiTest {
    @get:Rule val ui = createComposeRule()

    @Test fun editorReceivesWindowsAndMacCommandsForwardedByAnInputConnection() {
        val actions = mutableListOf<EditorShortcutAction>()
        lateinit var view: android.view.View
        ui.setContent {
            view = LocalView.current
            Box(Modifier.editorShortcuts { actions.add(it) }) {
                Box(Modifier.size(48.dp).testTag("target").focusable())
            }
        }
        ui.onNodeWithTag("target").performSemanticsAction(SemanticsActions.RequestFocus)
        ui.onNodeWithTag("target").assertIsFocused()
        ui.runOnIdle {
            val cases = listOf(KeyEvent.KEYCODE_F to EditorShortcutAction.Find,
                KeyEvent.KEYCODE_K to EditorShortcutAction.Search,
                KeyEvent.KEYCODE_PLUS to EditorShortcutAction.Increase,
                KeyEvent.KEYCODE_MINUS to EditorShortcutAction.Decrease,
                KeyEvent.KEYCODE_0 to EditorShortcutAction.Reset)
            for (modifier in listOf(KeyEvent.META_META_ON, KeyEvent.META_CTRL_ON)) {
                actions.clear()
                for ((code, _) in cases) {
                    val down = KeyEvent(1, 1, KeyEvent.ACTION_DOWN, code, 0, modifier,
                        android.view.KeyCharacterMap.VIRTUAL_KEYBOARD, 0,
                        KeyEvent.FLAG_SOFT_KEYBOARD, android.view.InputDevice.SOURCE_KEYBOARD)
                    assertTrue(view.dispatchKeyEvent(down))
                    assertTrue(view.dispatchKeyEvent(KeyEvent.changeAction(down, KeyEvent.ACTION_UP)))
                }
                assertEquals(cases.map { it.second }, actions)
            }
        }
    }

    @Test fun uiScalingScalesMainAndDialogTextLinearlyWithoutDoubleScaling() {
        var uiPercent by mutableIntStateOf(100)
        ui.setContent {
            val (unscaled, scaled) = rememberScaledAppDensity(uiPercent)
            CompositionLocalProvider(
                LocalAppUnscaledDensity provides unscaled,
                LocalDensity provides scaled,
            ) {
                MaterialTheme {
                    Column {
                        Text(
                            text = "Workspace chrome",
                            fontSize = 16.sp,
                            modifier = Modifier.testTag("scale.main-text"),
                        )
                        DeltosEPaperDialog(
                            onDismissRequest = {},
                            testTag = "scale.dialog",
                            title = "Scale check",
                            confirmLabel = "Done",
                            onConfirm = {},
                        ) {
                            Text(
                                text = "Dialog sample",
                                fontSize = 16.sp,
                                modifier = Modifier.testTag("scale.dialog-text"),
                            )
                        }
                    }
                }
            }
        }
        ui.waitForIdle()
        val mainAt100 = ui.onNodeWithTag("scale.main-text").fetchSemanticsNode().boundsInRoot
        val dialogAt100 = ui.onNodeWithTag("scale.dialog-text").fetchSemanticsNode().boundsInRoot

        ui.runOnIdle { uiPercent = 150 }
        ui.waitForIdle()
        val mainAt150 = ui.onNodeWithTag("scale.main-text").fetchSemanticsNode().boundsInRoot
        val dialogAt150 = ui.onNodeWithTag("scale.dialog-text").fetchSemanticsNode().boundsInRoot

        val mainRatio = mainAt150.height / mainAt100.height
        val dialogRatio = dialogAt150.height / dialogAt100.height
        assertTrue("Main text should scale linearly (~1.5x, not 2.25x), got $mainRatio", mainRatio in 1.35f..1.65f)
        assertTrue("Dialog text should scale linearly (~1.5x, not 2.25x), got $dialogRatio", dialogRatio in 1.35f..1.65f)
    }

    @Test fun editorAppearanceDialogControlsTextAndUiScaleIndependently() {
        var appearance by mutableStateOf(EditorAppearance())
        var shortcutsOpened = 0
        ui.setContent {
            MaterialTheme {
                val strings = rememberEditorAppearanceStrings("en")
                EditorAppearanceDialog(
                    value = appearance,
                    strings = strings,
                    onUpdate = { appearance = it },
                    onOpenShortcuts = { shortcutsOpened++ },
                    onDismiss = {},
                )
            }
        }
        ui.waitForIdle()
        ui.onNodeWithTag("label.editor-size").assertTextEquals("100%")
        ui.onNodeWithTag("label.ui-scale").assertTextEquals("100%")

        ui.onNodeWithTag("button.editor-size.increase").performScrollTo().performClick()
        ui.waitForIdle()
        assertEquals(110, appearance.sizePercent)
        assertEquals(100, appearance.uiPercent)
        ui.onNodeWithTag("label.editor-size").assertTextEquals("110%")
        ui.onNodeWithTag("label.ui-scale").assertTextEquals("100%")

        ui.onNodeWithTag("button.ui-scale.increase").performScrollTo().performClick()
        ui.waitForIdle()
        assertEquals(110, appearance.sizePercent)
        assertEquals(110, appearance.uiPercent)
        ui.onNodeWithTag("label.ui-scale").assertTextEquals("110%")

        ui.onNodeWithTag("button.ui-scale.reset").performScrollTo().performClick()
        ui.waitForIdle()
        assertEquals(110, appearance.sizePercent)
        assertEquals(100, appearance.uiPercent)

        ui.onNodeWithTag("button.editor-appearance.shortcuts").performClick()
        ui.waitForIdle()
        assertEquals(1, shortcutsOpened)
    }

    @Test fun documentFindBarHandlesQuerySteppingEscapeAndRefocus() {
        lateinit var view: android.view.View
        var query by mutableStateOf("")
        var position by mutableIntStateOf(0)
        var count by mutableIntStateOf(0)
        var focusRevision by mutableIntStateOf(1)
        val steps = mutableListOf<Boolean>()
        var closed = 0

        ui.setContent {
            view = LocalView.current
            MaterialTheme {
                Column {
                    DocumentFindBar(
                        modifier = Modifier.width(320.dp),
                        query = query,
                        position = position,
                        count = count,
                        focusRevision = focusRevision,
                        strings = documentFindStrings(DeltosUiLanguage.En),
                        onQueryChange = { next ->
                            query = next
                            if (next == "delta") {
                                position = 2
                                count = 5
                            } else {
                                position = 0
                                count = 0
                            }
                        },
                        onStep = { backwards -> steps.add(backwards) },
                        onClose = { closed++ },
                    )
                    Box(Modifier.size(16.dp).testTag("find.focus-sink").focusable())
                }
            }
        }
        ui.waitForIdle()
        ui.onNodeWithTag("field.document-find.query").assertIsFocused()

        ui.onNodeWithTag("field.document-find.query").performTextInput("d")
        ui.onNodeWithTag("field.document-find.query").performTextInput("elta")
        ui.waitForIdle()
        ui.onNodeWithTag("label.document-find.count").assertTextEquals("2 / 5")

        ui.onNodeWithTag("field.document-find.query").performKeyInput { pressKey(Key.Enter) }
        ui.onNodeWithTag("field.document-find.query").performKeyInput {
            keyDown(Key.ShiftLeft)
            pressKey(Key.Enter)
            keyUp(Key.ShiftLeft)
        }
        ui.waitForIdle()
        assertEquals(listOf(false, true), steps)

        ui.runOnIdle {
            val down = KeyEvent(1L, 1L, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER, 0,
                KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON)
            assertTrue(view.dispatchKeyEventPreIme(down))
            assertTrue(view.dispatchKeyEventPreIme(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER)))
            assertTrue(!view.dispatchKeyEventPreIme(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER)))
        }
        assertEquals("delta", query)
        assertEquals(listOf(false, true, true), steps)

        ui.onNodeWithTag("find.focus-sink").performSemanticsAction(SemanticsActions.RequestFocus) { it() }
        ui.waitForIdle()
        ui.onNodeWithTag("field.document-find.query").assertIsNotFocused()

        ui.runOnIdle { focusRevision++ }
        ui.waitForIdle()
        ui.onNodeWithTag("field.document-find.query").assertIsFocused()

        ui.onNodeWithTag("field.document-find.query").performKeyInput { pressKey(Key.Escape) }
        ui.waitForIdle()
        assertEquals(1, closed)
    }

    @Test fun floatingDocumentFindPreservesDocumentBoundsAndScrollAcrossOpenInputAndClose() {
        var findVisible by mutableStateOf(false)
        var query by mutableStateOf("")
        var position by mutableIntStateOf(0)
        var count by mutableIntStateOf(0)
        var focusRevision by mutableIntStateOf(0)
        val steps = mutableListOf<Boolean>()
        var scrollOffset = { 0 }

        ui.setContent {
            MaterialTheme {
                val scroll = rememberScrollState()
                scrollOffset = { scroll.value }
                LaunchedEffect(Unit) { scroll.scrollTo(120) }
                DocumentFindOverlayHost(
                    findVisible = findVisible,
                    query = query,
                    position = position,
                    count = count,
                    focusRevision = focusRevision,
                    strings = documentFindStrings(DeltosUiLanguage.En),
                    onQueryChange = { next ->
                        query = next
                        if (next == "block") {
                            position = 1
                            count = 3
                        } else {
                            position = 0
                            count = 0
                        }
                    },
                    onStep = { steps.add(it) },
                    onClose = {
                        findVisible = false
                        query = ""
                        position = 0
                        count = 0
                    },
                    modifier = Modifier.size(width = 480.dp, height = 320.dp).testTag("doc.host"),
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .verticalScroll(scroll)
                            .testTag("doc.viewport"),
                    ) {
                        for (index in 1..20) {
                            Text(
                                text = "Document block $index",
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(40.dp)
                                    .testTag("doc.row.$index"),
                            )
                        }
                    }
                }
            }
        }
        ui.waitForIdle()
        val hostBefore = ui.onNodeWithTag("doc.host").fetchSemanticsNode().boundsInRoot
        val viewportBefore = ui.onNodeWithTag("doc.viewport").fetchSemanticsNode().boundsInRoot
        val rowBefore = ui.onNodeWithTag("doc.row.6").fetchSemanticsNode().boundsInRoot
        val scrollBefore = scrollOffset()
        assertTrue("Document should be scrolled before opening find", scrollBefore > 0)

        ui.runOnIdle {
            findVisible = true
            focusRevision++
        }
        ui.waitForIdle()
        ui.onNodeWithTag("bar.document-find").assertIsDisplayed()
        ui.onNodeWithTag("field.document-find.query").assertIsFocused()

        val barBounds = ui.onNodeWithTag("bar.document-find").fetchSemanticsNode().boundsInRoot
        assertTrue("Floating find stays compact inside host width", barBounds.width < hostBefore.width)
        assertTrue("Floating find stays inside host bounds", barBounds.right <= hostBefore.right + 1f && barBounds.top >= hostBefore.top - 1f)
        assertEquals("Opening find must not move or resize document viewport", viewportBefore, ui.onNodeWithTag("doc.viewport").fetchSemanticsNode().boundsInRoot)
        assertEquals("Opening find must not shift visible document rows", rowBefore, ui.onNodeWithTag("doc.row.6").fetchSemanticsNode().boundsInRoot)
        assertEquals("Opening find must not alter scroll position", scrollBefore, scrollOffset())

        ui.onNodeWithTag("field.document-find.query").performTextInput("block")
        ui.waitForIdle()
        ui.onNodeWithTag("label.document-find.count").assertTextEquals("1 / 3")
        ui.onNodeWithTag("field.document-find.query").performKeyInput { pressKey(Key.Enter) }
        ui.waitForIdle()
        assertEquals(listOf(false), steps)

        ui.onNodeWithTag("field.document-find.query").performKeyInput { pressKey(Key.Escape) }
        ui.waitForIdle()
        assertEquals(0, ui.onAllNodesWithTag("bar.document-find").fetchSemanticsNodes().size)
        assertEquals("Closing find must keep document viewport unchanged", viewportBefore, ui.onNodeWithTag("doc.viewport").fetchSemanticsNode().boundsInRoot)
        assertEquals("Closing find must keep visible document rows unchanged", rowBefore, ui.onNodeWithTag("doc.row.6").fetchSemanticsNode().boundsInRoot)
        assertEquals("Closing find must keep scroll position unchanged", scrollBefore, scrollOffset())
    }

    @Test fun floatingDocumentFindMovesBelowOverlappingTopMatchWithoutShiftingDocument() {
        var matchBounds by mutableStateOf<Rect?>(null)
        var hostHeight by mutableStateOf(320.dp)

        ui.setContent {
            MaterialTheme {
                DocumentFindOverlayHost(
                    findVisible = true,
                    query = "alpha",
                    position = 1,
                    count = 4,
                    focusRevision = 1,
                    strings = documentFindStrings(DeltosUiLanguage.En),
                    onQueryChange = {},
                    onStep = {},
                    onClose = {},
                    matchBoundsInRoot = matchBounds,
                    modifier = Modifier.size(width = 280.dp, height = hostHeight).testTag("avoid.host"),
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .verticalScroll(rememberScrollState())
                            .testTag("avoid.viewport"),
                    ) {
                        for (index in 1..12) {
                            Text(
                                text = "Top match row $index",
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(36.dp)
                                    .testTag("avoid.row.$index"),
                            )
                        }
                    }
                }
            }
        }
        ui.waitForIdle()
        val hostBounds = ui.onNodeWithTag("avoid.host").fetchSemanticsNode().boundsInRoot
        val viewportBefore = ui.onNodeWithTag("avoid.viewport").fetchSemanticsNode().boundsInRoot
        val topRowBounds = ui.onNodeWithTag("avoid.row.1").fetchSemanticsNode().boundsInRoot
        val lowerRowBounds = ui.onNodeWithTag("avoid.row.6").fetchSemanticsNode().boundsInRoot
        val restingCardBounds = ui.onNodeWithTag("bar.document-find").fetchSemanticsNode().boundsInRoot

        ui.runOnIdle { matchBounds = topRowBounds }
        ui.waitForIdle()
        val shiftedCardBounds = ui.onNodeWithTag("bar.document-find").fetchSemanticsNode().boundsInRoot
        assertTrue(
            "Floating find card must move below overlapping top match (card top=${shiftedCardBounds.top}, match bottom=${topRowBounds.bottom})",
            shiftedCardBounds.top >= topRowBounds.bottom,
        )
        assertTrue(
            "Shifted find card must stay within host bottom bounds",
            shiftedCardBounds.bottom <= hostBounds.bottom + 1f,
        )
        assertEquals("Viewport must not move when find card dodges a match", viewportBefore, ui.onNodeWithTag("avoid.viewport").fetchSemanticsNode().boundsInRoot)
        assertEquals("Matched row must not move when find card dodges it", topRowBounds, ui.onNodeWithTag("avoid.row.1").fetchSemanticsNode().boundsInRoot)

        // Ensure zero feedback oscillation on subsequent frames
        ui.waitForIdle()
        assertEquals(shiftedCardBounds, ui.onNodeWithTag("bar.document-find").fetchSemanticsNode().boundsInRoot)

        // When match moves away from default top-end region, card returns to resting position
        ui.runOnIdle { matchBounds = lowerRowBounds }
        ui.waitForIdle()
        assertEquals(restingCardBounds, ui.onNodeWithTag("bar.document-find").fetchSemanticsNode().boundsInRoot)

        // On a very short host, shifted card clamps cleanly inside host vertical bounds
        ui.runOnIdle {
            hostHeight = 130.dp
            matchBounds = topRowBounds
        }
        ui.waitForIdle()
        val shortHostBounds = ui.onNodeWithTag("avoid.host").fetchSemanticsNode().boundsInRoot
        val clampedCardBounds = ui.onNodeWithTag("bar.document-find").fetchSemanticsNode().boundsInRoot
        assertTrue(
            "Clamped card must stay within short host bounds (${clampedCardBounds.bottom} <= ${shortHostBounds.bottom})",
            clampedCardBounds.bottom <= shortHostBounds.bottom + 1f && clampedCardBounds.top >= shortHostBounds.top - 1f,
        )
    }

    @Test fun floatingDocumentFindStaysReadableOnCompactScreenWithLongMatchCounts() {
        ui.setContent {
            MaterialTheme {
                DocumentFindOverlayHost(
                    findVisible = true,
                    query = "architecture",
                    position = 1234,
                    count = 5678,
                    focusRevision = 1,
                    strings = documentFindStrings(DeltosUiLanguage.En),
                    onQueryChange = {},
                    onStep = {},
                    onClose = {},
                    modifier = Modifier.size(width = 260.dp, height = 320.dp).testTag("compact.host"),
                ) {
                    Box(Modifier.fillMaxSize())
                }
            }
        }
        ui.waitForIdle()
        val hostBounds = ui.onNodeWithTag("compact.host").fetchSemanticsNode().boundsInRoot
        val cardBounds = ui.onNodeWithTag("bar.document-find").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val fieldBounds = ui.onNodeWithTag("field.document-find.query").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val countBounds = ui.onNodeWithTag("label.document-find.count").assertTextEquals("1234 / 5678").fetchSemanticsNode().boundsInRoot
        val prevBounds = ui.onNodeWithTag("button.document-find.previous").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val nextBounds = ui.onNodeWithTag("button.document-find.next").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val closeBounds = ui.onNodeWithTag("button.document-find.close").assertIsDisplayed().fetchSemanticsNode().boundsInRoot

        assertTrue("Card must fit inside compact host width", cardBounds.left >= hostBounds.left - 1f && cardBounds.right <= hostBounds.right + 1f)
        assertTrue("Query input keeps usable width on compact screen with long count", fieldBounds.width >= cardBounds.width * 0.45f)
        for (control in listOf(countBounds, prevBounds, nextBounds, closeBounds)) {
            assertTrue("Control $control must stay inside card $cardBounds",
                control.left >= cardBounds.left - 1f && control.right <= cardBounds.right + 1f &&
                    control.top >= cardBounds.top - 1f && control.bottom <= cardBounds.bottom + 1f)
        }
        assertTrue("Count badge must sit to the left of navigation buttons without overlapping", countBounds.right <= prevBounds.left + 1f)
    }

    @Test fun shortcutHelpDialogFiltersResetsAndClosesOnEscape() {
        var dismissed = 0
        ui.setContent {
            MaterialTheme {
                ShortcutHelpDialog(
                    language = DeltosUiLanguage.En,
                    onDismiss = { dismissed++ },
                )
            }
        }
        ui.waitForIdle()
        ui.onNodeWithTag("dialog.shortcut-help").assertIsDisplayed()
        ui.onNodeWithTag("field.shortcut-help.search").assertIsFocused()

        ui.onNodeWithTag("field.shortcut-help.search").performTextInput("zzzz-no-match")
        ui.waitForIdle()
        ui.onNodeWithTag("label.shortcut-help.empty").assertIsDisplayed()

        ui.onNodeWithTag("button.shortcut-help.reset-filter").performClick()
        ui.waitForIdle()
        ui.onNodeWithTag("section.shortcut-help.navigation").assertIsDisplayed()

        ui.onNodeWithTag("field.shortcut-help.search").performKeyInput { pressKey(Key.Escape) }
        ui.waitForIdle()
        assertEquals(1, dismissed)
    }
}
