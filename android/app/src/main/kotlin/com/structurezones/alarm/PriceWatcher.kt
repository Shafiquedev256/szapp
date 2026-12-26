package com.structurezones.alarm

import android.content.Context
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import org.json.JSONObject

/** Own thread, so price checks never delay the EA alert checks. */
class PriceWatcher(
    private val context: Context,
    private val store: Store,
    private val onHit: (List<JSONObject>) -> Unit,
) {
    private var worker: ScheduledExecutorService? = null
    private var failingSince = 0L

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
            val url = PriceAlarms.url(store)
            // No alarm armed means no requests, which saves data and battery
            if (!store.monitoring || !PriceAlarms.anyOn(store)) {
                failingSince = 0
                return
            }
            val feed = PriceAlarms.fetch(url)
            if (!feed.optBoolean("connected")) throw IllegalStateException("cTrader disconnected")
            failingSince = 0
            Notify.manager(context).cancel(Notify.PRICE_ID)
            val hits = PriceAlarms.check(store, feed.getJSONObject("prices"))
            if (hits.isNotEmpty()) Handler(Looper.getMainLooper()).post { onHit(hits) }
        } catch (e: Exception) {
            val now = System.currentTimeMillis()
            if (failingSince == 0L) failingSince = now
            else if (now - failingSince >= Logic.UNREACHABLE_MS) {
                Notify.warn(context, Notify.PRICE_ID, "Price alarms not working", "No live prices for over 5 minutes.")
            }
        }
    }
}
