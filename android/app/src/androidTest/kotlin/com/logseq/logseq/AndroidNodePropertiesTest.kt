package com.logseq.logseq

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.text.AnnotatedString
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.espresso.Espresso.closeSoftKeyboard
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.UiController
import androidx.test.espresso.ViewAction
import androidx.test.espresso.action.ViewActions.click
import androidx.test.espresso.matcher.ViewMatchers.isAssignableFrom
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.ViewMatchers.withId
import androidx.test.platform.app.InstrumentationRegistry
import android.view.View
import android.widget.TimePicker
import org.hamcrest.Matcher
import org.hamcrest.Matchers.allOf
import com.logseq.logseq.runtime.LogseqNativeBridge
import com.logseq.logseq.runtime.LuiPatchFilter
import com.logseq.logseq.runtime.dispatchLuiEvent
import com.logseq.logseq.runtime.logseqIconResolver
import com.logseq.logseq.ui.LogseqTheme
import com.logseq.logseq.ui.extensions.logseqExtensionRegistry
import dev.lui.LuiBackend
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.util.Date

@RunWith(AndroidJUnit4::class)
class AndroidNodePropertiesTest {
    @get:Rule val ui = createComposeRule()
    private lateinit var bridge: LogseqNativeBridge

    @After fun closeBridge() {
        if (::bridge.isInitialized) ui.runOnIdle { bridge.close() }
    }

    private fun mountProperties(properties: JSONArray): LuiPatchFilter {
        val backend = LuiBackend(onEvent = { dispatchLuiEvent(it, bridge) },
            extensions = logseqExtensionRegistry { it }, icons = logseqIconResolver)
        val filter = LuiPatchFilter(backend)
        bridge = LogseqNativeBridge(onPatch = { if (it.isNotEmpty()) filter.applyJson(it) })
        val root = bridge.initialize(authenticationCode = 3)
        val snapshot = JSONObject(InstrumentationRegistry.getInstrumentation().context.assets
            .open("node-properties.json").bufferedReader().use { it.readText() })
        snapshot.getJSONObject("result").getJSONObject("nodeProperties")
            .put("properties", properties)
        filter.applyJson(bridge.applySnapshot(snapshot.toString()))
        bridge.applyHostUpdate("graph-loading", "false").takeIf { it.isNotEmpty() }?.let(filter::applyJson)
        ui.setContent {
            MaterialExpressiveTheme {
                Box(Modifier.fillMaxSize()) { backend.Content(root) }
            }
        }
        return filter
    }

    @Test fun taskDetailsDeadlineOpensTheDateOnlySheet() = assertTaskDateOnlySheet("deadline", "Deadline")

    @Test fun taskDetailsScheduledOpensTheDateOnlySheet() = assertTaskDateOnlySheet("scheduled", "Scheduled")

    private fun assertTaskDateOnlySheet(field: String, title: String) {
        val attr = "logseq.property/$field"
        val property = JSONObject().put("attr", attr).put("title", title)
            .put("kind", "datetime").put("editable", true).put("text", "November 27")
            .put("editorValue", "1795737600000")
        val filter = mountProperties(JSONArray().put(property))
        ui.onNodeWithTag("property.value.page.$attr").performClick()
        ui.runOnIdle {
            val request = generateSequence {
                bridge.takeEffect().takeIf { it.isNotEmpty() }?.let { JSONObject(it).optJSONObject("effect") }
            }.first { it.optString("kind") == "load-property-values" }
            val fields = JSONObject(request.getString("text"))
            assertEquals("taskDates", fields.getString("mode"))
            assertEquals("page", fields.getString("ownerUuid"))
            val column = JSONObject().put("targets", JSONArray().put(
                JSONObject().put("uuid", "page").put(field, 1795737600000L),
            ))
            val values = JSONObject().put("key", fields.getString("key")).put("column", column)
            val response = JSONObject().put("ok", true)
                .put("result", JSONObject().put("propertyValues", values))
            filter.applyJson(bridge.completeEffectWithResponse(request.getLong("id"), response.toString()))
        }
        ui.onNodeWithTag("sheet.task-dates").assertIsDisplayed()
        ui.onNodeWithTag("task-dates.calendar").assertIsDisplayed()
        ui.onNodeWithTag("task-dates.input").assertIsNotFocused()
        ui.onNodeWithTag("view.edit.date.property.page.$attr").assertDoesNotExist()
    }

