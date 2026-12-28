package com.structurezones.alarm

/**
 * The EA's H4 zone confirmation, on M15 candles. Demand (dir = UP): LL, LH, LL inside the zone, then a
 * candle closes above the LH. Supply is the mirror: HH, HL, HH, then a close below the HL.
 */
object ZoneLogic {
    const val M5 = 300L
    const val M15 = 900L
    const val H4 = 14400L

    /**
     * [m15] closed candles only. [since] is when the zone was saved, [touchedAt] the EA's touch time if it
     * sent one; both in seconds, 0 when unknown.
     */
    fun confirmation(m15: List<Bar>, dir: Int, top: Double, bottom: Double, since: Long, touchedAt: Long): Break? {
        val near = if (dir == Structure.UP) top else bottom
        val start = if (touchedAt > 0) {
            m15.indexOfFirst { it.time > touchedAt - M5 - M15 }
        } else {
            m15.indexOfFirst {
                it.time > since - M15 && (if (dir == Structure.UP) it.low <= near else it.high >= near)
            }
        }
        if (start < 0) return null
        val breaks = Structure.run(m15).breaks
        for (i in breaks.size - 1 downTo 1) { // newest first
            val mss = breaks[i]
            val before = breaks[i - 1]
            if (!mss.mss || mss.dir != dir) continue
            if (before.mss || before.dir != -dir) continue // no BOS the other way, so no LL-LH-LL
            if (before.levelTime < m15[start].time) continue // first LL / HH formed before the touch
            if (mss.level * dir > near * dir) continue // LH / HL is outside the zone
            return mss
        }
        return null
    }

    /** True once an H4 candle that ended after the zone was saved closed through the far side. */
    fun invalidated(h4: List<Bar>, dir: Int, top: Double, bottom: Double, since: Long): Boolean {
        val far = if (dir == Structure.UP) bottom else top
        return h4.any { it.time + H4 > since && it.close * dir < far * dir }
    }
}
