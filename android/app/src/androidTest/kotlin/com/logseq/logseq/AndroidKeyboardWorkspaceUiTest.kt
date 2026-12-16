package com.logseq.logseq

import android.view.KeyEvent
import androidx.compose.ui.platform.LocalView
import com.logseq.logseq.ui.editorShortcuts
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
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
        var query by mutableStateOf("")
        var position by mutableIntStateOf(0)
        var count by mutableIntStateOf(0)
        var focusRevision by mutableIntStateOf(1)
        val steps = mutableListOf<Boolean>()
        var closed = 0

        ui.setContent {
            MaterialTheme {
                Column {
                    DocumentFindBar(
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

        ui.onNodeWithTag("field.document-find.query").performTextInput("delta")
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
