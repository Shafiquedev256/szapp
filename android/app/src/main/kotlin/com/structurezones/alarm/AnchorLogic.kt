package com.structurezones.alarm

import kotlin.math.abs

/** A pair's starting points as the EA saved them. Times are MT5 broker server time, in seconds. */
data class Anchor(val symbol: String, val aTime: Long, val aPrice: Double, val bTime: Long, val bPrice: Double) {
    val dir get() = if (bPrice > aPrice) Structure.UP else Structure.DOWN
}

/** Pure rules for starting points and the EA's drawing (no Android imports). */
object AnchorLogic {
    private const val DAY = 86_400L
    private const val BULL = "#1E90FF"
    private const val BEAR = "#FF6347"
    private const val GRAY = "#808080"
    private const val MAX_LABELS = 300
    private const val YEAR = 365 * DAY

    private fun beyondThreeYears(aTime: Long, now: Long) = aTime - DAY < now - CTraderLogic.YEARS_MS / 1000

    /**
     * How far back candles are needed for a point A, in seconds: a day before it, or a full year before it
     * when 3 years of history do not reach it.
     */
    fun historyStart(aTime: Long, now: Long): Long = if (beyondThreeYears(aTime, now)) aTime - YEAR else aTime - DAY

    /** The oldest candle worth keeping: 3 years, or further back for an older point A. */
    fun keepFrom(oldestA: Long?, now: Long): Long =
        if (oldestA != null && beyondThreeYears(oldestA, now)) oldestA - YEAR else now - CTraderLogic.YEARS_MS / 1000

    /** The reply of /api/ea/pairs: "MSSD1", then id|symbol|aTime|aPrice|bTime|bPrice|createdServer. Null if not that. */
    fun parse(reply: String): List<Anchor>? {
        val lines = reply.replace("\r", "").split('\n')
        if (lines.firstOrNull() != "MSSD1") return null
        return lines.drop(1).mapNotNull {
            val f = it.split('|')
            if (f.size < 7) return@mapNotNull null
            Anchor(
                f[1], f[2].toLongOrNull() ?: return@mapNotNull null, f[3].toDoubleOrNull() ?: return@mapNotNull null,
                f[4].toLongOrNull() ?: return@mapNotNull null, f[5].toDoubleOrNull() ?: return@mapNotNull null,
            )
        }
    }

    /**
     * The feed's Daily candle for an MT5 Daily time. The two brokers' clocks differ by some hours,
     * so it is the candle that opens nearest to it.
     */
    fun day(daily: List<Bar>, serverTime: Long): Bar? =
        daily.minByOrNull { abs(it.time - serverTime) }?.takeIf { abs(it.time - serverTime) <= DAY / 2 }

    /** The candle that made point A inside its day (the EA's FindExtremeCandle), or -1. */
    fun origin(bars: List<Bar>, dayOpen: Long, dir: Int): Int {
        var best = -1
        for (i in bars.indices) {
            if (bars[i].time < dayOpen) continue
            if (bars[i].time >= dayOpen + DAY) break
            if (best < 0 || (dir == Structure.UP && bars[i].low < bars[best].low) ||
                (dir == Structure.DOWN && bars[i].high > bars[best].high)
            ) best = i
        }
        return best
    }

    /**
     * The EA's DrawAnalysis for one timeframe. [bars] may end with the forming candle; structure uses the
     * first [closed] only, while the dotted unfinished leg reaches the live price, as in the EA.
     */
    fun draw(bars: List<Bar>, closed: Int, origin: Int, seconds: Long, a: Anchor, dayA: Long, dayB: Long): Drawing {
        val lines = mutableListOf<Line>()
        val labels = mutableListOf<Label>()
        if (origin < 0 || origin >= closed) return Drawing(lines, labels)
        val marks = Structure.run(bars.subList(0, closed), origin, a.dir)
        val s = marks.swings
        for (i in maxOf(1, s.size - MAX_LABELS) until s.size) {
            lines += Line(s[i - 1].time, s[i - 1].price, s[i].time, s[i].price, 2, GRAY)
        }
        val last = s.last()
        val wantHigh = !last.isHigh
        var best: Bar? = null
        for (b in bars) {
            if (b.time < last.time + seconds) continue
            val found = best
            if (found == null || (wantHigh && b.high > found.high) || (!wantHigh && b.low < found.low)) best = b
        }
        best?.let { lines += Line(last.time, last.price, it.time, if (wantHigh) it.high else it.low, 2, GRAY) }

        for (i in maxOf(1, s.size - MAX_LABELS) until s.size) {
            val up = s[i].label == "HH" || s[i].label == "HL"
            labels += Label(s[i].time, s[i].price, s[i].label, if (s[i].isHigh) 3 else 7, if (up) BULL else BEAR)
        }
        for (b in marks.breaks.takeLast(MAX_LABELS)) {
            val color = if (b.dir == Structure.UP) BULL else BEAR
            lines += Line(b.levelTime, b.level, b.time, b.level, if (b.mss) 3 else 2, color)
            labels += Label(b.time, b.level, if (b.mss) "MSS" else "BOS", if (b.dir == Structure.UP) 4 else 6, color)
        }
        if (s.size >= 2 && marks.strong >= 0 && marks.weak >= 0) {
            val up = marks.trend == Structure.UP
            val color = if (up) BULL else BEAR
            val now = bars[closed - 1].time
            val strong = bars[marks.strong]
            val weak = bars[marks.weak]
            labels += Label(now, if (up) strong.low else strong.high, if (up) "Strong Low" else "Strong High",
                if (up) 0 else 2, color)
            labels += Label(now, if (up) weak.high else weak.low, if (up) "Weak High" else "Weak Low",
                if (up) 2 else 0, color)
        }
        labels += Label(dayA, a.aPrice, "[A]", 5, BULL)
        labels += Label(dayB, a.bPrice, "[B]", 1, BULL)
        return Drawing(lines, labels)
    }
}
