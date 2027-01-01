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

    private fun confirm(mirror: Boolean, top: Double, bottom: Double, since: Long = 900): Confirmation? {
        val dir = if (mirror) Structure.DOWN else Structure.UP
        val m15 = bars(mirror)
        if (ZoneLogic.invalidated(m15, ZoneLogic.M15, dir, top, bottom, since)) return null
        val touched = ZoneLogic.touch(m15, dir, top, bottom, since, 0)
        return ZoneLogic.confirmation(Structure.run(m15).breaks, dir, top, bottom, touched)
    }

    private fun demand(top: Double, bottom: Double) = confirm(false, top, bottom)

    private fun supply(top: Double, bottom: Double) = confirm(true, top, bottom)

    @Test fun levelInsideTheZoneIsA() {
        assertEquals("A", demand(135.0, 100.0)?.setup)
        assertEquals("A", supply(200.0, 165.0)?.setup)
    }

    @Test fun levelOutsideTheZoneAtAnyDistanceStillConfirms() {
        assertEquals("B", demand(108.0, 100.0)?.setup)
        assertEquals("B", supply(200.0, 192.0)?.setup)
    }

    @Test fun noTouchNoConfirmation() {
        assertNull(demand(100.0, 90.0))
        assertNull(supply(210.0, 200.0))
    }

    @Test fun mssBeforeTheTouchDoesNotCount() {
        val breaks = listOf(Break(true, Structure.UP, 120.0, 900, 1800))
        assertNull(ZoneLogic.confirmation(breaks, Structure.UP, 110.0, 100.0, 2700))
        assertNull(ZoneLogic.confirmation(breaks, Structure.DOWN, 130.0, 110.0, 900))
    }

    @Test fun wickBeyondTheFarSideInvalidates() {
        // The lowest wick is 105 and the highest mirrored wick is 195.
        assertNull(demand(135.0, 106.0))
        assertNull(supply(194.0, 165.0))
    }
}