    @Test fun datetimeCalendarKeepsTheStoredTimeWhenChangingTheDay() {
        val attr = "user.property/StartsAt"
        val original = LocalDate.of(2026, 3, 20).atTime(14, 35).atZone(ZoneId.systemDefault())
        val property = JSONObject().put("attr", attr).put("title", "Starts at")
            .put("kind", "datetime").put("editable", true).put("text", "March 20, 14:35")
            .put("editorValue", original.toInstant().toEpochMilli().toString())
        mountProperties(JSONArray().put(property))
        ui.onNodeWithTag("property.value.page.$attr").performClick()
        val editor = "property.page.$attr"
        ui.onNodeWithTag("view.edit.date.input.$editor").assertIsNotFocused()
        val calendar = hasAnyAncestor(hasTestTag("view.edit.date.$editor"))
        ui.onAllNodes(hasSetTextAction() and calendar, useUnmergedTree = true).assertCountEquals(0)
        ui.onNode(hasText("March 23", substring = true) and calendar, useUnmergedTree = true)
            .performScrollTo().performClick()
        ui.onNodeWithTag("view.edit.save.$editor").performClick()
        ui.runOnIdle {
            val effect = generateSequence {
                bridge.takeEffect().takeIf(String::isNotEmpty)?.let { JSONObject(it).optJSONObject("effect") }
            }.first { it.optString("kind") == "node-property" }
            val expected = original.plusDays(3).toInstant().toEpochMilli().toString()
            assertEquals(expected, JSONObject(effect.getString("text")).getString("value"))
        }
    }

    @Test fun datetimeTimeSelectionPreservesTheDayAndReachesTheBridge() {
        val attr = "user.property/StartsAt"
        val original = LocalDate.of(2026, 3, 20).atTime(14, 35).atZone(ZoneId.systemDefault())
        val property = JSONObject().put("attr", attr).put("title", "Starts at")
            .put("kind", "datetime").put("editable", true).put("text", "March 20, 14:35")
            .put("editorValue", original.toInstant().toEpochMilli().toString())
        mountProperties(JSONArray().put(property))
        ui.onNodeWithTag("property.value.page.$attr").performClick()
        val editor = "property.page.$attr"
        val time = "view.edit.date.$editor.time"
        ui.onNodeWithTag(time).performScrollTo().assertTextEquals(clockText(original.toLocalTime()))
        ui.onNodeWithTag(time).performClick()
        onView(isAssignableFrom(TimePicker::class.java)).perform(setTimePickerTime(9, 15))
        onView(withId(android.R.id.button2)).perform(click())
        ui.onNodeWithTag(time).assertTextEquals(clockText(original.toLocalTime()))
        ui.onNodeWithTag(time).performClick()
        onView(isAssignableFrom(TimePicker::class.java)).perform(setTimePickerTime(9, 15))
        onView(withId(android.R.id.button1)).perform(click())
        ui.onNodeWithTag(time).assertTextEquals(clockText(LocalTime.of(9, 15)))
        ui.onNodeWithTag("view.edit.save.$editor").performClick()
        ui.runOnIdle {
            val effect = generateSequence {
                bridge.takeEffect().takeIf(String::isNotEmpty)?.let { JSONObject(it).optJSONObject("effect") }
            }.first { it.optString("kind") == "node-property" }
            val expected = original.withHour(9).withMinute(15).withSecond(0).withNano(0)
                .toInstant().toEpochMilli().toString()
            assertEquals(expected, JSONObject(effect.getString("text")).getString("value"))
        }
    }

    private fun clockText(time: LocalTime): String {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val instant = LocalDate.now().atTime(time).atZone(ZoneId.systemDefault()).toInstant()
        return android.text.format.DateFormat.getTimeFormat(context).format(Date.from(instant))
    }

