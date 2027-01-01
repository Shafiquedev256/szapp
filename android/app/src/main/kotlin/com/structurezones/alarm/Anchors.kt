package com.structurezones.alarm

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.Locale
import kotlin.math.abs
import kotlin.math.pow

/** Starting points: fetched with the EA's API key, kept on the phone, and drawn from. */
object Anchors {
    private const val KEY = "anchors" // {broker: [[symbol, aTime, aPrice, bTime, bPrice]]}
    private var syncedAt = 0L
    @Volatile private var error = ""
    @Volatile private var needsBroker = false

    private fun saved(store: Store) = JSONObject(store.prefs.getString(KEY, "{}")!!)

    private fun all(store: Store): List<Pair<String, Anchor>> {
        val json = saved(store)
        return json.keys().asSequence().toList().flatMap { broker ->
            val list = json.getJSONArray(broker)
            (0 until list.length()).map {
                val a = list.getJSONArray(it)
                broker to Anchor(a.getString(0), a.getLong(1), a.getDouble(2), a.getLong(3), a.getDouble(4))
            }
        }
    }

    fun oldest(store: Store): Long? = all(store).minOfOrNull { it.second.aTime }

    fun saveSettings(store: Store, key: String, broker: String) {
        // A blank key keeps the saved one.
        if (key.isNotBlank()) store.putSecret("eaKey", key.trim())
        store.prefs.edit().putString("eaBroker", broker.trim()).commit()
        error = ""
    }

    /** Refreshes the saved copy, at most once a minute. On any failure the saved copy stays. */
    @Synchronized fun sync(context: Context, store: Store, brokers: List<String>, force: Boolean = false) {
        val key = store.secret("eaKey") ?: return
        val now = System.currentTimeMillis()
        if (!force && now - syncedAt < 60_000) return
        var wanted = (brokers + store.prefs.getString("eaBroker", "")!! + saved(store).keys().asSequence().toList())
            .filter { it.isNotBlank() }.distinct()
        if (wanted.isEmpty()) {
            wanted = try {
                discover(context)
            } catch (e: Exception) {
                error = e.message ?: "Can't reach the server."
                return
            }
        }
        needsBroker = wanted.isEmpty()
        if (wanted.isEmpty()) return
        syncedAt = now
        for (broker in wanted) {
            try {
                val list = fetch(key, broker)
                val json = saved(store)
                json.put(broker, JSONArray(list.map {
                    JSONArray(listOf(it.symbol, it.aTime, it.aPrice, it.bTime, it.bPrice))
                }))
                store.prefs.edit().putString(KEY, json.toString()).commit()
                error = ""
            } catch (e: Exception) {
                error = e.message ?: "Can't reach the server."
            }
        }
    }

    /** The MT5 server name the EA saved with each pair, read from the signed-in pair list. */
    private fun discover(context: Context): List<String> {
        val api = Api(context)
        fun broker(o: JSONObject?) = o?.takeIf { !it.isNull("broker") }?.optString("broker")?.takeIf { it.isNotBlank() }
        val pairs = JSONObject(api.request("GET", "/api/pairs")).optJSONArray("pairs") ?: return emptyList()
        val list = (0 until pairs.length()).map { pairs.getJSONObject(it) }
        val found = list.mapNotNull { broker(it) }.distinct()
        if (found.isNotEmpty()) return found
        // The list may be a summary: look at the pairs one by one until one names it.
        for (p in list) {
            val one = JSONObject(api.request("GET", "/api/pairs/${URLEncoder.encode(p.optString("_id"), "UTF-8")}"))
            broker(one.optJSONObject("pair"))?.let { return listOf(it) }
        }
        return emptyList()
    }

    private fun fetch(key: String, broker: String): List<Anchor> {
        val c = URL("${Api.BASE}/api/ea/pairs?broker=${URLEncoder.encode(broker, "UTF-8").replace("+", "%20")}")
            .openConnection() as HttpURLConnection
        try {
            c.connectTimeout = 10_000
            c.readTimeout = 15_000
            c.instanceFollowRedirects = false
            c.setRequestProperty("X-API-Key", key)
            val status = c.responseCode
            if (status == 401) throw ApiException(401, "EA API key rejected.")
            if (status != 200) throw ApiException(status, "Server error $status")
            val reply = c.inputStream.bufferedReader().use { it.readText() }
            return AnchorLogic.parse(reply) ?: throw ApiException(0, "Unexpected reply for starting points.")
        } finally {
            c.disconnect()
        }
    }

