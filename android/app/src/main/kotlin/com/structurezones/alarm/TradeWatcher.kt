package com.structurezones.alarm

import android.content.Context
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import org.json.JSONObject

/** Watches open trades for TP, SL and an M15 MSS against them. It never closes a trade by itself. */
class TradeWatcher(
    private val context: Context,
    private val store: Store,
    private val onHit: (List<JSONObject>) -> Unit,
) {
    private var workers = listOf<ScheduledExecutorService>()
    private val failingSince = mutableMapOf<String, Long>() // "levels" and "mss" that are failing
    private val candlesChecked = mutableMapOf<String, Long>() // trade -> last M5 boundary handled
    private val mssChecked = mutableMapOf<String, Long>() // trade -> last M15 boundary handled

    /** Two threads: a first M15 history download is long and must not delay TP and SL. */
    fun start() {
        if (workers.isNotEmpty()) return
        workers = listOf("levels" to ::checkLevels, "mss" to ::checkMss).map { (name, check) ->
            Executors.newSingleThreadScheduledExecutor().also {
                it.scheduleWithFixedDelay({ tick(name, check) }, 0, 3, TimeUnit.SECONDS)
            }
        }
    }

    fun stop() {
        workers.forEach { it.shutdownNow() }
        workers = emptyList()
    }

    private fun tick(name: String, check: (JSONObject) -> Unit) {
        var failure: Exception? = null
        try {
            if (!store.monitoring) return
            // One broken pair must not stop the trades after it.
            for (trade in Trades.open(store)) try {
                check(trade)
            } catch (e: Exception) {
                failure = e
            }
        } catch (e: Exception) {
            failure = e
        }
        report(name, failure)
    }

    @Synchronized private fun report(name: String, failure: Exception?) {
        if (failure == null) {
            failingSince.remove(name)
            if (failingSince.isEmpty()) Notify.manager(context).cancel(Notify.TRADE_ID)
            return
        }
        val time = System.currentTimeMillis()
        if (time - failingSince.getOrPut(name) { time } >= Logic.UNREACHABLE_MS) {
            Notify.warn(context, Notify.TRADE_ID, "Trade alerts not working", failure.message ?: "Check your internet.")
        }
    }

    private fun now() = (System.currentTimeMillis() + store.long("clockOffset")) / 1000

    private fun ring(t: JSONObject, kind: String, timeframe: String, level: Double, time: Long) {
        val id = "local-trade-${t.getString("id")}-$kind-$time"
        val long = t.optString("direction") != "short"
        val alert = JSONObject()
            .put("_id", id).put("alertId", id).put("local", true)
            .put("pairId", t.optString("pairId")).put("symbol", t.getString("symbol"))
            .put("type", "TRADE_$kind")
            // For an MSS the direction of the shift; for TP and SL, the trade's own direction.
            .put("direction", if (long != (kind == "MSS")) "bullish" else "bearish")
            .put("timeframe", timeframe).put("price", level).put("digits", t.optInt("digits", 5))
            .put("receivedAt", LocalData.now())
        LocalData.addAlert(store, alert)
        Handler(Looper.getMainLooper()).post { onHit(listOf(alert)) }
    }

    private fun checkLevels(t: JSONObject) {
        if (t.optString("hit").isNotEmpty()) return // waiting for the user to confirm
        val id = t.getString("id")
        val rev = t.optLong("rev")
        val symbol = t.getString("symbol")
        val long = t.optString("direction") != "short"
        val stop = t.getDouble("stop")
        val target = t.getDouble("target")
        // A level the user said was not reached is left out until it is moved.
        val never = if (long) Double.MAX_VALUE else -Double.MAX_VALUE
        val watchedTarget = if (t.optString("ignored") == TradeLogic.TP) never else target
        val watchedStop = if (t.optString("ignored") == TradeLogic.SL) -never else stop
        val now = now()

        fun hit(kind: String) {
            if (!Trades.mark(store, id, rev) { it.put("hit", kind).put("hitAt", now) }) return
            ring(t, kind.uppercase(), "M5", if (kind == TradeLogic.TP) target else stop, now)
        }

        // Candles first: they show what happened first while the phone was not watching.
        val m5 = now - now % ZoneLogic.M5
        if (candlesChecked[id] != m5) {
            val since = t.optLong("checkedTo", t.optLong("takenAt"))
            val bars = History.get(context).from(store, symbol, "M5", since).filter { it.time + ZoneLogic.M5 <= now }
            val found = TradeLogic.candleHit(long, watchedStop, watchedTarget, bars, since)
            candlesChecked[id] = m5
            if (found != null) return hit(found.first)
            bars.lastOrNull()?.let { last -> Trades.mark(store, id, rev) { it.put("checkedTo", last.time + ZoneLogic.M5) } }
        }

        val feed = CTraderFeed.prices(context)
        if (!feed.optBoolean("connected")) throw IllegalStateException("cTrader disconnected")
        val prices = feed.getJSONObject("prices")
        val quote = PriceLogic.quoteKey(prices.keys().asSequence().toList(), symbol)?.let { prices.optJSONObject(it) }
        fun side(name: String) = quote?.optDouble(name)?.takeIf { it > 0 }
        TradeLogic.liveHit(long, watchedStop, watchedTarget, side("bid"), side("ask"))?.let { hit(it) }
    }

    private fun checkMss(t: JSONObject) {
        val id = t.getString("id")
        val now = now()
        val m15 = now - now % ZoneLogic.M15
        if (mssChecked[id] == m15) return
        val (bars, breaks) = Anchors.breaks(context, store, t.getString("symbol"), t.optString("broker"), now)
        // Just after a close the server may not have the new candle yet: look again in 3 seconds.
        if ((bars.lastOrNull()?.time ?: 0) < m15 && now - m15 < 20) return
        mssChecked[id] = m15
        val long = t.optString("direction") != "short"
        val mss = TradeLogic.againstMss(breaks, long, t.optLong("takenAt"), t.optLong("mssAt"), ZoneLogic.M15) ?: return
        if (Trades.mark(store, id, t.optLong("rev")) { it.put("mssAt", mss.time) }) ring(t, "MSS", "M15", mss.level, mss.time)
    }
}
