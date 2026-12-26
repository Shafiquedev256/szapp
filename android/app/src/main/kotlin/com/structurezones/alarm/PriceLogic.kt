package com.structurezones.alarm

/** Pure price alarm rules. A single level is a zone with low == high. */
object PriceLogic {
    /** -1 below the zone, 0 inside, 1 above. */
    fun side(price: Double, low: Double, high: Double): Int =
        if (price < low) -1 else if (price > high) 1 else 0

    /** Fires when price is inside the zone, or has jumped from one side to the other. */
    fun hit(last: Int?, now: Int): Boolean = now == 0 || (last != null && last != now)
}
