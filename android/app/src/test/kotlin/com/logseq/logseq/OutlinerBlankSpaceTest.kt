package com.logseq.logseq

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import com.logseq.logseq.ui.extensions.blankSpaceTarget
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class OutlinerBlankSpaceTest {
    private fun band(top: Float, bottom: Float = top) = Rect(0f, top, 1000f, bottom)
    private val edges = listOf("first" to "first", "last" to "last")
    private val rows = listOf("first" to band(119f, 172f), "last" to band(384f, 437f))
    private val markers = listOf("start" to band(81f), "start" to band(119f))

    @Test fun upperTitleGapChoosesFirstBlockAndLowerGapChoosesLast() {
        assertEquals("first" to "first", blankSpaceTarget(Offset(900f, 105f), edges, rows, markers))
        assertEquals("last" to "last", blankSpaceTarget(Offset(900f, 818f), edges, rows, markers))
    }

    @Test fun emptyTodayCannotChooseYesterdaysFirstBlock() {
        val yesterday = listOf("yesterday" to band(361f, 414f))
        val boundaries = listOf("start" to band(30f), "start" to band(81f), "start" to band(323f))
        val target = listOf("yesterday" to "first")
        assertNull(blankSpaceTarget(Offset(900f, 150f), target, yesterday, boundaries))
        assertEquals("yesterday" to "first", blankSpaceTarget(Offset(900f, 348f), target, yesterday, boundaries))
    }

    @Test fun referencesBlockBothDirectionsAndTheNextDayEndsThePreviousWritingArea() {
        val boundaries = markers + listOf("stop" to band(500f))
        assertNull(blankSpaceTarget(Offset(900f, 550f), edges, rows, boundaries))
        assertNull(blankSpaceTarget(Offset(900f, 150f), listOf("later" to "first"),
            listOf("later" to band(300f, 350f)), listOf("start" to band(50f), "stop" to band(100f))))
        assertNull(blankSpaceTarget(Offset(900f, 300f), listOf("previous" to "last"),
            listOf("previous" to band(119f, 172f)), listOf("stop" to band(220f))))
    }

    @Test fun existingRowsAndPropertiesRetainTheirOwnHitAreas() {
        assertNull(blankSpaceTarget(Offset(900f, 140f), edges, rows, markers))
        assertNull(blankSpaceTarget(Offset(900f, 100f), edges, rows,
            markers + ("protected" to band(90f, 110f))))
    }

    @Test fun visibleMiddleRowCannotBecomeTheEndOfAVirtualizedNote() {
        assertNull(blankSpaceTarget(Offset(900f, 818f), edges,
            listOf("middle" to band(384f, 437f)), markers))
    }
}
