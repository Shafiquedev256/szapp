package com.structurezones.alarm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LogicTest {
    private fun alert(id: String, at: Long = 100, late: Boolean = false) =
        Alert(id, id, "p1", "EURUSD", "BOS", "bullish", "H1", 1.1, 5, at, late)

    @Test fun neverRingsTwice() {
        val out = Logic.fresh(listOf(alert("a"), alert("a"), alert("b")), setOf("b"), 0)
        assertEquals(listOf("a"), out.map { it.alertId })
    }

    @Test fun ignoresAlertsFromBeforeSwitchOn() {
        assertTrue(Logic.fresh(listOf(alert("old", at = 50)), emptySet(), 60).isEmpty())
    }

    @Test fun respectsSettings() {
        assertFalse(Logic.shouldRing(alert("a"), Rules(setOf("p1"), emptySet(), false)))
        assertFalse(Logic.shouldRing(alert("a"), Rules(emptySet(), setOf("BOS"), false)))
        assertFalse(Logic.shouldRing(alert("a", late = true), Rules(emptySet(), emptySet(), true)))
        assertTrue(Logic.shouldRing(alert("a", late = true), Rules(emptySet(), emptySet(), false)))
    }

    @Test fun manualAlarmRingsOnlyOnItsSide() {
        assertTrue(PriceLogic.reached(1.2, 1.1, "above"))
        assertFalse(PriceLogic.reached(1.0, 1.1, "above"))
        assertTrue(PriceLogic.reached(1.0, 1.1, "below"))
        assertFalse(PriceLogic.reached(1.2, 1.1, "below"))
    }

    @Test fun sinceNeverGoesBeforeSwitchOn() {
        assertEquals(1000L, Logic.since(1000L, 1000L))
    }
}
