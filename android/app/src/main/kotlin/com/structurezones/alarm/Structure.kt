package com.structurezones.alarm

/**
 * The EA's market structure (MSSD_Scanner.mq5 v3.00). Pure code (no Android imports).
 * Results are never sent to the server.
 *
 * A swing high is confirmed when a wick breaks the last fractal low before it (CHoCH).
 * BOS / MSS need a candle close. Downtrends are the mirror (signed price space: price * dir).
 */
data class Bar(val time: Long, val open: Double, val high: Double, val low: Double, val close: Double)

/** label: HH, HL, LH or LL; empty for the starting point. */
data class Swing(var time: Long, var price: Double, val isHigh: Boolean, var label: String)

data class Break(val mss: Boolean, val dir: Int, val level: Double, val levelTime: Long, val time: Long)

class Marks(val swings: List<Swing>, val breaks: List<Break>, val trend: Int, val strong: Int, val weak: Int)

object Structure {
    const val UP = 1
    const val DOWN = -1

    private fun sHigh(b: Bar, d: Int) = if (d == UP) b.high else -b.low
    private fun sLow(b: Bar, d: Int) = if (d == UP) b.low else -b.high

    /**
     * For the zone confirmation only, which has no point A: starts from the extreme of the oldest candles.
     * The chart never uses this.
     */
    fun run(bars: List<Bar>): Marks {
        if (bars.size < 3) return Marks(emptyList(), emptyList(), UP, -1, -1)
        val head = bars.subList(0, minOf(50, bars.size))
        val low = head.indices.minBy { head[it].low }
        val high = head.indices.maxBy { head[it].high }
        return if (low <= high) run(bars, low, UP) else run(bars, high, DOWN)
    }

    /** [origin] is the candle that made point A. Pass closed candles only. */
    fun run(bars: List<Bar>, origin: Int, startDir: Int): Marks = Engine(bars, origin, startDir).run()

    private class Engine(private val bars: List<Bar>, private val origin: Int, startDir: Int) {
        private var dir = startDir
        private var pullback = false
        private var extIdx = origin
        private var protIdx = origin
        private var protPrice = sLow(bars[origin], startDir)
        private var pbIdx = origin
        private var level = 0.0
        private var levelIdx = origin
        private var lastHigh = bars[origin].high
        private var lastLow = bars[origin].low
        private val breaks = mutableListOf<Break>()
        private val swings = mutableListOf(
            Swing(bars[origin].time, if (startDir == UP) bars[origin].low else bars[origin].high, startDir == DOWN, "")
        )

        private fun argHigh(from: Int, to: Int, d: Int): Int {
            var best = from
            for (i in from + 1..to) if (sHigh(bars[i], d) > sHigh(bars[best], d)) best = i
            return best
        }

        private fun argLow(from: Int, to: Int, d: Int): Int {
            var best = from
            for (i in from + 1..to) if (sLow(bars[i], d) < sLow(bars[best], d)) best = i
            return best
        }

        private fun addSwing(idx: Int, isHigh: Boolean) {
            val price = if (isHigh) bars[idx].high else bars[idx].low
            val label = if (isHigh) {
                (if (price > lastHigh) "HH" else "LH").also { lastHigh = price }
            } else {
                (if (price > lastLow) "HL" else "LL").also { lastLow = price }
            }
            swings += Swing(bars[idx].time, price, isHigh, label)
        }

        private fun relabelLast() {
            val s = swings.last()
            var prev = if (s.isHigh) bars[origin].high else bars[origin].low
            for (j in swings.size - 2 downTo 1) if (swings[j].isHigh == s.isHigh) {
                prev = swings[j].price
                break
            }
            if (s.isHigh) {
                s.label = if (s.price > prev) "HH" else "LH"
                lastHigh = s.price
            } else {
                s.label = if (s.price > prev) "HL" else "LL"
                lastLow = s.price
            }
        }

        private fun shift(i: Int) {
            val top = argHigh(protIdx, i, dir) // where the reversal leg began
            // If price wicked past the last swing before reversing, end the line on that wick.
            val last = swings.last()
            if (swings.size > 1 && last.isHigh == (dir == UP) && sHigh(bars[top], dir) > last.price * dir) {
                last.time = bars[top].time
                last.price = if (dir == UP) bars[top].high else bars[top].low
                relabelLast()
            }
            val broken = protPrice * dir
            val brokenIdx = protIdx
            dir = -dir
            breaks += Break(true, dir, broken, bars[brokenIdx].time, bars[i].time)
            protIdx = top
            protPrice = sLow(bars[top], dir)
            extIdx = argHigh(top, i, dir)
            pullback = false
        }

        /** Has this candle's wick broken the last fractal low before the extreme? */
        private fun choch(i: Int): Boolean {
            var found = sLow(bars[protIdx], dir)
            var j = minOf(extIdx, i - 2)
            while (j > protIdx) {
                if (sLow(bars[j], dir) < sLow(bars[j - 1], dir) && sLow(bars[j], dir) <= sLow(bars[j + 1], dir)) {
                    found = sLow(bars[j], dir)
                    break
                }
                j--
            }
            return sLow(bars[i], dir) < found
        }

        fun run(): Marks {
            for (i in origin + 1 until bars.size) {
                val close = bars[i].close
                if (!pullback) {
                    if (sHigh(bars[i], dir) > sHigh(bars[extIdx], dir)) extIdx = i
                    val confirmed = i > extIdx && choch(i)
                    val shifted = close * dir < protPrice
                    if (confirmed || shifted) {
                        addSwing(extIdx, dir == UP)
                        pullback = true
                        levelIdx = extIdx
                        level = sHigh(bars[extIdx], dir)
                        pbIdx = if (extIdx < i) argLow(extIdx + 1, i, dir) else i
                    }
                    if (shifted) shift(i)
                    continue
                }
                if (sLow(bars[i], dir) < sLow(bars[pbIdx], dir)) pbIdx = i
                if (close * dir > level) {
                    addSwing(pbIdx, dir != UP)
                    protIdx = pbIdx
                    protPrice = sLow(bars[pbIdx], dir)
                    breaks += Break(false, dir, level * dir, bars[levelIdx].time, bars[i].time)
                    extIdx = argHigh(pbIdx, i, dir)
                    pullback = false
                    continue
                }
                if (close * dir < protPrice) shift(i)
            }
            return Marks(swings, breaks, dir, protIdx, if (pullback) levelIdx else extIdx)
        }
    }
}
