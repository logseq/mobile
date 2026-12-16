package com.logseq.logseq

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.DeviceConfigurationOverride
import androidx.compose.ui.test.FontScale
import androidx.compose.ui.test.WindowSize
import androidx.compose.ui.test.then
import androidx.compose.ui.test.click
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.DpSize
import androidx.test.espresso.Espresso.pressBack
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.logseq.logseq.runtime.EffectDispatch
import com.logseq.logseq.runtime.LogseqNativeBridge
import com.logseq.logseq.runtime.LuiPatchFilter
import com.logseq.logseq.runtime.dispatchLuiEvent
import com.logseq.logseq.runtime.logseqIconResolver
import com.logseq.logseq.ui.LogseqTheme
import com.logseq.logseq.ui.extensions.logseqExtensionRegistry
import dev.lui.LocalLuiSemanticColors
import dev.lui.LuiBackend
import dev.lui.LuiEvent
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import kotlin.math.roundToInt

@RunWith(AndroidJUnit4::class)
class AndroidReviewLayoutTest {
    @get:Rule val ui = createComposeRule()
    private var bridge: LogseqNativeBridge? = null
    private val events = mutableListOf<LuiEvent>()
    private var configuredDensity = 1f
    private var configuredFontScale = 1f

    @After fun closeBridge() { bridge?.let { ui.runOnIdle { it.close() } } }

    private fun app(
        error: String? = null,
        projection: JSONObject? = null,
        hapticFeedback: HapticFeedback? = null,
        configuration: DeviceConfigurationOverride? = null,
        hostSettings: JSONObject? = null,
    ): (JSONObject) -> Unit {
        lateinit var native: LogseqNativeBridge
        val backend = LuiBackend(onEvent = { events.add(it); dispatchLuiEvent(it, native) },
            extensions = logseqExtensionRegistry { it }, icons = logseqIconResolver)
        val filter = LuiPatchFilter(backend)
        native = LogseqNativeBridge(onPatch = { filter.applyJson(it) })
        bridge = native
        val root = native.initialize(authenticationCode = 3)
        val result = JSONObject().put("graphName", "Review graph").put("selectedGraphId", "review-layout")
            .put("isGraphUnlocked", true).put("syncConnected", false).put("outlinerRows", JSONArray())
        if (error != null) result.put("pendingSyncError", error)
        fun applyProjection(update: JSONObject) {
            update.keys().forEach { result.put(it, update.get(it)) }
            filter.applyJson(native.applySnapshot(JSONObject().put("ok", true).put("result", result).toString()))
        }
        applyProjection(projection ?: JSONObject())
        hostSettings?.let { filter.applyJson(native.applyHostUpdate("settings", it.toString())) }
        ui.setContent {
            val content: @Composable () -> Unit = {
                configuredDensity = LocalDensity.current.density
                configuredFontScale = LocalDensity.current.fontScale
                MaterialExpressiveTheme(colorScheme = LogseqTheme.lightScheme, typography = LogseqTheme.typography) {
                    CompositionLocalProvider(LocalHapticFeedback provides (hapticFeedback ?: LocalHapticFeedback.current)) {
                        Box(Modifier.fillMaxSize()) { backend.Content(root) }
                    }
                }
            }
            if (configuration == null) content()
            else DeviceConfigurationOverride(configuration) { content() }
        }
        return ::applyProjection
    }

    private fun settings() {
        app()
        ui.onNodeWithTag("button.sidebar").performClick()
        ui.onNodeWithTag("button.sidebar.settings").performClick()
    }

    private fun graphForm() {
        app()
        ui.onNodeWithTag("button.sidebar").performClick()
        ui.onNodeWithTag("link.sidebar.graphs").performClick()
        ui.onNodeWithTag("button.graph-add").performClick()
    }

    @Test fun completedFlashcardReviewIsCenteredAcrossTheScreen() {
        app(projection = JSONObject().put("flashcardDecks",
            JSONObject().put("completed", true).put("totalCards", 1)))
        ui.onNodeWithTag("button.sidebar").performClick()
        ui.onNodeWithTag("link.sidebar.flashcards").performClick()
        val screen = ui.onNodeWithTag("screen.flashcards").fetchSemanticsNode().boundsInRoot
        val complete = ui.onNodeWithTag("flashcards.complete").fetchSemanticsNode().boundsInRoot
        assertEquals("The completion state is centered on the screen", screen.center.x, complete.center.x, 1f)
    }

