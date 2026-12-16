package com.logseq.logseq

import android.content.Context
import android.content.ContextWrapper
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalCursorBlinkEnabled
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.sp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.logseq.logseq.ui.extensions.EditorCursorDecoration
import com.logseq.logseq.ui.extensions.AndroidCodeBlock
import com.logseq.logseq.ui.extensions.AndroidMath
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Exercise the production decoration around a real state-based editor, with its own focus and scroll. */
@RunWith(AndroidJUnit4::class)
class AndroidEditorAppearanceTest {
    @get:Rule val ui = createComposeRule()
    private var appearance by mutableStateOf(EditorAppearance())
    private var enabled by mutableStateOf(true)
    private lateinit var field: TextFieldState
    private var scrollPosition: () -> Int = { 0 }

    private fun editor(text: String = "Wide emoji 📝 and text", height: Int = 70) {
        field = TextFieldState(text, TextRange(2))
        ui.setContent {
            val interaction = remember { MutableInteractionSource() }
            val scroll = rememberScrollState()
            scrollPosition = { scroll.value }
            var layout by remember { mutableStateOf<TextLayoutResult?>(null) }
            CompositionLocalProvider(LocalCursorBlinkEnabled provides false) {
            Box(Modifier.width(220.dp).height(height.dp).background(Color.White).testTag("cursor.viewport")) {
                BasicTextField(
                    state = field,
                    modifier = Modifier.width(220.dp).height(height.dp).testTag("cursor.editor"),
                    textStyle = TextStyle(color = Color.Black, fontSize = (24 * appearance.scale).sp),
                    cursorBrush = SolidColor(Color.Transparent),
                    interactionSource = interaction,
                    scrollState = scroll,
                    onTextLayout = { getResult -> layout = getResult() },
                    decorator = { inner ->
                        EditorCursorDecoration(field, appearance, { layout }, interaction, scroll,
                            enabled, Color.Magenta, visualOffset = { field.selection.start }, content = inner)
                    },
                )
            }
            }
            Box(Modifier.width(1.dp).height(1.dp).testTag("cursor.focus-sink").focusable())
        }
        ui.waitForIdle()
    }

    private data class Ink(val count: Int, val left: Int, val top: Int, val right: Int, val bottom: Int) {
        val width get() = right - left + 1
        val height get() = bottom - top + 1
    }

    /** Magenta is reserved for the production caret, so text antialiasing cannot satisfy these assertions. */
    private fun ink(): Ink {
        val pixels = ui.onNodeWithTag("cursor.viewport").captureToImage().toPixelMap()
        var count = 0
        var left = pixels.width
        var right = -1
        var top = pixels.height
        var bottom = -1
        for (y in 0 until pixels.height) for (x in 0 until pixels.width) {
            val c = pixels[x, y]
            if (c.red > 0.75f && c.blue > 0.75f && c.green < 0.35f) {
                count++; left = minOf(left, x); right = maxOf(right, x)
                top = minOf(top, y); bottom = maxOf(bottom, y)
            }
        }
        return Ink(count, left, top, right, bottom)
    }

    private fun select(start: Int, end: Int = start) {
        ui.runOnIdle { field.edit { selection = TextRange(start, end) } }
        ui.waitForIdle()
    }

    @Test fun focusedSteadyCaretHasFourDistinctShapesAndDisappearsForSelectionOrDisabledInput() {
        editor()
        assertEquals("Unfocused editor must not paint a caret", 0, ink().count)
        ui.onNodeWithTag("cursor.editor").performClick()
        select(2)
        val bold = ink()
        assertTrue("Default bold steady caret is visible", bold.count > 0)
        ui.runOnIdle { appearance = appearance.copy(cursor = EditorCursorShape.Line) }
        val thin = ink()
        assertTrue("Bold caret is visibly thicker than thin", bold.width >= thin.width * 2)
        ui.runOnIdle { appearance = appearance.copy(cursor = EditorCursorShape.Underline) }
        val underline = ink()
        assertTrue("Underline is horizontal", underline.width > underline.height * 2)
        assertTrue("Underline sits near the bottom of the line", underline.top >= thin.bottom - underline.height - 2)
        ui.runOnIdle { appearance = appearance.copy(cursor = EditorCursorShape.Block) }
        val block = ink()
        assertTrue("Block spans character width and line height", block.width > bold.width && block.height > underline.height * 2)
        select(1, 5)
        assertEquals("Selection suppresses custom caret", 0, ink().count)
        select(2)
        ui.runOnIdle { enabled = false }
        assertEquals("Disabled editor suppresses custom caret", 0, ink().count)
        ui.runOnIdle { enabled = true }
        ui.onNodeWithTag("cursor.focus-sink").performSemanticsAction(SemanticsActions.RequestFocus) { it() }
        ui.onNodeWithTag("cursor.editor").assertIsNotFocused()
        assertEquals("Focus loss suppresses custom caret", 0, ink().count)
    }

