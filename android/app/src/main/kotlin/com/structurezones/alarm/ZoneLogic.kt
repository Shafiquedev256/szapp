package com.structurezones.alarm

/** A confirmation: [setup] is "A" when the broken MSS level is inside the H4 zone, "B" when it is outside. */
data class Confirmation(val setup: String, val mss: Break)

/**
 * H4 zone confirmation on M15: price touches the zone, then M15 makes an MSS in the zone's direction
 * (up for demand, down for supply). The MSS level may be inside or outside the zone, at any distance.
 *
 * Any wick or close beyond the far side of the zone invalidates it.
 */
object ZoneLogic {
    const val M5 = 300L
    const val M15 = 900L
    const val H4 = 14400L

    /**
     * When price first touched the zone: the opening time of that M15 candle, or 0 if it has not.
     * [since] is when the zone was saved, [touchedAt] the EA's touch time if it sent one (0 when unknown).
     */
    fun touch(m15: List<Bar>, dir: Int, top: Double, bottom: Double, since: Long, touchedAt: Long): Long {
        val seen = m15.firstOrNull {
            it.time + M15 > since && if (dir == Structure.UP) it.low <= top else it.high >= bottom
        }?.time ?: 0L
        // The EA watches M5, so its time is moved back to cover the M15 candle that holds the touch.
        val ea = if (touchedAt > 0) touchedAt - touchedAt % M15 - M5 else 0L
        return listOf(seen, ea).filter { it > 0 }.minOrNull() ?: 0L
    }

    /** The newest MSS in the zone's direction on or after the [touched] candle. [breaks] are oldest first. */
    fun confirmation(breaks: List<Break>, dir: Int, top: Double, bottom: Double, touched: Long): Confirmation? {
        if (touched <= 0) return null
        val mss = breaks.lastOrNull { it.mss && it.dir == dir && it.time >= touched } ?: return null
        val inside = if (dir == Structure.UP) mss.level <= top else mss.level >= bottom
        return Confirmation(if (inside) "A" else "B", mss)
    }

    /** True once a candle of length [period] that ended after [since] wicked or closed beyond the far side. */
    fun invalidated(bars: List<Bar>, period: Long, dir: Int, top: Double, bottom: Double, since: Long): Boolean =
        bars.any { it.time + period > since && if (dir == Structure.UP) it.low < bottom else it.high > top }
}