    @Test fun flashcardGroupControlsUseTheMainHeader() {
        val groups = JSONArray().put(JSONObject().put("uuid", "project").put("title", "Project cards"))
        fun projection(selected: Any) = JSONObject().put("flashcardDecks",
            JSONObject().put("items", groups).put("selectedUuid", selected))
        val applyProjection = app(projection = projection(JSONObject.NULL))
        ui.onNodeWithTag("button.sidebar").performClick()
        ui.onNodeWithTag("link.sidebar.flashcards").performClick()

        val header = ui.onNodeWithTag("header.main").fetchSemanticsNode().boundsInRoot
        val menu = ui.onNodeWithTag("menu.flashcards.deck")
        val add = ui.onNodeWithTag("button.flashcards.deck.add")
        val menuBounds = menu.fetchSemanticsNode().boundsInRoot
        val addBounds = add.fetchSemanticsNode().boundsInRoot
        assertEquals(header.center.x, menuBounds.center.x, 1f)
        assertTrue(addBounds.left > menuBounds.right && addBounds.bottom <= header.bottom)
        ui.onNodeWithTag("sync.disconnected").assertDoesNotExist()
        ui.onNodeWithTag("button.journal-calendar").assertDoesNotExist()

        fun assertSelection(selected: Any) = ui.runOnIdle {
            val native = checkNotNull(bridge)
            val effect = generateSequence { native.takeEffect().takeIf(String::isNotEmpty) }
                .map { EffectDispatch.decode(it).effect }
                .first { it.kind == "flashcard-deck" }
            val request = JSONObject(effect.text)
            assertEquals("select", request.getString("action"))
            assertEquals(selected, request.get("uuid"))
            applyProjection(projection(selected))
        }

        menu.performClick()
        ui.onNodeWithTag("flashcards.deck.select.project").assertIsDisplayed().performClick()
        assertSelection("project")
        menu.assertTextEquals("Project cards")
        menu.performClick()
        ui.onNodeWithTag("flashcards.deck.select.all").performClick()
        assertSelection(JSONObject.NULL)
        menu.assertTextEquals("All cards")
        add.performClick()
        ui.onNodeWithTag("field.flashcards.deck.name").assertIsDisplayed()
        ui.onNodeWithTag("button.flashcards.deck.cancel").performClick()
        ui.onNodeWithTag("field.flashcards.deck.name").assertDoesNotExist()
    }

    @Test fun graphUnlockFormFillsTheSheetWithEvenInsets() {
        app(projection = JSONObject().put("isGraphEncrypted", true).put("isGraphUnlocked", false))
        val sheet = ui.onNodeWithTag("sheet.graph-unlock").getUnclippedBoundsInRoot()
        val field = ui.onNodeWithTag("field.graph-password").getUnclippedBoundsInRoot()
        assertTrue("The password field has a leading inset", field.left - sheet.left >= 20.dp)
        assertTrue("The password field fills the sheet", sheet.right - field.right <= 32.dp)
        ui.onNodeWithTag("field.graph-password").performClick().performTextInput("local-layout-check")
        ui.onNodeWithTag("button.graph-unlock.cancel").assertIsDisplayed()
        ui.onNodeWithTag("button.graph-unlock").assertIsDisplayed()
    }

    @Test fun sidebarFavoritesAndRecentPagesUseCompactRows() {
        fun pages(prefix: String) = JSONArray().apply {
            repeat(3) { put(JSONObject().put("uuid", "$prefix-$it").put("title", "$prefix $it")) }
        }
        app(projection = JSONObject().put("favorites", pages("favorite")).put("recentPages", pages("recent")))
        ui.onNodeWithTag("button.sidebar").performClick()
        val rowHeight = (48 * configuredDensity).roundToInt()
        val rowGap = (2 * configuredDensity).roundToInt()
        for (prefix in listOf("favorite", "recent")) {
            val first = ui.onNodeWithTag("link.sidebar.page.$prefix-0").fetchSemanticsNode().boundsInRoot
            val second = ui.onNodeWithTag("link.sidebar.page.$prefix-1").fetchSemanticsNode().boundsInRoot
            assertTrue("Adjacent $prefix rows retain a 48 dp row and 2 dp gap rounded to physical pixels",
                second.top - first.top <= rowHeight + rowGap)
            assertTrue("Page rows retain a 48 dp height", first.height >= rowHeight)
        }
    }