    @Test fun wrappedUnicodeAndRtlTextKeepsCaretVisibleWhileEditorScrolls() {
        val text = "📝 wide start אבג العربية\n" + (1..8).joinToString("\n") { "row $it mixed אבג 📝 wrapping words" }
        editor(text, height = 60)
        ui.onNodeWithTag("cursor.editor").performClick()
        for (shape in listOf(EditorCursorShape.Underline, EditorCursorShape.Block)) {
            ui.runOnIdle { appearance = appearance.copy(cursor = shape) }
            for (offset in listOf(0, text.indexOf('א'), text.indexOf('ع'), text.length)) {
                select(offset)
                val caret = ink()
                assertTrue("$shape must remain visible at Unicode offset $offset", caret.count > 0)
                assertTrue("$shape is a bounded character cell at offset $offset", caret.width < 100)
            }
        }
        ui.runOnIdle { assertTrue("Last line requires actual editor scrolling", scrollPosition() > 0) }
        val priorScroll = scrollPosition()
        ui.runOnIdle { appearance = appearance.copy(sizePercent = 200) }
        ui.waitForIdle()
        assertTrue("End caret remains visible after enlarging a long block", ink().count > 0)
        ui.runOnIdle { assertTrue("Enlarging text advances native scroll to keep its end visible", scrollPosition() > priorScroll) }
        assertEquals("Moving the caret never changes Unicode content", text, field.text.toString())
    }

    @Test fun steadyCaretSurvivesTimeAndBlinkCanBeEnabledAndDisabledWithoutLosingSelection() {
        editor()
        ui.onNodeWithTag("cursor.editor").performClick()
        select(2)
        ui.mainClock.autoAdvance = false
        try {
            val steady = ink()
            ui.mainClock.advanceTimeBy(1800)
            assertEquals("Default caret does not blink", steady, ink())
            ui.runOnIdle { appearance = appearance.copy(blink = true) }
            ui.mainClock.advanceTimeByFrame()
            assertTrue("Blink starts with a visible caret", ink().count > 0)
            ui.mainClock.advanceTimeBy(650)
            assertEquals("Blink hides the caret after its visible phase", 0, ink().count)
            ui.runOnIdle { appearance = appearance.copy(blink = false) }
            ui.mainClock.advanceTimeByFrame()
            assertTrue("Turning blink off restores a steady caret", ink().count > 0)
            assertEquals(TextRange(2), field.selection)
        } finally { ui.mainClock.autoAdvance = true }
    }

    @Test fun appearancePreferencesSurviveANewInstanceWithoutTouchingUserPreferences() {
        val base = InstrumentationRegistry.getInstrumentation().targetContext
        val suffix = ".render-test-${System.nanoTime()}"
        val isolated = object : ContextWrapper(base) {
            override fun getSharedPreferences(name: String, mode: Int) = super.getSharedPreferences(name + suffix, mode)
        }
        try {
            val first = EditorAppearancePreferences(isolated)
            assertEquals(EditorAppearance(100, EditorCursorShape.BoldLine, false), first.value)
            val choice = EditorAppearance(170, EditorCursorShape.Block, true, uiPercent = 130)
            first.update(choice)
            assertEquals("A fresh preferences owner loads the user's choices", choice, EditorAppearancePreferences(isolated).value)
            first.update(EditorAppearance(70, EditorCursorShape.Underline, false))
            assertEquals(EditorAppearance(70, EditorCursorShape.Underline, false), EditorAppearancePreferences(isolated).value)
        } finally { base.deleteSharedPreferences("deltos.editor-appearance" + suffix) }
    }

    @Test fun noteSizeEnlargesRenderedMathAndCodeWhileInterfaceTextKeepsItsSize() {
        val formula = "\\frac{x^2+1}{2}"
        val code = "let answer = 42"
        ui.setContent {
            val density = LocalDensity.current
            MaterialTheme {
                CompositionLocalProvider(
                    LocalDensity provides Density(density.density, 1f),
                    LocalEditorAppearance provides appearance,
                ) {
                    Column {
                        Text("Sidebar", modifier = Modifier.testTag("zoom.interface"))
                        AndroidMath(formula)
                        AndroidCodeBlock(code, "swift")
                    }
                }
            }
        }
        ui.waitUntil(10_000) {
            ui.onAllNodesWithContentDescription(formula).fetchSemanticsNodes().size == 1
        }
        val originalMath = ui.onNodeWithContentDescription(formula).fetchSemanticsNode().boundsInRoot
        val originalCode = ui.onNodeWithText(code).fetchSemanticsNode().boundsInRoot
        val originalInterface = ui.onNodeWithTag("zoom.interface").fetchSemanticsNode().boundsInRoot

        ui.runOnIdle { appearance = appearance.copy(sizePercent = 200) }
        ui.waitUntil(10_000) {
            ui.onAllNodesWithContentDescription(formula).fetchSemanticsNodes().singleOrNull()
                ?.boundsInRoot?.height?.let { it > originalMath.height * 1.7f } == true
        }
        val enlargedMath = ui.onNodeWithContentDescription(formula).fetchSemanticsNode().boundsInRoot
        val enlargedCode = ui.onNodeWithText(code).fetchSemanticsNode().boundsInRoot
        val unchangedInterface = ui.onNodeWithTag("zoom.interface").fetchSemanticsNode().boundsInRoot
        assertTrue("Rendered formula grows in both dimensions", enlargedMath.width > originalMath.width * 1.7f && enlargedMath.height > originalMath.height * 1.7f)
        assertTrue("Code text grows with app zoom", enlargedCode.height > originalCode.height * 1.7f)
        assertEquals("Interface text width is independent of app zoom", originalInterface.width, unchangedInterface.width, 0.1f)
        assertEquals("Interface text height is independent of app zoom", originalInterface.height, unchangedInterface.height, 0.1f)
    }
}
