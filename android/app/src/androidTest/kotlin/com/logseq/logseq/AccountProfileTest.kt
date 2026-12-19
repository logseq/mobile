package com.logseq.logseq

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import androidx.test.platform.app.InstrumentationRegistry
import com.logseq.logseq.runtime.GraphProfile
import com.logseq.logseq.runtime.GraphProfileActions
import com.logseq.logseq.ui.AccountProfileSheet
import com.logseq.logseq.ui.compressProfilePhoto
import java.util.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class AccountProfileTest {
    @get:Rule val ui = createComposeRule()

    @Test fun clearingNameIsAnExplicitSave() {
        var saved: String? = null
        ui.setContent {
            AccountProfileSheet(
                readProfile = { AccountProfile("Ada Chen", null) },
                updateProfile = { name, _ -> saved = name },
                dismiss = {},
            )
        }
        ui.waitUntil(5_000) { ui.onAllNodesWithTag("field.account.full-name").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithTag("field.account.full-name").performTextReplacement("")
        ui.runOnIdle { assertEquals(null, saved) }
        ui.onNodeWithText("Save").performClick()
        ui.runOnIdle { assertEquals("", saved) }
    }

    @Test fun removingPhotoWorksEvenWhenThePreviewCannotLoad() {
        var saved: ProfilePhotoEdit? = null
        ui.setContent {
            AccountProfileSheet(
                readProfile = { AccountProfile("Ada Chen", "unavailable") },
                updateProfile = { _, photo -> saved = photo },
                dismiss = {},
            )
        }
        ui.waitUntil(5_000) { ui.onAllNodesWithTag("field.account.full-name").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithText("Remove photo").performClick()
        ui.runOnIdle { assertEquals(null, saved) }
        ui.onNodeWithText("Save").performClick()
        ui.runOnIdle { assertEquals(ProfilePhotoEdit.Remove, saved) }
    }

    @Test fun graphEditsLeaveAccountDetailsAlone() {
        var saved: GraphProfile? = null
        ui.setContent {
            AccountProfileSheet(
                readProfile = { AccountProfile(" Ada Chen ", null) },
                updateProfile = { _, _ -> error("Unexpected account change") },
                graphActions = GraphProfileActions(
                    read = { GraphProfile("work", "ada", "", false) },
                    save = { saved = it },
                ),
                dismiss = {},
            )
        }
        ui.waitUntil(5_000) { ui.onAllNodesWithTag("field.account.full-name").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithText("This graph").performClick()
        ui.onNodeWithTag("field.graph.name").performTextReplacement("A. Chen")
        ui.onNodeWithTag("switch.graph.hide-photo").performClick()
        ui.onNodeWithText("Save").performClick()
        ui.runOnIdle { assertEquals(GraphProfile("work", "ada", "A. Chen", true), saved) }
    }

    @Test fun savesEditedNameWithoutReplacingThePhoto() {
        var savedName: String? = null
        ui.setContent {
            AccountProfileSheet(
                readProfile = { AccountProfile("Ada Chen", null) },
                updateProfile = { name, photo ->
                    assertEquals(ProfilePhotoEdit.Unchanged, photo)
                    savedName = name
                },
                dismiss = {},
            )
        }
        val recording = InstrumentationRegistry.getArguments().getString("recordAccountProfile") == "true"
        ui.waitUntil(5_000) { ui.onAllNodesWithTag("field.account.full-name").fetchSemanticsNodes().isNotEmpty() }
        if (recording) Thread.sleep(1700)
        ui.onNodeWithTag("field.account.full-name").performTextReplacement("Ada Lin")
        if (recording) Thread.sleep(1700)
        ui.onNodeWithText("Save").performClick()
        ui.runOnIdle { assertEquals("Ada Lin", savedName) }
    }

    @Test fun usesAndReplacesTheLocallyCachedAvatar() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val url = "https://assets.logseq.com/avatar-cache-test-${java.util.UUID.randomUUID()}.png"
        fun store(color: Int) {
            val bitmap = Bitmap.createBitmap(8, 8, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }
            val bytes = java.io.ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, bytes)
            ProfileAvatarCache.store(context, url, bytes.toByteArray())
        }
        store(android.graphics.Color.BLUE)
        assertEquals(android.graphics.Color.BLUE, ProfileAvatarCache.image(context, url)?.getPixel(0, 0))
        store(android.graphics.Color.RED)
        assertEquals(android.graphics.Color.RED, ProfileAvatarCache.image(context, url)?.getPixel(0, 0))
    }

    @Test fun capsAHighlyDetailedPhotoAndKeepsTheLongestEdgeAt512Pixels() {
        val random = Random(7)
        val width = 1024
        val height = 768
        val pixels = IntArray(width * height) { random.nextInt() or 0xff000000.toInt() }
        val photo = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888)
        val bytes = compressProfilePhoto(photo)
        assertTrue(bytes.size in 1..(128 * 1024))
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        assertEquals(512, decoded.width)
        assertEquals(384, decoded.height)
    }
}
