package com.structurezones.alarm

/** One line or label of a drawing. Times in UTC seconds, styles and anchors as in MT5. */
data class Line(val t1: Long, val p1: Double, val t2: Long, val p2: Double, val style: Int, val color: String)

data class Label(val time: Long, val price: Double, val text: String, val anchor: Int, val color: String)

class Drawing(val lines: List<Line>, val labels: List<Label>)
