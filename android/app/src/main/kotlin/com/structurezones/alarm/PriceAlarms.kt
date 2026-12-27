package com.structurezones.alarm

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.time.Instant
import java.util.UUID

/** Price alarms saved on the phone. One lock for the app screens and the service. */
object PriceAlarms {
    private const val KEY = "priceAlarms"
    private const val DEFAULT_URL = "https://p01--serene-play--yfwx7xlr75sk.code.run"

    /** The URL typed in the app wins; otherwise the built-in price server. */
    fun url(s: Store): String = s.prefs.getString("priceUrl", null) ?: DEFAULT_URL

    private fun read(s: Store): MutableList<JSONObject> {
        val a = JSONArray(s.prefs.getString(KEY, "[]"))
        return MutableList(a.length()) { a.getJSONObject(it) }
    }

    private fun write(s: Store, list: List<JSONObject>) {
        s.prefs.edit().putString(KEY, JSONArray(list).toString()).commit()
    }

    @Synchronized fun json(s: Store): String = JSONArray(read(s)).toString()

    @Synchronized fun anyOn(s: Store) = read(s).any { it.optBoolean("on") }

    @Synchronized fun add(s: Store, symbol: String, low: Double, high: Double, digits: Int, direction: String?) {
        write(s, read(s) + JSONObject().put("id", UUID.randomUUID().toString())
            .put("symbol", symbol).put("low", minOf(low, high)).put("high", maxOf(low, high))
            .put("digits", digits).put("on", true).putOpt("when", direction))
    }

    /**
     * Makes one alarm per active database zone. A zone already watched keeps its on/off state,
     * a changed zone is armed again, and a zone that is gone is removed. Manual alarms stay.
     */
    @Synchronized fun sync(s: Store, zones: JSONArray, pairs: JSONArray) {
        val pairIds = (0 until pairs.length()).map { pairs.getJSONObject(it) }
            .associate { it.optString("symbol") to it.optString("_id") }
        val old = read(s)
        val before = old.filter { it.optBoolean("zone") }.associateBy { it.optString("id") }
        val watched = (0 until zones.length()).map { zones.getJSONObject(it) }.mapNotNull { z ->
            val symbol = z.optString("symbol")
            val bottom = z.optDouble("bottom")
            val top = z.optDouble("top")
            if (symbol !in pairIds || bottom.isNaN() || top.isNaN()) return@mapNotNull null
            val low = minOf(bottom, top)
            val high = maxOf(bottom, top)
            val id = "zone-" + z.optString("_id").ifEmpty { "$symbol-$low-$high" }
            before[id]?.takeIf { it.getDouble("low") == low && it.getDouble("high") == high }
                ?: JSONObject().put("id", id).put("zone", true).put("symbol", symbol)
                    .put("pairId", pairIds.getValue(symbol)).put("low", low).put("high", high)
                    .put("digits", z.optInt("digits", 5)).put("on", true)
        }
        // Drops alarms made with the old zone button, which would ring a second time.
        val manual = old.filter { a ->
            !a.optBoolean("zone") && watched.none {
                it.optString("symbol") == a.optString("symbol") &&
                    it.getDouble("low") == a.getDouble("low") && it.getDouble("high") == a.getDouble("high")
            }
        }
        write(s, manual + watched)
        s.prefs.edit().putStringSet("dbPairs", pairIds.keys).commit()
    }

    @Synchronized fun set(s: Store, id: String, on: Boolean) {
        val list = read(s)
        list.filter { it.optString("id") == id }.forEach { it.put("on", on); it.remove("side") }
        write(s, list)
    }

    @Synchronized fun delete(s: Store, id: String) = write(s, read(s).filter { it.optString("id") != id })

    private fun quote(prices: JSONObject, symbol: String): JSONObject? =
        PriceLogic.quoteKey(prices.keys().asSequence().toList(), symbol)?.let { prices.optJSONObject(it) }

    /** Checks every armed alarm, switches off the ones that hit and returns them. */
    @Synchronized fun check(s: Store, prices: JSONObject): List<JSONObject> {
        val list = read(s)
        val hits = mutableListOf<JSONObject>()
        var changed = false
        val muted = s.rules.mutedPairs
        // Only database pairs are watched, once the pair list has been loaded.
        val keys = prices.keys().asSequence().toList()
        val dbKeys = s.set("dbPairs").mapNotNull { PriceLogic.quoteKey(keys, it) }.toSet()
        val loaded = s.prefs.contains("dbPairs")
        for (a in list.filter { it.optBoolean("on") && it.optString("pairId") !in muted }) {
            val key = PriceLogic.quoteKey(keys, a.optString("symbol"))
            if (loaded && key !in dbKeys) continue
            val bid = quote(prices, a.optString("symbol"))?.optDouble("bid") ?: continue
            if (bid.isNaN() || bid <= 0) continue
            val last = if (a.has("side")) a.getInt("side") else null
            val now = PriceLogic.side(bid, a.getDouble("low"), a.getDouble("high"))
            if (last != now) { a.put("side", now); changed = true }
            val direction = a.optString("when")
            val fire = if (direction.isEmpty()) PriceLogic.hit(last, now)
                else PriceLogic.reached(bid, a.getDouble("low"), direction)
            if (!fire) continue
            a.put("on", false)
            changed = true
            hits += JSONObject()
                .put("alertId", "price-${a.optString("id")}-${System.currentTimeMillis()}")
                .put("symbol", a.optString("symbol")).put("type", "PRICE_ALARM")
                .put("direction", if (direction == "above" || (direction.isEmpty() && (last == -1 || (last == null && now == -1))))
                    "bullish" else "bearish")
                .put("timeframe", "Price").put("price", bid).put("digits", a.optInt("digits", 5))
                .put("receivedAt", Instant.now().toString())
        }
        if (changed) write(s, list)
        return hits
    }

    fun fetch(url: String): JSONObject = get("$url/prices")

    fun candles(url: String, symbol: String, tf: String): String =
        get("$url/candles?symbol=${URLEncoder.encode(symbol, "UTF-8")}&tf=$tf").toString()

    /** Reads JSON from the price server. */
    private fun get(address: String): JSONObject {
        val c = URL(address).openConnection() as HttpURLConnection
        try {
            c.connectTimeout = 8_000
            c.readTimeout = 8_000
            c.useCaches = false
            if (c.responseCode != 200) throw ApiException(c.responseCode, "Price server error ${c.responseCode}")
            return JSONObject(c.inputStream.bufferedReader().use { it.readText() })
        } finally {
            c.disconnect()
        }
    }
}
