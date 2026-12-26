package com.structurezones.alarm

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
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

    @Synchronized fun add(s: Store, symbol: String, low: Double, high: Double, digits: Int) {
        write(s, read(s) + JSONObject().put("id", UUID.randomUUID().toString())
            .put("symbol", symbol).put("low", minOf(low, high)).put("high", maxOf(low, high))
            .put("digits", digits).put("on", true))
    }

    @Synchronized fun set(s: Store, id: String, on: Boolean) {
        val list = read(s)
        list.filter { it.optString("id") == id }.forEach { it.put("on", on); it.remove("side") }
        write(s, list)
    }

    @Synchronized fun delete(s: Store, id: String) = write(s, read(s).filter { it.optString("id") != id })

    /** EA symbols can carry broker suffixes such as XAUUSDm. */
    private fun quote(prices: JSONObject, symbol: String): JSONObject? {
        val name = symbol.uppercase().replace(Regex("[^A-Z0-9]"), "")
        return prices.optJSONObject(name) ?: prices.keys().asSequence()
            .firstOrNull { name.startsWith(it) && name.length - it.length <= 3 }
            ?.let { prices.optJSONObject(it) }
    }

    /** Checks every armed alarm, switches off the ones that hit and returns them. */
    @Synchronized fun check(s: Store, prices: JSONObject): List<JSONObject> {
        val list = read(s)
        val hits = mutableListOf<JSONObject>()
        var changed = false
        for (a in list.filter { it.optBoolean("on") }) {
            val bid = quote(prices, a.optString("symbol"))?.optDouble("bid") ?: continue
            if (bid.isNaN() || bid <= 0) continue
            val last = if (a.has("side")) a.getInt("side") else null
            val now = PriceLogic.side(bid, a.getDouble("low"), a.getDouble("high"))
            if (last != now) { a.put("side", now); changed = true }
            if (!PriceLogic.hit(last, now)) continue
            a.put("on", false)
            changed = true
            hits += JSONObject()
                .put("alertId", "price-${a.optString("id")}-${System.currentTimeMillis()}")
                .put("symbol", a.optString("symbol")).put("type", "PRICE_ALARM")
                .put("direction", if (last == -1 || (last == null && now == -1)) "bullish" else "bearish")
                .put("timeframe", "Price").put("price", bid).put("digits", a.optInt("digits", 5))
                .put("receivedAt", Instant.now().toString())
        }
        if (changed) write(s, list)
        return hits
    }

    /** Reads GET <url>/prices from the price server. */
    fun fetch(url: String): JSONObject {
        val c = URL("$url/prices").openConnection() as HttpURLConnection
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
