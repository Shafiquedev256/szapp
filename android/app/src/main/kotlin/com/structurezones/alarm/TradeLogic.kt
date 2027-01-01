package com.structurezones.alarm

/** Pure rules for watching a taken trade (no Android imports). */
object TradeLogic {
    const val TP = "tp"
    const val SL = "sl"
    const val BOTH = "both"

    /** A buy closes at the bid and a sell at the ask; without that price nothing is decided. */
    fun liveHit(long: Boolean, stop: Double, target: Double, bid: Double?, ask: Double?): String? {
        val price = (if (long) bid else ask) ?: return null
        val side = if (long) 1 else -1
        return when {
            (price - target) * side >= 0 -> TP
            (price - stop) * side <= 0 -> SL
            else -> null
        }
    }

    /** The first candle opening at or after [since] that reached a level, and its open time. */
    fun candleHit(long: Boolean, stop: Double, target: Double, bars: List<Bar>, since: Long): Pair<String, Long>? {
        for (b in bars) {
            if (b.time < since) continue
            val tp = if (long) b.high >= target else b.low <= target
            val sl = if (long) b.low <= stop else b.high >= stop
            if (tp || sl) return (if (tp && sl) BOTH else if (tp) TP else SL) to b.time
        }
        return null
    }

    /**
     * The newest MSS against the trade on a candle of [period] seconds that closed after it was taken,
     * and is newer than the one already reported ([seen], a candle open time).
     */
    fun againstMss(breaks: List<Break>, long: Boolean, takenAt: Long, seen: Long, period: Long): Break? {
        val against = if (long) Structure.DOWN else Structure.UP
        return breaks.lastOrNull { it.mss && it.dir == against && it.time + period > takenAt && it.time > seen }
    }
}
