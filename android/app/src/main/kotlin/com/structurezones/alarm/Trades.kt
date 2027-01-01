package com.structurezones.alarm

import org.json.JSONArray
import org.json.JSONObject

/**
 * Taken trades, saved on the phone and copied to the server. One lock for the screens and the service.
 * dirty, rev, deleted, hit, ignored, mssAt and checkedTo stay on the phone.
 */
object Trades {
    private const val KEY = "trades"
    private val syncLock = Any()

    private fun read(s: Store): MutableList<JSONObject> {
        val a = JSONArray(s.prefs.getString(KEY, "[]"))
        return MutableList(a.length()) { a.getJSONObject(it) }
    }

    private fun write(s: Store, list: List<JSONObject>) {
        s.prefs.edit().putString(KEY, JSONArray(list).toString()).commit()
    }

    private fun now() = System.currentTimeMillis() / 1000

    @Synchronized fun json(s: Store): String = JSONArray(read(s).filter { !it.optBoolean("deleted") }).toString()

    @Synchronized fun open(s: Store): List<JSONObject> =
        read(s).filter { !it.optBoolean("deleted") && it.optString("status") == "open" }

    private fun changed(o: JSONObject) = o.put("dirty", true).put("rev", System.nanoTime())

    /** Adds or replaces a trade from the screens. Moved levels are watched from now on. */
    @Synchronized fun save(s: Store, trade: JSONObject) {
        val list = read(s)
        val old = list.firstOrNull { it.optString("id") == trade.getString("id") }
        for (name in listOf("hit", "hitAt", "ignored", "mssAt", "checkedTo")) {
            trade.remove(name)
            old?.opt(name)?.let { trade.put(name, it) }
        }
        val moved = old != null && (old.optString("status") != trade.optString("status") ||
            listOf("stop", "target").any { old.optDouble(it) != trade.optDouble(it) })
        if (moved) {
            listOf("hit", "hitAt", "ignored").forEach { trade.remove(it) }
            trade.put("checkedTo", now())
        }
        write(s, list.filter { it !== old } + changed(trade))
    }

    /** Kept as a marker until the server has deleted it too. */
    @Synchronized fun delete(s: Store, id: String) {
        write(s, read(s).map {
            if (it.optString("id") == id) changed(JSONObject().put("id", id).put("deleted", true)) else it
        })
    }

    private fun update(s: Store, id: String, edit: (JSONObject) -> Unit) {
        val list = read(s)
        list.filter { it.optString("id") == id }.forEach(edit)
        write(s, list)
    }

    /** The user says the trade is still open: this level stays quiet until it is moved. */
    @Synchronized fun ignoreHit(s: Store, id: String) = update(s, id) {
        it.put("ignored", it.optString("hit")).put("checkedTo", now())
        it.remove("hit")
        it.remove("hitAt")
    }

    /**
     * Applies what the watcher found, unless the trade changed since the watcher read it ([rev]).
     * Returns true when applied.
     */
    @Synchronized fun mark(s: Store, id: String, rev: Long, edit: (JSONObject) -> Unit): Boolean {
        var applied = false
        update(s, id) {
            if (it.optLong("rev") == rev) {
                edit(it)
                applied = true
            }
        }
        return applied
    }

    @Synchronized private fun dirty(s: Store) = read(s).filter { it.optBoolean("dirty") }

    fun pending(s: Store) = dirty(s).isNotEmpty()

    @Synchronized private fun sent(s: Store, id: String, rev: Long) {
        write(s, read(s).mapNotNull {
            when {
                it.optString("id") != id || it.optLong("rev") != rev -> it // changed while sending
                it.optBoolean("deleted") -> null
                else -> it.put("dirty", false)
            }
        })
    }

    /** Adds server trades this phone does not have, for example after a reinstall. */
    @Synchronized private fun restore(s: Store, server: JSONArray) {
        val list = read(s)
        val known = list.map { it.optString("id") }.toSet()
        val missing = (0 until server.length()).map { server.getJSONObject(it) }
            .filter { it.optString("id") !in known }
            .map { it.put("checkedTo", now()) }
        if (missing.isNotEmpty()) write(s, list + missing)
    }

    /** Sends local changes, then fetches. One bad trade does not hold back the others. */
    fun sync(s: Store, api: Api) = synchronized(syncLock) {
        var failure: Exception? = null
        for (t in dirty(s)) {
            val id = t.getString("id")
            val rev = t.optLong("rev")
            try {
                if (t.optBoolean("deleted")) api.request("DELETE", "/api/trades/$id")
                else api.request("PUT", "/api/trades/$id", t.toString())
                sent(s, id, rev)
            } catch (e: Exception) {
                failure = e
            }
        }
        failure?.let { throw it }
        restore(s, JSONObject(api.request("GET", "/api/trades")).getJSONArray("trades"))
    }
}
