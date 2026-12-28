package com.structurezones.alarm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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

    @Test fun demandConfirmsOnBodyCloseAboveLowerHigh() {
        val hit = ZoneLogic.confirmation(bars(false), Structure.UP, 135.0, 100.0, 900, 0)
        assertNotNull(hit)
        assertTrue(bars(false).first { it.time == hit!!.time }.close > hit!!.level)
    }

    @Test fun supplyIsTheMirror() {
        val buy = ZoneLogic.confirmation(bars(false), Structure.UP, 135.0, 100.0, 900, 0)!!
        val sell = ZoneLogic.confirmation(bars(true), Structure.DOWN, 200.0, 165.0, 900, 0)!!
        assertEquals(buy.time, sell.time)
    }

    @Test fun lowerHighOutsideTheZoneDoesNotCount() {
        assertNull(ZoneLogic.confirmation(bars(false), Structure.UP, 115.0, 100.0, 900, 0))
    }
}