    fun state(store: Store): Map<String, Any> = mapOf(
        "hasKey" to (store.secret("eaKey") != null),
        "broker" to store.prefs.getString("eaBroker", "")!!,
        "needsBroker" to needsBroker,
        "monitoring" to store.monitoring,
        "error" to error,
        "saved" to all(store).map { (broker, a) ->
            mapOf(
                "symbol" to a.symbol, "broker" to broker,
                "aTime" to a.aTime, "aPrice" to a.aPrice, "bTime" to a.bTime, "bPrice" to a.bPrice,
            )
        },
    )

    /** The drawing for one pair and timeframe: {lines, texts, note}. Empty without starting points. */
    fun structure(context: Context, symbol: String, tf: String, broker: String, digits: Int): String {
        val store = Store(context)
        if (store.monitoring) sync(context, store, listOf(broker))
        val a = all(store).firstOrNull { it.second.symbol == symbol && (broker.isBlank() || it.first == broker) }?.second
            ?: return json(
                null,
                when {
                    store.secret("eaKey") == null -> "Add your EA API key in Settings > Starting points."
                    error.isNotEmpty() -> "Starting points not loaded: $error"
                    needsBroker -> "Enter your MT5 server name in Settings > Starting points."
                    else -> "No starting points for this pair, so no market structure is drawn."
                },
            )
        if (!store.monitoring) throw ApiException(0, "The app is switched off. Turn it on from Home.")

        val history = History.get(context)
        val since = AnchorLogic.historyStart(a.aTime, System.currentTimeMillis() / 1000)
        val daily = history.from(store, symbol, "D1", since)
        val dayA = AnchorLogic.day(daily, a.aTime)
            ?: return json(null, "cTrader history does not reach point A.")
        val dayB = AnchorLogic.day(daily, a.bTime)?.time ?: a.bTime
        val bars = if (tf == "D1") daily else history.from(store, symbol, tf, since)
        val origin = AnchorLogic.origin(bars, dayA.time, a.dir)
        if (origin < 0) return json(null, "cTrader $tf history does not reach point A.")

        val seconds = when (tf) {
            "D1" -> 86_400L
            "H4" -> 14_400L
            "H1" -> 3_600L
            "M30" -> 1_800L
            "M15" -> 900L
            else -> 300L
        }
        val now = (System.currentTimeMillis() + store.long("clockOffset")) / 1000
        val closed = bars.indexOfLast { it.time + seconds <= now } + 1
        val found = if (a.dir == Structure.UP) bars[origin].low else bars[origin].high
        // The EA's default tolerance is 20 points.
        val note = if (abs(found - a.aPrice) <= 20 * 10.0.pow(-digits)) "" else String.format(
            Locale.US, "Check: point A is %.${digits}f in MT5 but %.${digits}f in cTrader, so markings may differ.",
            a.aPrice, found,
        )
        return json(AnchorLogic.draw(bars, closed, origin, seconds, a, dayA.time, dayB), note)
    }

    /**
     * M15 candles (the last may be forming) and their breaks, for the trade warning. With starting points
     * these are the chart's own; without them, the zone confirmation's.
     */
    fun breaks(context: Context, store: Store, symbol: String, broker: String, now: Long): Pair<List<Bar>, List<Break>> {
        val history = History.get(context)
        fun closed(bars: List<Bar>) = bars.filter { it.time + ZoneLogic.M15 <= now }
        val a = all(store).firstOrNull { it.second.symbol == symbol && (broker.isBlank() || it.first == broker) }?.second
        if (a != null) {
            val since = AnchorLogic.historyStart(a.aTime, now)
            val dayA = AnchorLogic.day(history.from(store, symbol, "D1", since), a.aTime)
            if (dayA != null) {
                val bars = history.from(store, symbol, "M15", since)
                val origin = AnchorLogic.origin(bars, dayA.time, a.dir)
                val done = closed(bars)
                if (origin >= 0 && origin < done.size) return bars to Structure.run(done, origin, a.dir).breaks
            }
        }
        val bars = LocalData.bars(JSONObject(history.candles(store, symbol, "M15")).getJSONArray("candles"))
        return bars to Structure.run(closed(bars)).breaks
    }

    private fun json(d: Drawing?, note: String): String = JSONObject()
        .put("lines", JSONArray(d?.lines.orEmpty().map { JSONArray(listOf(it.t1, it.p1, it.t2, it.p2, it.style, it.color)) }))
        .put("texts", JSONArray(d?.labels.orEmpty().map { JSONArray(listOf(it.time, it.price, it.text, it.anchor, it.color)) }))
        .put("note", note)
        .toString()
}