    private fun setTimePickerTime(hour: Int, minute: Int): ViewAction = object : ViewAction {
        override fun getConstraints(): Matcher<View> =
            allOf(isAssignableFrom(TimePicker::class.java), isDisplayed())

        override fun getDescription() = "Set the time picker to $hour:$minute"

        override fun perform(uiController: UiController, view: View) {
            (view as TimePicker).hour = hour
            (view as TimePicker).minute = minute
            uiController.loopMainThreadUntilIdle()
        }
    }

    @Test fun historicalDatesCanBeOpenedTypedAndSelected() {
        val backend = LuiBackend(onEvent = { dispatchLuiEvent(it, bridge) },
            extensions = logseqExtensionRegistry { it }, icons = logseqIconResolver)
        val filter = LuiPatchFilter(backend)
        bridge = LogseqNativeBridge(onPatch = { if (it.isNotEmpty()) filter.applyJson(it) })
        val root = bridge.initialize(authenticationCode = 3)
        val snapshot = JSONObject(InstrumentationRegistry.getInstrumentation().context.assets
            .open("node-properties.json").bufferedReader().use { it.readText() })
        val properties = snapshot.getJSONObject("result").getJSONObject("nodeProperties").getJSONArray("properties")
        for (i in 0 until properties.length()) {
            val property = properties.getJSONObject(i)
            if (property.getString("attr") == "user.property/Due") property.put("editorValue", "0044-03-15")
        }
        filter.applyJson(bridge.applySnapshot(snapshot.toString()))
        bridge.applyHostUpdate("graph-loading", "false").takeIf { it.isNotEmpty() }?.let(filter::applyJson)
        ui.setContent { MaterialExpressiveTheme(colorScheme = LogseqTheme.lightScheme, typography = LogseqTheme.typography) {
            Box(Modifier.fillMaxSize()) { backend.Content(root) }
        } }
        ui.onNodeWithTag("properties.expand.page").performClick()
        val editor = "property.page.user.property/Due"
        ui.onNodeWithTag("property.value.page.user.property/Due").performScrollTo().performClick()
        fun input() = ui.onNodeWithTag("view.edit.date.input.$editor")
        input().assertIsNotFocused()
        input().assert(SemanticsMatcher.expectValue(SemanticsProperties.EditableText, AnnotatedString("")))
        val calendar = hasAnyAncestor(hasTestTag("view.edit.date.$editor"))
        ui.onNode(hasText("March 15", substring = true) and calendar, useUnmergedTree = true).performScrollTo().performClick()
        input().assert(SemanticsMatcher.expectValue(SemanticsProperties.EditableText, AnnotatedString("")))
        input().performTextReplacement("2026-10-26")
        closeSoftKeyboard()
        ui.onNode(hasText("October 23", substring = true) and calendar, useUnmergedTree = true).performScrollTo().performClick()
        input().assert(SemanticsMatcher.expectValue(SemanticsProperties.EditableText, AnnotatedString("")))
        input().performTextReplacement("January 1, 2000")
        input().assertTextEquals("January 1, 2000")
        ui.onNode(hasText("January 1,", substring = true) and calendar, useUnmergedTree = true).assertIsDisplayed()
        input().performTextReplacement("not a date")
        ui.onNode(hasText("January 1,", substring = true) and calendar, useUnmergedTree = true).assertIsDisplayed()
        input().performTextReplacement("January 1, 2000")
        input().performTextReplacement("")
        input().assert(SemanticsMatcher.expectValue(SemanticsProperties.EditableText, AnnotatedString("")))
        ui.onNodeWithTag("view.edit.save.$editor").performClick()
        ui.runOnIdle {
            var selected: JSONObject? = null
            repeat(32) {
                val encoded = bridge.takeEffect()
                if (encoded.isNotEmpty()) {
                    val effect = JSONObject(encoded).optJSONObject("effect")
                    if (effect?.optString("kind") == "node-property") selected = JSONObject(effect.getString("text"))
                }
            }
            assertEquals("The previewed date reaches the shared core", "2000-01-01", selected?.getString("value"))
        }
    }

