package com.structurezones.alarm

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PriceLogicTest {
    @Test fun firesOnCrossOrEntry() {
        assertTrue(PriceLogic.hit(-1, 1))
        assertTrue(PriceLogic.hit(null, 0))
        assertFalse(PriceLogic.hit(null, 1))
        assertFalse(PriceLogic.hit(1, 1))
    }
}
