package com.structurezones.alarm

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/** Watches M15 candles for the H4 zone confirmation. Works without the EA; sends nothing to the server. */
class ConfirmWatcher(
    private val context: Context,
    private val store: Store,
    private val onHit: (List<JSONObject>) -> Unit,
) {
    private var worker: ScheduledExecutorService? = null
    private var failingSince = 0L
    private val checked = mutableMapOf<String, Long>() // zone -> last M15 boundary handled

    fun start() {
        if (worker != null) return
        worker = Executors.newSingleThreadScheduledExecutor().also {
            it.scheduleWithFixedDelay({ tick() }, 0, 3, TimeUnit.SECONDS)
        }
    }

    fun stop() {
        worker?.shutdownNow()
        worker = null
    }

    private fun tick() {
        try {
            if (!store.monitoring) return
            val now = (System.currentTimeMillis() + store.long("clockOffset")) / 1000
            val boundary = now - now % ZoneLogic.M15
            val done = store.list("confirmedZones")
            val muted = store.rules.mutedPairs
            val cache = mutableMapOf<String, List<Bar>>()
            fun candles(symbol: String, tf: String) = cache.getOrPut("$symbol|$tf") {
                LocalData.bars(
                    JSONObject(PriceAlarms.candles(PriceAlarms.url(store), symbol, tf)).getJSONArray("candles")
                )
            }
            for (zone in LocalData.zones(store)) {
                val key = key(zone)
                if (key in done || checked[key] == boundary || zone.optString("pairId") in muted) continue
                val raw = candles(zone.optString("symbol"), "M15")
                // Just after a close the server may not have the final candle yet: look again in 3 seconds.
                if ((raw.lastOrNull()?.time ?: 0) < boundary && now - boundary < 20) continue
                check(zone, key, raw.filter { it.time + ZoneLogic.M15 <= now }, now) { candles(zone.optString("symbol"), "H4") }
                checked[key] = boundary
            }
            failingSince = 0
            Notify.manager(context).cancel(Notify.CONFIRM_ID)
        } catch (e: Exception) {
            val time = System.currentTimeMillis()
            if (failingSince == 0L) failingSince = time
            else if (time - failingSince >= Logic.UNREACHABLE_MS) {
                Notify.warn(context, Notify.CONFIRM_ID, "Zone confirmations not working", "No candles for over 5 minutes.")
            }
        }
    }

    private fun key(z: JSONObject) =
        "${z.optString("_id")}|${z.optString("symbol")}|${z.optDouble("top")}|${z.optDouble("bottom")}"

    private fun check(zone: JSONObject, key: String, m15: List<Bar>, now: Long, h4: () -> List<Bar>) {
        val top = zone.optDouble("top")
        val bottom = zone.optDouble("bottom")
        if (top.isNaN() || bottom.isNaN()) return
        val dir = if (zone.optString("direction") == "demand" || zone.optString("direction") == "bullish")
            Structure.UP else Structure.DOWN
        val since = listOf("createdAt", "formedAt", "candleTime")
            .map { LocalData.seconds(zone.optString(it)) }.firstOrNull { it > 0 } ?: return
        val mss = ZoneLogic.confirmation(m15, dir, top, bottom, since, LocalData.seconds(zone.optString("touchedAt")))
            ?: return
        val closedAt = mss.time + ZoneLogic.M15
        if (ZoneLogic.invalidated(h4().filter { it.time + ZoneLogic.H4 <= closedAt }, dir, top, bottom, since)) return

        val enabled = (store.long("enabledAt") + store.long("clockOffset")) / 1000
        if (closedAt < enabled || now - closedAt > 30 * 60) return // old news: never rings
        // One confirmation per zone, like the EA.
        store.saveList("confirmedZones", (store.list("confirmedZones") + key).takeLast(500))

        val symbol = zone.optString("symbol")
        val direction = if (dir == Structure.UP) "bullish" else "bearish"
        val alert = JSONObject()
            .put("_id", "local-$key").put("alertId", "local-$key").put("local", true)
            .put("pairId", zone.optString("pairId")).put("symbol", symbol)
            .put("type", "CONFIRMATION").put("direction", direction).put("timeframe", "H4")
            .put("price", mss.level).put("digits", zone.optInt("digits", 5))
            .put("receivedAt", LocalData.now())
        LocalData.addAlert(store, alert)
        if (!Logic.shouldRing(alert.toAlert(), store.rules)) return
        if (LocalData.claimRing(store, "phone", symbol, direction, false)) {
            Handler(Looper.getMainLooper()).post { onHit(listOf(alert)) }
        }
    }
}
