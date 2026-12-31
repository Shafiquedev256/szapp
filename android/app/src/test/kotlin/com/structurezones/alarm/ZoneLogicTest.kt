package com.structurezones.alarm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ZoneLogicTest {
    /** A fall into a demand zone, LL, LH, LL, then a close above the LH. */
    private val closes = listOf(150, 144, 138, 139, 140, 133, 126, 134, 143, 136, 128, 129, 130, 123, 116, 124, 133, 126, 118, 119, 120, 113, 106, 128, 150)

    private fun bars(mirror: Boolean): List<Bar> {
        var last = closes.first().toDouble()
        return closes.mapIndexed { i, c ->
            val open = if (mirror) 300 - last else last
            val close = if (mirror) 300.0 - c else c.toDouble()
            last = c.toDouble()
            Bar(900L * (i + 1), open, maxOf(open, close) + 1, minOf(open, close) - 1, close)
        }
    }

    private fun demand(top: Double, bottom: Double) =
        ZoneLogic.confirmation(bars(false), Structure.UP, top, bottom, 900, 0)

    private fun supply(top: Double, bottom: Double) =
        ZoneLogic.confirmation(bars(true), Structure.DOWN, top, bottom, 900, 0)

    @Test fun levelInsideTheZoneIsA() {
        assertEquals("A", demand(135.0, 100.0)?.setup)
        assertEquals("A", supply(200.0, 165.0)?.setup)
    }

    @Test fun levelJustOutsideTheZoneIsB() {
        assertEquals("B", demand(118.0, 100.0)?.setup)
        assertEquals("B", supply(200.0, 182.0)?.setup)
    }

    @Test fun levelFarFromTheZoneDoesNotCount() {
        assertNull(demand(108.0, 100.0))
        assertNull(supply(200.0, 192.0))
    }

    @Test fun wickBeyondTheFarSideInvalidates() {
        // The lowest wick is 105 and the highest mirrored wick is 195.
        assertNull(demand(135.0, 106.0))
        assertNull(supply(194.0, 165.0))
    }
}
