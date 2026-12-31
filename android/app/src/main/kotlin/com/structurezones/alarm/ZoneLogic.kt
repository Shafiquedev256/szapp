package com.structurezones.alarm

/** A confirmation: [setup] is "A" (MSS level inside the H4 zone) or "B" (just outside, after a touch). */
data class Confirmation(val setup: String, val mss: Break)

/**
 * H4 zone confirmation on M15 candles. Demand (dir = UP): LL, LH, LL, then a candle closes above the LH.
 * Supply is the mirror: HH, HL, HH, then a close below the HL.
 *
 * Any wick or close beyond the far side of the zone invalidates it.
 */
object ZoneLogic {
    const val M5 = 300L
    const val M15 = 900L
    const val H4 = 14400L

    /** How far outside the zone a confirmation B level may be, as a multiple of the zone height. */
    const val B_MAX_GAP = 1.0

    /**
     * [m15] closed candles only. [since] is when the zone was saved, [touchedAt] the EA's touch time if it
     * sent one; both in seconds, 0 when unknown.
     */
    fun confirmation(m15: List<Bar>, dir: Int, top: Double, bottom: Double, since: Long, touchedAt: Long): Confirmation? {
        if (invalidated(m15, M15, dir, top, bottom, since)) return null
        // Signed prices (price * dir) let demand and supply share one set of comparisons.
        val near = (if (dir == Structure.UP) top else bottom) * dir
        val start = if (touchedAt > 0) {
            m15.indexOfFirst { it.time > touchedAt - M5 - M15 }
        } else {
            m15.indexOfFirst {
                it.time > since - M15 && (if (dir == Structure.UP) it.low else -it.high) <= near
            }
        }
        if (start < 0) return null
        val breaks = Structure.run(m15).breaks
        for (i in breaks.size - 1 downTo 1) { // newest first
            val mss = breaks[i]
            val before = breaks[i - 1]
            if (!mss.mss || mss.dir != dir) continue
            if (before.mss || before.dir != -dir) continue // no BOS the other way, so no LL-LH-LL
            if (before.levelTime < m15[start].time) continue // pattern began before the touch
            val gap = mss.level * dir - near
            if (gap <= 0) return Confirmation("A", mss)
            if (gap <= (top - bottom) * B_MAX_GAP) return Confirmation("B", mss)
        }
        return null
    }

    /** True once a candle of length [period] that ended after [since] wicked or closed beyond the far side. */
    fun invalidated(bars: List<Bar>, period: Long, dir: Int, top: Double, bottom: Double, since: Long): Boolean =
        bars.any { it.time + period > since && if (dir == Structure.UP) it.low < bottom else it.high > top }
}