    @Test fun pagePropertiesUseBlocksAndNativeTypedEditors() {
        val backend = LuiBackend(onEvent = { dispatchLuiEvent(it, bridge) },
            extensions = logseqExtensionRegistry { it }, icons = logseqIconResolver)
        val filter = LuiPatchFilter(backend)
        bridge = LogseqNativeBridge(onPatch = { if (it.isNotEmpty()) filter.applyJson(it) })
        val root = bridge.initialize(authenticationCode = 3)
        val snapshot = InstrumentationRegistry.getInstrumentation().context.assets
            .open("node-properties.json").bufferedReader().use { it.readText() }
        filter.applyJson(bridge.applySnapshot(snapshot))
        val settingsPatch = bridge.applyHostUpdate("settings", """{"appearance":"dark","language":"en","spellCheck":true,"autoCorrection":true,"sidebarTabs":[],"baseURL":"https://api.logseq.io","version":"test","revision":"test"}""")
        settingsPatch.takeIf { it.isNotEmpty() }?.let { filter.applyJson(it) }
        bridge.applyHostUpdate("graph-loading", "false").takeIf { it.isNotEmpty() }?.let { filter.applyJson(it) }
        ui.setContent {
            MaterialExpressiveTheme(colorScheme = LogseqTheme.darkScheme, typography = LogseqTheme.typography) {
                CompositionLocalProvider(dev.lui.LocalLuiThemeDark provides true) {
                    Surface(Modifier.fillMaxSize(), color = LogseqTheme.darkScheme.background) { backend.Content(root) }
                }
            }
        }
        ui.onNodeWithText("Summary").assertIsDisplayed()
        ui.onNodeWithTag("outliner.block.text-value").assertIsDisplayed()
        ui.onNodeWithTag("property.inline.page.user.property/Score").assertIsDisplayed()
        ui.onNodeWithText("A very long property name for this project").assertDoesNotExist()
        ui.onNodeWithTag("properties.expand.page").performClick()
        ui.onNodeWithText("A very long property name for this project").assertIsDisplayed()
        val shortLabels = listOf("Assignee", "Reproducible")
        for (attr in shortLabels) {
            val label = ui.onNodeWithTag("property.label.page.user.property/$attr").fetchSemanticsNode().boundsInRoot
            val value = ui.onNodeWithTag("property.value.page.user.property/$attr").fetchSemanticsNode().boundsInRoot
            assertTrue("Short labels remain on one line", label.height < value.height + 1)
            assertTrue("Short labels remain inline", kotlin.math.abs(label.center.y - value.center.y) < 16)
        }
        val referenceTags = listOf("property.value.page.user.property/Assignee",
            "property.value.page.user.property/Assignee.megayu", "property.value.page.user.property/Assignee.tienson")
        val references = referenceTags.map { ui.onNodeWithTag(it).fetchSemanticsNode().boundsInRoot }
        for ((left, right) in references.zipWithNext()) {
            assertTrue("Node values share a row", kotlin.math.abs(left.center.y - right.center.y) < 1)
            assertTrue("Node values retain their order", right.left >= left.right)
        }
        ui.onAllNodesWithText(", ").assertCountEquals(2)
        for (tag in referenceTags) {
            ui.onNodeWithTag(tag).performClick()
            ui.onNodeWithTag("view.edit.sheet.property.page.user.property/Assignee").assertIsDisplayed()
            ui.onNodeWithTag("view.edit.cancel.property.page.user.property/Assignee").performClick()
        }
        val longLabel = ui.onNodeWithTag("property.label.page.user.property/Long").fetchSemanticsNode().boundsInRoot
        val longValue = ui.onNodeWithTag("property.value.page.user.property/Long").fetchSemanticsNode().boundsInRoot
        assertTrue("Long labels place the value on the next line", longValue.top >= longLabel.bottom)
        ui.onNodeWithText("Property breadcrumb must stay hidden").assertDoesNotExist()
        val screen = ui.onRoot().captureToImage().asAndroidBitmap()
        val directory = requireNotNull(InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir("qa"))
        directory.mkdirs()
        directory.resolve("properties-dark.png").outputStream().use {
            screen.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it)
        }
        assertEquals("The property surface follows the Android host dark appearance", LogseqTheme.darkScheme.background.toArgb() and 0xFFFFFF,
            screen.getPixel(10, screen.height / 2) and 0xFFFFFF)
        val bitmap = ui.onNodeWithTag("property.value.page.user.property/Ready").captureToImage().asAndroidBitmap()
        var blue = 0
        for (y in 0 until bitmap.height) for (x in 0 until bitmap.width) {
            val pixel = bitmap.getPixel(x, y)
            val r = android.graphics.Color.red(pixel)
            val g = android.graphics.Color.green(pixel)
            val b = android.graphics.Color.blue(pixel)
            if (b > r + 30 && b > g + 20) blue++
        }
        assertEquals("Property checkboxes must use a subdued foreground", 0, blue)
        ui.onNodeWithTag("property.value.page.user.property/Ready").performClick()
        ui.onNodeWithTag("property.value.page.user.property/Ready").assertIsOff()
        ui.runOnIdle {
            var payload: JSONObject? = null
            repeat(32) {
                val encoded = bridge.takeEffect()
                if (encoded.isNotEmpty()) {
                    val effect = JSONObject(encoded).optJSONObject("effect")
                    if (effect?.optString("kind") == "node-property") payload = JSONObject(effect.getString("text"))
                }
            }
            assertTrue("Property edits must cross the real native bridge", payload != null)
            assertEquals("page", payload!!.getString("blockUuid"))
            assertEquals("user.property/Ready", payload!!.getString("attr"))
            assertEquals("false", payload!!.getString("value"))
        }
        for (attr in listOf("Due", "Deadline")) {
            ui.onNodeWithTag("property.value.page.user.property/$attr").performScrollTo().performClick()
            ui.onNodeWithTag("view.edit.date.property.page.user.property/$attr", useUnmergedTree = true).assertIsDisplayed()
            val input = ui.onNodeWithTag("view.edit.date.input.property.page.user.property/$attr")
            input.assert(SemanticsMatcher.expectValue(SemanticsProperties.EditableText, AnnotatedString("")))
            if (attr == "Deadline") {
                val calendar = hasAnyAncestor(hasTestTag("view.edit.date.property.page.user.property/$attr"))
                input.performTextReplacement("January 1, 2000 at 3:20pm")
                ui.onNode(hasText("January 1,", substring = true) and calendar, useUnmergedTree = true).assertIsDisplayed()
                closeSoftKeyboard()
                ui.onNodeWithTag("view.edit.date.property.page.user.property/$attr.time")
                    .performScrollTo().assertTextEquals(clockText(LocalTime.of(15, 20)))
                input.assertTextEquals("January 1, 2000 at 3:20pm")
                input.performTextReplacement("2026-10-23 15:20")
                closeSoftKeyboard()
            }
            ui.onNodeWithText("October 23", substring = true, useUnmergedTree = true).performScrollTo().performClick()
            ui.onNodeWithTag("view.edit.save.property.page.user.property/$attr").performClick()
            ui.runOnIdle {
                var selected: JSONObject? = null
                repeat(32) {
                    val encoded = bridge.takeEffect()
                    if (encoded.isNotEmpty()) {
                        val effect = JSONObject(encoded).optJSONObject("effect")
                        if (effect?.optString("kind") == "node-property") selected = JSONObject(effect.getString("text"))
                    }
                }
                assertTrue("A native picker submits its selection", selected != null)
                val value = selected!!.getString("value")
                if (attr == "Due") assertEquals("2026-10-23", value)
                else assertEquals(LocalDate.of(2026, 10, 23).atTime(15, 20).atZone(ZoneId.systemDefault())
                    .toInstant().toEpochMilli().toString(), value)
            }
            ui.onNodeWithTag("view.edit.cancel.property.page.user.property/$attr").performClick()
        }
    }
}
