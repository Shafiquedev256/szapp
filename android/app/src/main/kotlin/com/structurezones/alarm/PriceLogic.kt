package com.structurezones.alarm

/** Pure price alarm rules. A single level is a zone with low == high. */
object PriceLogic {
    /** -1 below the zone, 0 inside, 1 above. */
    fun side(price: Double, low: Double, high: Double): Int =
        if (price < low) -1 else if (price > high) 1 else 0

    /** Fires when price is inside the zone, or has jumped from one side to the other. */
    fun hit(last: Int?, now: Int): Boolean = now == 0 || (last != null && last != now)

    /** Manual alarm: rings at or past the level, on the chosen side only. */
    fun reached(price: Double, level: Double, direction: String): Boolean =
        if (direction == "above") price >= level else price <= level

    /** The feed's name for a symbol. EA symbols can carry broker suffixes such as XAUUSDm. */
    fun quoteKey(keys: Collection<String>, symbol: String): String? {
        val name = symbol.uppercase().replace(Regex("[^A-Z0-9]"), "")
        return if (name in keys) name else keys.firstOrNull { name.startsWith(it) && name.length - it.length <= 3 }
    }
}
