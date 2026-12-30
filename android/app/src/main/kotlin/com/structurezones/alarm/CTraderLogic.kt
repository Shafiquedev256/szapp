package com.structurezones.alarm

/** Pure cTrader rules (no Android imports). */
object CTraderLogic {
    /** ProtoOATrendbarPeriod values. */
    val PERIODS = mapOf("M5" to 5, "M15" to 7, "M30" to 8, "H1" to 9, "H4" to 10, "D1" to 12)
    const val YEARS_MS = 3 * 365L * 86_400_000

    fun yearsMs(years: Int): Long = years.coerceIn(1, 10) * 365L * 86_400_000

    /** Open API prices are integers in 1/100000 of a price unit. */
    fun price(raw: Long): Double = raw / 100_000.0

    /** Time span of one history request, kept inside cTrader's per-request limits. */
    fun chunkMs(tf: String): Long = 86_400_000L * when (tf) {
        "M5" -> 14
        "M15" -> 35
        "M30" -> 70
        "H1" -> 140
        else -> 350
    }

    fun symbolKey(name: String) = name.uppercase().replace(Regex("[^A-Z0-9]"), "")
}
