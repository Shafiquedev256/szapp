package com.structurezones.alarm

/** Pure alarm rules (no Android imports) so they can be unit tested. */
data class Alert(
    val id: String, val alertId: String, val pairId: String, val symbol: String,
    val type: String, val direction: String, val timeframe: String,
    val price: Double?, val digits: Int, val receivedAt: Long, val late: Boolean,
    val setup: String = "",
)

data class Rules(val mutedPairs: Set<String>, val mutedTypes: Set<String>, val silenceLate: Boolean)

object Logic {
    const val OVERLAP_MS = 10 * 60 * 1000L
    const val UNREACHABLE_MS = 5 * 60 * 1000L
    const val EA_STALE_MS = 3 * 60 * 1000L

    /** Returns unseen alerts received since monitoring was switched on. */
    fun fresh(fetched: List<Alert>, seen: Set<String>, enabledAt: Long): List<Alert> =
        fetched.filter { it.alertId !in seen && it.receivedAt >= enabledAt }.distinctBy { it.alertId }

    fun shouldRing(a: Alert, r: Rules): Boolean =
        a.pairId !in r.mutedPairs && a.type !in r.mutedTypes && !(r.silenceLate && a.late)

    fun since(cursor: Long, enabledAt: Long): Long = maxOf(cursor - OVERLAP_MS, enabledAt)
}