    @Test fun sidebarOverlaysTheStationaryPageAndClosesFromTheBackdrop() {
        val hapticEvents = mutableListOf<HapticFeedbackType>()
        app(configuration = DeviceConfigurationOverride.WindowSize(DpSize(320.dp, 640.dp)),
            hapticFeedback = object : HapticFeedback {
            override fun performHapticFeedback(hapticFeedbackType: HapticFeedbackType) {
                hapticEvents.add(hapticFeedbackType)
            }
        })
        val toolbar = ui.onNodeWithTag("header.main", useUnmergedTree = true)
        val initial = toolbar.getUnclippedBoundsInRoot()
        val shellNode = ui.onNodeWithTag("application.shell")
        shellNode.performTouchInput {
            val y = height * 0.55f
            down(Offset(width * 0.08f, y))
            moveTo(Offset(width * 0.26f, y), delayMillis = 450)
        }
        val homeLabel = ui.onNodeWithText("Home", useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertTrue("The sidebar label becomes visible before the gesture reaches its opening threshold", homeLabel.right > 0.dp)
        shellNode.performTouchInput {
            advanceEventTime(200)
            up()
        }
        ui.onNodeWithTag("button.sidebar").assertIsDisplayed()
        ui.runOnIdle { assertTrue("A cancelled swipe is silent", hapticEvents.isEmpty()) }
        shellNode.performTouchInput {
            swipeRight(startX = width * 0.08f, endX = width * 0.78f, durationMillis = 350)
        }
        ui.onNodeWithTag("link.sidebar.home").assertIsDisplayed()
        assertEquals(initial, toolbar.getUnclippedBoundsInRoot())
        shellNode.performTouchInput { click(Offset(width * 0.94f, height * 0.60f)) }
        ui.runOnIdle {
            assertEquals(listOf("open", "close"), events.filterIsInstance<LuiEvent.Extension>()
                .filter { it.identifier == "sidebar-overlay" }.map { it.name })
            assertEquals(listOf(HapticFeedbackType.Confirm, HapticFeedbackType.Confirm), hapticEvents)
        }
        ui.onNodeWithTag("button.sidebar").assertIsDisplayed().performTouchInput { click(center) }
        ui.onNodeWithTag("link.sidebar.home").assertIsDisplayed()
        assertEquals(initial, toolbar.getUnclippedBoundsInRoot())
        val shell = ui.onNodeWithTag("application.shell").getUnclippedBoundsInRoot()
        val settings = ui.onNodeWithTag("button.sidebar.settings").assertIsDisplayed()
        val gear = settings.getUnclippedBoundsInRoot()
        assertTrue("Settings is in the bottom-right corner", shell.right - gear.right <= 24.dp &&
            shell.bottom - gear.bottom <= 24.dp)
        settings.performTouchInput { click(center) }
        ui.onNodeWithTag("screen.settings").assertIsDisplayed()
    }

    @Test fun sidebarScrollsAndDismissesFromThePanelAndBackdrop() {
        val recent = JSONArray().apply {
            repeat(40) { put(JSONObject().put("uuid", "recent-$it").put("title", "Recent page $it")) }
        }
        app(configuration = DeviceConfigurationOverride.WindowSize(DpSize(320.dp, 640.dp)),
            projection = JSONObject().put("recentPages", recent))
        ui.onRoot().performTouchInput {
            swipeRight(startX = width * 0.08f, endX = width * 0.78f, durationMillis = 350)
        }
        val backdrop = ui.onNodeWithTag("button.sidebar.dismiss").assertIsDisplayed()
        val home = ui.onNodeWithTag("link.sidebar.home")
        val settings = ui.onNodeWithTag("button.sidebar.settings")
        val row = ui.onNodeWithTag("link.sidebar.page.recent-0")
        val initialTop = row.getUnclippedBoundsInRoot().top
        val initialHomeTop = home.getUnclippedBoundsInRoot().top
        val initialSettings = settings.getUnclippedBoundsInRoot()
        backdrop.performTouchInput {
            swipe(Offset(centerX, height * 0.70f), Offset(centerX, height * 0.35f), durationMillis = 450)
        }
        val scrolledTop = row.getUnclippedBoundsInRoot().top
        assertTrue("Dragging on the backdrop scrolls the sidebar pages", scrolledTop < initialTop - 48.dp)
        val homeTravel = home.getUnclippedBoundsInRoot().top - initialHomeTop
        assertTrue("Destinations and pages scroll together",
            (homeTravel - (scrolledTop - initialTop)) in (-1).dp..1.dp)
        assertEquals(initialSettings, settings.getUnclippedBoundsInRoot())
        val panelRight = backdrop.fetchSemanticsNode().boundsInRoot.left
        val panelEdge = panelRight - 2f
        ui.onRoot().performTouchInput {
            swipe(Offset(panelEdge, height * 0.30f), Offset(panelEdge, height * 0.65f), durationMillis = 450)
        }
        assertTrue("The panel's right edge also scrolls the sidebar pages",
            row.getUnclippedBoundsInRoot().top > scrolledTop + 48.dp)
        backdrop.performTouchInput {
            swipe(Offset(width * 0.90f, centerY), Offset(width * 0.15f, centerY), durationMillis = 300)
        }
        backdrop.assertIsDisplayed()
        ui.onRoot().performTouchInput {
            swipe(Offset(panelEdge, centerY), Offset(panelRight * 0.15f, centerY), durationMillis = 300)
        }
        backdrop.assertDoesNotExist()
        ui.onNodeWithTag("button.sidebar").assertIsDisplayed().performClick()
        backdrop.assertIsDisplayed()
        ui.onRoot().performTouchInput {
            down(Offset(width * 0.96f, centerY))
            moveTo(Offset(width * 0.52f, centerY), delayMillis = 80)
            advanceEventTime(110)
            moveTo(Offset(width * 0.53f, centerY), delayMillis = 8)
            moveTo(Offset(width * 0.54f, centerY), delayMillis = 8)
            up()
        }
        backdrop.assertDoesNotExist()
        ui.onNodeWithTag("button.sidebar").assertIsDisplayed().performClick()
        backdrop.performTouchInput { click(center) }
        backdrop.assertDoesNotExist()
        ui.onNodeWithTag("button.sidebar").assertIsDisplayed()
    }

    @Test fun sidebarStaysClosedAfterAReleasePositionReversal() {
        app(configuration = DeviceConfigurationOverride.WindowSize(DpSize(320.dp, 640.dp)))
        ui.onNodeWithTag("button.sidebar").performClick()
        val backdrop = ui.onNodeWithTag("button.sidebar.dismiss").assertIsDisplayed()
        val panelWidth = backdrop.fetchSemanticsNode().boundsInRoot.left
        ui.onRoot().performTouchInput {
            val start = width * 0.96f
            val halfway = start - panelWidth / 2
            down(Offset(start, centerY))
            moveTo(Offset(halfway - 3f, centerY), delayMillis = 80)
            moveTo(Offset(halfway + 1f, centerY), delayMillis = 12)
            up()
        }
        backdrop.assertDoesNotExist()
        ui.onNodeWithTag("button.sidebar").assertIsDisplayed().performClick()
        backdrop.assertIsDisplayed()
        ui.onRoot().performTouchInput {
            val start = width * 0.96f
            down(Offset(start, centerY))
            moveTo(Offset(start - panelWidth * 0.65f, centerY), delayMillis = 80)
            moveTo(Offset(start - panelWidth * 0.30f, centerY), delayMillis = 140)
            up()
        }
        backdrop.assertIsDisplayed()
    }

    @Test fun sidebarKeepsClosingWhenATouchInterruptsTheSwipePastHalfway() {
        app(configuration = DeviceConfigurationOverride.WindowSize(DpSize(320.dp, 640.dp)))
        ui.onNodeWithTag("button.sidebar").performClick()
        val backdrop = ui.onNodeWithTag("button.sidebar.dismiss").assertIsDisplayed()
        ui.onRoot().performTouchInput {
            down(Offset(width * 0.96f, centerY))
            moveTo(Offset(width * 0.48f, centerY), delayMillis = 80)
            down(1, Offset(width * 0.75f, centerY))
            up(1)
            up()
        }
        backdrop.assertDoesNotExist()
        ui.onNodeWithTag("button.sidebar").assertIsDisplayed().performClick()
        backdrop.assertIsDisplayed()
        ui.onRoot().performTouchInput {
            down(Offset(width * 0.96f, centerY))
            moveTo(Offset(width * 0.06f, centerY), delayMillis = 80)
        }
        backdrop.assertDoesNotExist()
        ui.onRoot().performTouchInput { cancel() }
        backdrop.assertDoesNotExist()
        ui.onNodeWithTag("button.sidebar").assertIsDisplayed()
    }

    @Test fun graphSwitchIsOnlyInTheJournalsHeader() {
        val graphs = JSONArray()
            .put(JSONObject().put("id", "review-layout").put("name", "Review graph").put("isReady", true))
            .put(JSONObject().put("id", "preparing").put("name", "Preparing graph").put("isReady", false))
        app(projection = JSONObject().put("graphs", graphs),
            configuration = DeviceConfigurationOverride.WindowSize(DpSize(320.dp, 640.dp)))
        val graphSwitch = hasTestTag("button.graph-switch")
        ui.onNode(graphSwitch and hasAnyAncestor(hasTestTag("header.main")))
            .assertIsDisplayed().performTouchInput { click(center) }
        ui.onNodeWithTag("menu.graph.review-layout").assertIsDisplayed()
        ui.onNodeWithTag("menu.graph.preparing").assertIsNotEnabled()
        pressBack()
        ui.onNodeWithTag("button.sidebar").performClick()
        ui.onNode(graphSwitch and hasAnyAncestor(hasTestTag("sidebar.navigation"))).assertDoesNotExist()
        val home = ui.onNodeWithTag("link.sidebar.home")
        val graphsRow = ui.onNodeWithTag("link.sidebar.graphs")
        val flashcards = ui.onNodeWithTag("link.sidebar.flashcards")
        assertTrue(home.getUnclippedBoundsInRoot().top < graphsRow.getUnclippedBoundsInRoot().top)
        assertTrue(graphsRow.getUnclippedBoundsInRoot().top < flashcards.getUnclippedBoundsInRoot().top)
        graphsRow.performClick()
        ui.onNodeWithTag("button.graph-switch").assertDoesNotExist()
        ui.onNodeWithTag("button.sidebar").performClick()
        home.performTouchInput { click(center) }
        ui.onNodeWithTag("pane.journals").assertIsDisplayed()
        ui.onNodeWithTag("button.sidebar.dismiss").assertDoesNotExist()
    }

    @Test fun sidebarSettingsAndRowsSlideTogether() {
        app(configuration = DeviceConfigurationOverride.WindowSize(DpSize(320.dp, 640.dp)))
        val home = ui.onNodeWithTag("link.sidebar.home")
        val settings = ui.onNodeWithTag("button.sidebar.settings")
        ui.mainClock.autoAdvance = false
        try {
            ui.onNodeWithTag("button.sidebar").performClick()
            ui.mainClock.advanceTimeBy(96)
            val movingHome = home.getUnclippedBoundsInRoot().left
            val movingSettings = settings.getUnclippedBoundsInRoot().left
            ui.mainClock.advanceTimeBy(700)
            val homeTravel = home.getUnclippedBoundsInRoot().left - movingHome
            val settingsTravel = settings.getUnclippedBoundsInRoot().left - movingSettings
            assertTrue("The sidebar was in motion when sampled", homeTravel > 1.dp)
            val travelDifference = homeTravel - settingsTravel
            assertTrue("Settings and the sidebar rows travel together", travelDifference >= (-1).dp && travelDifference <= 1.dp)
        } finally {
            ui.mainClock.autoAdvance = true
        }
    }

    @Test fun graphActionsAreVisibleOnFirstOpen() {
        graphForm()
        ui.onNodeWithTag("button.graph-add.cancel").assertIsDisplayed()
        ui.onNodeWithTag("button.graph-add.confirm").assertIsDisplayed()
        ui.onNodeWithText("Add sync graph").assertIsDisplayed()
    }

    @Test fun graphFormKeepsActionsReachableWithTheKeyboard() {
        graphForm()
        ui.onNodeWithTag("field.graph-name").performClick().performTextInput("Unsent review graph")
        ui.onNodeWithTag("button.graph-add.cancel").assertIsDisplayed().performClick()
        ui.onNodeWithTag("field.graph-name").assertDoesNotExist()
    }

    @Test fun graphInputsHaveConsistentHorizontalInsets() {
        graphForm()
        val field = ui.onNodeWithTag("field.graph-name").getUnclippedBoundsInRoot()
        val sheet = ui.onNodeWithTag("layout.graph-create.sheet").getUnclippedBoundsInRoot()
        assertTrue("The graph name field has an inset", field.left - sheet.left >= 16.dp)
        assertTrue("The graph name field fills its content width", sheet.right - field.right <= 32.dp)
    }

    @Test fun settingsHasATitleAndPersistentActions() {
        settings()
        ui.onNodeWithText("Settings").assertIsDisplayed()
        ui.onNodeWithTag("button.connection.cancel").assertIsDisplayed()
        ui.onNodeWithTag("button.connection.apply").assertIsDisplayed()
        val sheet = ui.onNodeWithTag("layout.settings.sheet").getUnclippedBoundsInRoot()
        val apply = ui.onNodeWithTag("button.connection.apply").getUnclippedBoundsInRoot()
        assertTrue("Settings actions align to the trailing inset", sheet.right - apply.right <= 32.dp)
    }

    @Test fun compactGermanSettingsKeepTheirBodyAndFullActionsVisibleAtDoubleFontScale() {
        val settings = JSONObject().put("appearance", "light").put("darkTheme", "black")
            .put("language", "de").put("systemLanguage", "de").put("spellCheck", true)
            .put("autoCorrection", true).put("automaticTaskReminders", false)
            .put("sidebarTabs", JSONArray()).put("baseURL", "https://example.invalid")
            .put("version", "Review").put("revision", "layout-test")
        app(configuration = DeviceConfigurationOverride.WindowSize(DpSize(320.dp, 640.dp))
            then DeviceConfigurationOverride.FontScale(2f), hostSettings = settings)
        ui.onNodeWithTag("button.sidebar").performClick()
        ui.onNodeWithTag("button.sidebar.settings").performClick()
        val sheet = ui.onNodeWithTag("layout.settings.sheet").assertIsDisplayed()
            .fetchSemanticsNode().boundsInRoot
        val widthDp = sheet.width / configuredDensity
        assertTrue("The actual dialog must have compact width, was $widthDp dp", widthDp in 250f..320.5f)
        assertTrue("The actual dialog fits the compact window height", sheet.height / configuredDensity <= 640.5f)
        assertEquals(2f, configuredFontScale, 0.01f)
        ui.onNodeWithTag("layout.settings.general-card").assertIsDisplayed()
        ui.onNodeWithText("Design", useUnmergedTree = true).assertIsDisplayed()
        for ((tag, label) in listOf("button.connection.cancel" to "Abbrechen", "button.connection.apply" to "Anwenden")) {
            val button = ui.onNodeWithTag(tag).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
            assertTrue("$label is fully inside the actual dialog", button.left >= sheet.left - 1f &&
                button.right <= sheet.right + 1f && button.top >= sheet.top - 1f && button.bottom <= sheet.bottom + 1f)
            val layouts = mutableListOf<TextLayoutResult>()
            ui.onNodeWithText(label, useUnmergedTree = true).assertIsDisplayed()
                .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            assertTrue("$label exposes its actual text layout", layouts.isNotEmpty())
            layouts.forEach { layout ->
                assertEquals("$label uses the overridden dialog density", configuredDensity, layout.layoutInput.density.density, 0.01f)
                assertEquals("$label really renders at double font scale", 2f, layout.layoutInput.density.fontScale, 0.01f)
            }
            layouts.forEach { layout ->
                // A centered paragraph can reserve more width than its painted label.
                // Check the actual characters rather than that unused paragraph width.
                val glyphs = layout.layoutInput.text.indices.map(layout::getBoundingBox)
                assertTrue("$label fits its text box ${layout.size}: $glyphs", glyphs.all {
                    it.left >= -0.5f && it.right <= layout.size.width + 0.5f &&
                        it.top >= -0.5f && it.bottom <= layout.size.height + 0.5f
                })
                assertTrue("$label is not clipped vertically or ellipsized",
                    !layout.didOverflowHeight && (0 until layout.lineCount).none(layout::isLineEllipsized))
            }
        }
    }

    @Test fun wideSidebarAndMainContentStaySeparateAndUsable() {
        val graphs = JSONArray().put(JSONObject().put("id", "review-layout").put("name", "Review graph").put("isReady", true))
        app(configuration = DeviceConfigurationOverride.WindowSize(DpSize(800.dp, 640.dp)),
            projection = JSONObject().put("graphs", graphs))
        ui.onNodeWithTag("button.sidebar").performClick()
        val sidebar = ui.onNodeWithTag("sidebar.navigation").assertIsDisplayed()
            .fetchSemanticsNode().boundsInRoot
        val header = ui.onNodeWithTag("header.main").assertIsDisplayed()
            .fetchSemanticsNode().boundsInRoot
        assertTrue("The main header is to the right of the sidebar", header.left >= sidebar.right - 1f)
        assertTrue("Main content retains usable width", header.width / configuredDensity >= 400f)
        ui.onNodeWithTag("link.sidebar.home").performClick()
        ui.onNodeWithTag("sidebar.navigation").assertIsDisplayed()
        ui.onNodeWithTag("button.graph-switch").assertIsDisplayed().performClick()
        ui.onNodeWithTag("menu.graph.review-layout").assertIsDisplayed()
        pressBack()
        ui.onNodeWithTag("sidebar.navigation").performTouchInput {
            swipe(Offset(width * 0.9f, centerY), Offset(width * 0.1f, centerY), durationMillis = 350)
        }
        ui.onNodeWithTag("link.sidebar.home").assertIsNotDisplayed()
        val expandedHeader = ui.onNodeWithTag("header.main").fetchSemanticsNode().boundsInRoot
        assertTrue("Closing the sidebar gives its width back to the main content", expandedHeader.left < header.left - 100f)
        ui.onRoot().performTouchInput {
            swipeRight(startX = width * 0.08f, endX = width * 0.78f, durationMillis = 350)
        }
        ui.onNodeWithTag("link.sidebar.home").assertIsDisplayed()
        val reopenedHeader = ui.onNodeWithTag("header.main").fetchSemanticsNode().boundsInRoot
        assertEquals("Swiping right reopens the sidebar beside the main content", header.left, reopenedHeader.left, 1f)
    }

    @Test fun settingsMenuSelectionSurvivesItsOwnDismissal() {
        settings()
        ui.onNodeWithTag("picker.settings.appearance").performClick()
        ui.onNodeWithText("Dark").performClick()
        ui.onNodeWithTag("picker.settings.appearance.option.dark").assertDoesNotExist()
        ui.onNodeWithText("Dark").assertIsDisplayed()
    }

    @Test fun syncLabelsAndValuesHaveNativeRowSpacing() {
        app("Server unavailable")
        ui.onNodeWithTag("button.journals.more").performClick()
        ui.onNodeWithTag("sync.failed").performClick()
        val label = ui.onNodeWithText("Status", useUnmergedTree = true).getUnclippedBoundsInRoot()
        val value = ui.onNodeWithText("Sync failed", useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertTrue("Sync values must be separated: label=$label value=$value", value.left - label.right >= 16.dp)
    }

    @Test fun settingsSwitchRowsFillTheAvailableWidthAndToggleOnce() {
        settings()
        val spelling = ui.onNodeWithTag("switch.settings.spell-check")
        spelling.performScrollTo().assertWidthIsAtLeast(280.dp).assertIsOn()
        ui.onNodeWithText("Spell check").performClick()
        spelling.assertIsOff()
        val correction = ui.onNodeWithTag("switch.settings.auto-correction")
        correction.performScrollTo().assertWidthIsAtLeast(280.dp).assertIsOn()
        ui.onNodeWithText("Auto-correction").performClick()
        correction.assertIsOff()
    }

    @Test fun longSyncErrorsScrollWithoutHidingActions() {
        app((1..24).joinToString("\n") { "Network error line $it: server is unavailable" })
        ui.onNodeWithTag("button.journals.more").performClick()
        ui.onNodeWithTag("sync.failed").performClick()
        ui.onNodeWithText("Sync status").assertIsDisplayed()
        ui.onNodeWithTag("button.sync-now").assertIsDisplayed()
        ui.onNodeWithTag("button.sync.done").assertIsDisplayed()
        val sheet = ui.onNodeWithTag("form.sync-status").getUnclippedBoundsInRoot()
        val sync = ui.onNodeWithTag("button.sync-now").getUnclippedBoundsInRoot()
        assertTrue("Sync actions align to the trailing inset", sheet.right - sync.right <= 32.dp)
        ui.onNodeWithTag("sync.error").performScrollTo()
        ui.onNodeWithTag("button.sync.done").assertIsDisplayed().performClick()
        ui.onNodeWithTag("sync.error").assertDoesNotExist()
    }

    private fun button(variant: String, dark: Boolean = false, scopedLink: Color? = null, grow: Boolean = false) {
        val backend = LuiBackend(onEvent = { events.add(it) })
        val ops = JSONArray()
        fun node(id: Int, kind: String, parent: Int?, props: Map<String, Any> = emptyMap()) {
            ops.put(JSONObject().put("op", "create-node").put("id", id).put("kind", kind))
            props.forEach { (key, value) -> ops.put(JSONObject().put("op", "set-prop").put("id", id)
                .put("property", key).put("value", value)) }
            if (parent != null) ops.put(JSONObject().put("op", "insert-child").put("parent", parent)
                .put("child", id).put("index", 0))
        }
        node(1, "root", null)
        node(2, "row", 1, mapOf("width" to 300))
        node(3, "button", 2, mapOf("text" to "Themed action", "variant" to variant, "grow" to if (grow) 1 else 0))
        assertTrue(backend.lastError, backend.applyJson(JSONObject().put("generation", 1).put("ops", ops).toString()))
        ui.setContent {
            MaterialExpressiveTheme(colorScheme = if (dark) LogseqTheme.darkScheme else LogseqTheme.lightScheme) {
                CompositionLocalProvider(LocalLuiSemanticColors provides
                    (scopedLink?.let { mapOf("link" to it) } ?: emptyMap())) {
                    Box(Modifier.fillMaxSize()) { backend.Content(1) }
                }
            }
        }
    }

    private fun actionColor(): Color {
        val layouts = mutableListOf<TextLayoutResult>()
        ui.onNodeWithText("Themed action").performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        return layouts.single().layoutInput.style.color
    }

    @Test fun lightActionButtonsUseTheLogseqAccent() {
        button("ghost")
        assertEquals(Color(0xFF1B6898), actionColor())
    }

    @Test fun darkActionButtonsUseTheLogseqAccent() {
        button("ghost", dark = true)
        assertEquals(Color(0xFF9BD3D4), actionColor())
    }

    @Test fun linkButtonsUseTheScopedThemeToken() {
        button("ghost", scopedLink = Color(0xFF235B49))
        assertEquals(Color(0xFF235B49), actionColor())
    }

    @Test fun primaryButtonsFillTheirAllocatedRowSpace() {
        button("primary", grow = true)
        ui.onNodeWithText("Themed action").assertWidthIsAtLeast(290.dp)
    }

    @Test fun tonalButtonsFillTheirAllocatedRowSpace() {
        button("secondary", grow = true)
        ui.onNodeWithText("Themed action").assertWidthIsAtLeast(290.dp)
    }

    @Test fun outlineButtonsFillTheirAllocatedRowSpace() {
        button("outline", grow = true)
        ui.onNodeWithText("Themed action").assertWidthIsAtLeast(290.dp)
    }
}
