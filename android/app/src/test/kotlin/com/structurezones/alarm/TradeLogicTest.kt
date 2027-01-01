package com.structurezones.alarm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TradeLogicTest {
    @Test fun aSellClosesAtTheAsk() {
        assertEquals("sl", TradeLogic.liveHit(false, 110.0, 90.0, 109.8, 110.0))
        assertNull(TradeLogic.liveHit(false, 110.0, 90.0, 90.0, 90.2))
        assertEquals("tp", TradeLogic.liveHit(false, 110.0, 90.0, 89.8, 90.0))
        assertNull(TradeLogic.liveHit(false, 110.0, 90.0, 120.0, null))
    }

    @Test fun aBuyClosesAtTheBid() {
        assertEquals("tp", TradeLogic.liveHit(true, 90.0, 110.0, 110.0, null))
        assertEquals("sl", TradeLogic.liveHit(true, 90.0, 110.0, 89.0, 89.2))
    }

    @Test fun candlesFindTheFirstLevelReached() {
        val bars = listOf(Bar(0, 100.0, 120.0, 100.0, 100.0), Bar(300, 100.0, 105.0, 95.0, 100.0), Bar(600, 100.0, 111.0, 100.0, 110.0))
        assertEquals("tp" to 600L, TradeLogic.candleHit(true, 90.0, 110.0, bars, 300))
        assertEquals("sl" to 300L, TradeLogic.candleHit(true, 96.0, 110.0, bars, 300))
        assertEquals("both" to 0L, TradeLogic.candleHit(true, 100.0, 110.0, bars, 0))
        assertNull(TradeLogic.candleHit(false, 130.0, 90.0, bars, 0))
    }

    @Test fun onlyANewMssAgainstTheTradeCounts() {
        val up = Break(true, Structure.UP, 1.0, 0, 1800)
        val breaks = listOf(up, Break(false, Structure.UP, 1.0, 0, 2700), Break(true, Structure.DOWN, 1.0, 0, 3600))
        assertEquals(up, TradeLogic.againstMss(breaks, false, 2000, 0, 900))
        assertNull(TradeLogic.againstMss(breaks, false, 2700, 0, 900)) // closed before the trade was taken
        assertNull(TradeLogic.againstMss(breaks, false, 2000, 1800, 900)) // already reported
        assertEquals(3600L, TradeLogic.againstMss(breaks, true, 2000, 0, 900)?.time)
    }
}
