package com.structurezones.alarm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AnchorLogicTest {
    @Test fun readsTheEaReply() {
        val list = AnchorLogic.parse("MSSD1\r\nid|EURUSD|86400|1.1|172800|1.2|0\r\n")!!
        assertEquals(Anchor("EURUSD", 86400, 1.1, 172800, 1.2), list.single())
        assertEquals(Structure.UP, list.single().dir)
        assertNull(AnchorLogic.parse("<html>"))
    }

    @Test fun matchesTheDayAcrossBrokerClocks() {
        val daily = listOf(Bar(75600, 1.0, 1.0, 1.0, 1.0), Bar(162000, 1.0, 1.0, 1.0, 1.0))
        assertEquals(75600L, AnchorLogic.day(daily, 86400)!!.time)
        assertNull(AnchorLogic.day(daily, 900_000))
    }

    @Test fun startsOnTheCandleThatMadePointA() {
        val bars = listOf(Bar(0, 2.0, 3.0, 1.5, 2.0), Bar(14400, 2.0, 3.0, 1.0, 2.0), Bar(86400, 2.0, 3.0, 0.5, 2.0))
        assertEquals(1, AnchorLogic.origin(bars, 0, Structure.UP))
        assertEquals(-1, AnchorLogic.origin(bars, 900_000, Structure.UP))
    }

    @Test fun goesAYearBeforeAnOldPointA() {
        val day = 86_400L
        val now = 2000 * day
        assertEquals(1499 * day, AnchorLogic.historyStart(1500 * day, now))
        assertEquals(135 * day, AnchorLogic.historyStart(500 * day, now))
        assertEquals(135 * day, AnchorLogic.keepFrom(500 * day, now))
        assertEquals(905 * day, AnchorLogic.keepFrom(1500 * day, now))
    }

    @Test fun drawsNothingBeforePointACloses() {
        val bars = listOf(Bar(0, 2.0, 3.0, 1.0, 2.0))
        val a = Anchor("X", 0, 1.0, 86400, 3.0)
        assertTrue(AnchorLogic.draw(bars, 0, 0, 86400, a, 0, 86400).labels.isEmpty())
    }
}
