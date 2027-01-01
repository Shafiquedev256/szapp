package com.structurezones.alarm

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/**
 * Watches M15 candles for the H4 zone confirmation. Structure starts from the pair's point A, with its
 * first direction taken from A to B, as on the chart. Works without the EA once the points are saved.
 */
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
            val invalid = store.list("invalidZones").toSet()
            val cache = mutableMapOf<String, List<Bar>>()
            val structures = mutableMapOf<String, Pair<List<Bar>, List<Break>>>()
            val failed = sortedSetOf<String>()
            fun candles(symbol: String, tf: String) = cache.getOrPut("$symbol|$tf") {
                LocalData.bars(
                    JSONObject(History.get(context).candles(store, symbol, tf)).getJSONArray("candles")
                )
            }
            for (zone in LocalData.zones(store)) {
                val key = key(zone)
                if (key in done || key in invalid || checked[key] == boundary || zone.optString("pairId") in muted) continue
                if (zone.optString("status") == "invalidated") continue
                val symbol = zone.optString("symbol")
                // One broken pair must not stop the zones after it.
                try {
                    val broker = zone.optString("broker")
                    val (raw, breaks) = structures.getOrPut("$symbol|$broker") {
                        Anchors.breaks(context, store, symbol, broker, now)
                    }
                    // Just after a close the server may not have the final candle yet: look again in 3 seconds.
                    if ((raw.lastOrNull()?.time ?: 0) < boundary && now - boundary < 20) continue
                    check(zone, key, raw.filter { it.time + ZoneLogic.M15 <= now }, breaks, now) { candles(symbol, "H4") }
                    checked[key] = boundary
                } catch (e: Exception) {
                    failed += symbol
                }
            }
            report(failed)
        } catch (e: Exception) {
            report(sortedSetOf("all pairs"))
        }
    }

    private fun report(failed: Set<String>) {
        if (failed.isEmpty()) {
            failingSince = 0
            Notify.manager(context).cancel(Notify.CONFIRM_ID)
            return
        }
        val time = System.currentTimeMillis()
        if (failingSince == 0L) failingSince = time
        else if (time - failingSince >= Logic.UNREACHABLE_MS) {
            Notify.warn(
                context, Notify.CONFIRM_ID, "Zone confirmations not working",
                "Failing for over 5 minutes: ${failed.joinToString()}",
            )
        }
    }

    private fun key(z: JSONObject) =
        "${z.optString("_id")}|${z.optString("symbol")}|${z.optDouble("top")}|${z.optDouble("bottom")}"

    /** The first touch is remembered, so it still counts after its candle leaves the saved window. */
    private fun touched(key: String, found: Long): Long {
        val saved = store.list("touchedZones")
        saved.firstOrNull { it.substringBeforeLast('@') == key }?.let { return it.substringAfterLast('@').toLong() }
        if (found > 0) store.saveList("touchedZones", (saved + "$key@$found").takeLast(500))
        return found
    }

    private fun check(
        zone: JSONObject, key: String, m15: List<Bar>, breaks: List<Break>, now: Long, h4: () -> List<Bar>,
    ) {
        val top = zone.optDouble("top")
        val bottom = zone.optDouble("bottom")
        if (top.isNaN() || bottom.isNaN()) return
        val dir = if (zone.optString("direction") == "demand" || zone.optString("direction") == "bullish")
            Structure.UP else Structure.DOWN
        val since = listOf("createdAt", "formedAt", "candleTime")
            .map { LocalData.seconds(zone.optString(it)) }.firstOrNull { it > 0 } ?: return
        // Remembered, so a broken zone stays dead after the candle leaves the saved window.
        // H4 candles reach further back; only those that opened after the zone was saved count.
        if (ZoneLogic.invalidated(m15, ZoneLogic.M15, dir, top, bottom, since) ||
            ZoneLogic.invalidated(h4().filter { it.time >= since }, ZoneLogic.H4, dir, top, bottom, since)
        ) {
            store.saveList("invalidZones", (store.list("invalidZones") + key).takeLast(500))
            return
        }
        val touch = touched(
            key,
            ZoneLogic.touch(m15, dir, top, bottom, since, LocalData.seconds(zone.optString("touchedAt"))),
        )
        val hit = ZoneLogic.confirmation(breaks, dir, top, bottom, touch) ?: return
        val mss = hit.mss
        val closedAt = mss.time + ZoneLogic.M15

        val enabled = (store.long("enabledAt") + store.long("clockOffset")) / 1000
        if (closedAt < enabled || now - closedAt > 30 * 60) return // old news: never rings
        // One confirmation per zone, like the EA.
        store.saveList("confirmedZones", (store.list("confirmedZones") + key).takeLast(500))

        val symbol = zone.optString("symbol")
        val direction = if (dir == Structure.UP) "bullish" else "bearish"
        val alert = JSONObject()
            .put("_id", "local-$key").put("alertId", "local-$key").put("local", true)
            .put("pairId", zone.optString("pairId")).put("symbol", symbol)
            .put("type", "CONFIRMATION").put("setup", hit.setup).put("direction", direction).put("timeframe", "H4")
            .put("price", mss.level).put("digits", zone.optInt("digits", 5))
            .put("receivedAt", LocalData.now())
        LocalData.addAlert(store, alert)
        if (!Logic.shouldRing(alert.toAlert(), store.rules)) return
        if (LocalData.claimRing(store, "phone", symbol, direction, false)) {
            Handler(Looper.getMainLooper()).post { onHit(listOf(alert)) }
        }
    }
}
