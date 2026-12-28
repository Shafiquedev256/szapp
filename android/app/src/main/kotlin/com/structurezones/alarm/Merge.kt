package com.structurezones.alarm

/** One line or label in the EA's drawing format. Times in UTC seconds, styles and anchors as in MT5. */
data class Line(val t1: Long, val p1: Double, val t2: Long, val p2: Double, val style: Int, val color: String)

data class Label(val time: Long, val price: Double, val text: String, val anchor: Int, val color: String)

class Drawing(val lines: List<Line>, val labels: List<Label>)

/** Keeps what the EA drew and adds the phone's own markings after its last swing and last break. */
object Merge {
    private const val BULL = "#1E90FF"
    private const val BEAR = "#FF6347"
    private const val GRAY = "#808080"
    private val swingNames = setOf("HH", "HL", "LH", "LL", "iHH", "iHL", "iLH", "iLL")
    private val breakNames = setOf("BOS", "MSS", "iBOS", "iMSS")

    fun continueFrom(ea: Drawing, bars: List<Bar>): Drawing {
        val marks = Structure.run(bars)
        if (marks.swings.isEmpty()) return ea
        val eaSwing = ea.labels.filter { it.text.trim() in swingNames }.maxByOrNull { it.time }
        val swingCut = eaSwing?.time ?: 0L
        val breakCut = ea.labels.filter { it.text.trim() in breakNames }.maxOfOrNull { it.time } ?: 0L

        // Flat lines are BOS / MSS levels. A sloped line past the last swing is the EA's unfinished leg.
        val lines = ea.lines.filter { it.p1 == it.p2 || it.t2 <= swingCut }.toMutableList()
        val labels = ea.labels.filterNot { it.text.startsWith("Strong") || it.text.startsWith("Weak") }.toMutableList()

        var from = eaSwing?.let { it.time to it.price }
        var lastHigh: Boolean? = null
        for (s in marks.swings.filter { it.label.isNotEmpty() && it.time > swingCut }) {
            from?.let { lines += Line(it.first, it.second, s.time, s.price, 2, GRAY) }
            val up = s.label == "HH" || s.label == "HL"
            labels += Label(s.time, s.price, s.label, if (s.isHigh) 3 else 7, if (up) BULL else BEAR)
            from = s.time to s.price
            lastHigh = s.isHigh
        }
        for (b in marks.breaks.filter { it.time > breakCut }) {
            val color = if (b.dir == Structure.UP) BULL else BEAR
            lines += Line(b.levelTime, b.level, b.time, b.level, if (b.mss) 3 else 2, color)
            labels += Label(b.time, b.level, if (b.mss) "MSS" else "BOS", if (b.dir == Structure.UP) 4 else 6, color)
        }

        // The leg still in progress, to the furthest price since the last swing.
        from?.let { start ->
            val wasHigh = lastHigh ?: (eaSwing?.text?.trim()?.removePrefix("i") in setOf("HH", "LH"))
            val after = bars.filter { it.time > start.first }
            val end = if (wasHigh) after.minByOrNull { it.low } else after.maxByOrNull { it.high }
            end?.let { lines += Line(start.first, start.second, it.time, if (wasHigh) it.low else it.high, 2, GRAY) }
        }

        val up = marks.trend == Structure.UP
        val color = if (up) BULL else BEAR
        val now = bars.last().time
        val strong = bars[marks.strong]
        val weak = bars[marks.weak]
        labels += Label(now, if (up) strong.low else strong.high, if (up) "Strong Low" else "Strong High",
            if (up) 0 else 2, color)
        labels += Label(now, if (up) weak.high else weak.low, if (up) "Weak High" else "Weak Low",
            if (up) 2 else 0, color)
        return Drawing(lines, labels)
    }
}
