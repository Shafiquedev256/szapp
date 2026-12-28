package com.structurezones.alarm

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

/** JSON glue for what lives only on the phone: saved zones, local alerts and local markings. */
object LocalData {
    private const val SAME_EVENT_MS = 30 * 60_000L
    private const val LATE_EVENT_MS = 24 * 60 * 60_000L

    fun bars(a: JSONArray): List<Bar> = (0 until a.length()).map {
        val c = a.getJSONArray(it)
        Bar(c.getLong(0), c.getDouble(1), c.getDouble(2), c.getDouble(3), c.getDouble(4))
    }

    /** Keeps the H4 zones so they stay tracked when the EA or the server is offline. */
    fun saveZones(s: Store, zones: JSONArray, pairs: JSONArray) {
        val pairIds = (0 until pairs.length()).map { pairs.getJSONObject(it) }
            .associate { it.optString("symbol") to it.optString("_id") }
        val h4 = (0 until zones.length()).map { zones.getJSONObject(it) }
            .filter { it.optString("level") == "H4" && it.optString("symbol") in pairIds }
            .map { it.put("pairId", pairIds.getValue(it.optString("symbol"))) }
        s.prefs.edit().putString("h4Zones", JSONArray(h4).toString()).commit()
    }

    fun zones(s: Store): List<JSONObject> {
        val a = JSONArray(s.prefs.getString("h4Zones", "[]"))
        return (0 until a.length()).map { a.getJSONObject(it) }
    }

    fun alerts(s: Store): String = JSONArray(s.list("localAlerts").map { JSONObject(it) }).toString()

    @Synchronized fun addAlert(s: Store, alert: JSONObject) {
        s.saveList("localAlerts", (s.list("localAlerts") + alert.toString()).takeLast(100))
    }

    /** [ids] null marks every local alert read. */
    @Synchronized fun markRead(s: Store, ids: Collection<String>?) {
        s.saveList("localAlerts", s.list("localAlerts").map { text ->
            val a = JSONObject(text)
            if (ids == null || a.optString("_id") in ids) a.put("read", true).toString() else text
        })
    }

    /**
     * The phone and the EA can both report one H4 confirmation. Returns true when [source] ("phone" or
     * "ea") may ring, i.e. the other one has not already rung for this symbol and direction.
     */
    @Synchronized fun claimRing(s: Store, source: String, symbol: String, direction: String, late: Boolean): Boolean {
        val now = System.currentTimeMillis()
        val kept = s.list("confirmRang").filter { now - it.substringAfterLast('|').toLong() < LATE_EVENT_MS }
        val window = if (late) LATE_EVENT_MS else SAME_EVENT_MS
        val other = if (source == "ea") "phone" else "ea"
        val taken = kept.any {
            it.startsWith("$other|$symbol|$direction|") && now - it.substringAfterLast('|').toLong() < window
        }
        if (!taken) s.saveList("confirmRang", kept + "$source|$symbol|$direction|$now")
        return !taken
    }

    fun seconds(iso: String): Long = parseTime(iso) / 1000

    /** The EA's drawing JSON with the phone's markings added after it. */
    fun continueDrawing(candles: String, drawings: String): String {
        val d = JSONObject(drawings)
        val lines = d.optJSONArray("lines") ?: JSONArray()
        val texts = d.optJSONArray("texts") ?: JSONArray()
        val ea = Drawing(
            (0 until lines.length()).map {
                val l = lines.getJSONArray(it)
                Line(l.getLong(0), l.getDouble(1), l.getLong(2), l.getDouble(3), l.getInt(4), l.getString(5))
            },
            (0 until texts.length()).map {
                val t = texts.getJSONArray(it)
                Label(t.getLong(0), t.getDouble(1), t.getString(2), t.getInt(3), t.getString(4))
            },
        )
        val out = Merge.continueFrom(ea, bars(JSONArray(candles)))
        return JSONObject()
            .put("lines", JSONArray(out.lines.map { JSONArray(listOf(it.t1, it.p1, it.t2, it.p2, it.style, it.color)) }))
            .put("texts", JSONArray(out.labels.map { JSONArray(listOf(it.time, it.price, it.text, it.anchor, it.color)) }))
            .toString()
    }

    fun now(): String = Instant.now().toString()
}
