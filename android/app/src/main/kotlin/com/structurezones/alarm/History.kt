package com.structurezones.alarm

import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONArray
import org.json.JSONObject

/** Candles kept on the phone, up to 3 years. Stored without gaps between the oldest and newest. */
class History private constructor(context: Context) : SQLiteOpenHelper(context, "history.db", null, 1) {
    companion object {
        /** Candles handed to the chart and the phone's market structure. */
        const val WINDOW = 500

        private var instance: History? = null

        @Synchronized fun get(c: Context): History = instance ?: History(c.applicationContext).also { instance = it }

        @Volatile private var running = false
        @Volatile private var progress = ""

        fun status(): Map<String, Any> = mapOf("running" to running, "progress" to progress)

        /** Downloads every database pair and timeframe. Safe to run again: it carries on where it stopped. */
        @Synchronized fun download(context: Context) {
            if (running) return
            val store = Store(context)
            val pairs = store.set("dbPairs").sorted()
            if (pairs.isEmpty()) { progress = "No pairs yet. Wait a minute after turning monitoring on."; return }
            running = true
            Thread {
                val failed = mutableListOf<String>()
                val history = get(context)
                for (symbol in pairs) {
                    for (tf in CTraderLogic.PERIODS.keys) {
                        if (!store.monitoring) break
                        progress = "Downloading $symbol $tf…"
                        try {
                            history.update(store, symbol, tf)
                            history.backfill(store, symbol, tf, Int.MAX_VALUE)
                        } catch (e: Exception) {
                            failed += "$symbol $tf: ${e.message}"
                        }
                    }
                }
                progress = when {
                    !store.monitoring -> "Stopped: the app was switched off."
                    failed.isEmpty() -> "Done."
                    else -> "Finished with ${failed.size} errors. Tap again to retry. ${failed.first()}"
                }
                running = false
            }.start()
        }
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE bars(symbol TEXT, tf TEXT, t INTEGER, o REAL, h REAL, l REAL, c REAL, v INTEGER, " +
            "PRIMARY KEY(symbol, tf, t)) WITHOUT ROWID")
    }

    override fun onUpgrade(db: SQLiteDatabase, from: Int, to: Int) {}

    private fun save(symbol: String, tf: String, bars: List<JSONArray>) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            for (b in bars) db.execSQL(
                "INSERT OR REPLACE INTO bars VALUES(?,?,?,?,?,?,?,?)",
                arrayOf<Any>(symbol, tf, b.getLong(0), b.getDouble(1), b.getDouble(2), b.getDouble(3), b.getDouble(4), b.getLong(5)),
            )
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    /** First value of a one-number query, or null. */
    private fun number(sql: String, symbol: String, tf: String): Long? =
        readableDatabase.rawQuery(sql, arrayOf(symbol, tf)).use { if (it.moveToFirst() && !it.isNull(0)) it.getLong(0) else null }

    /** Fetches from the newest saved candle up to now, oldest first. */
    private fun update(store: Store, symbol: String, tf: String) {
        val cutoff = keepFrom(store)
        writableDatabase.execSQL("DELETE FROM bars WHERE symbol=? AND tf=? AND t<?", arrayOf<Any>(symbol, tf, cutoff / 1000))
        var from = (number("SELECT MAX(t) FROM bars WHERE symbol=? AND tf=?", symbol, tf) ?: return) * 1000
        val now = System.currentTimeMillis()
        while (from < now && store.monitoring) {
            val to = minOf(from + CTraderLogic.chunkMs(tf), now)
            save(symbol, tf, CTraderFeed.trendbars(store, symbol, tf, from, to))
            from = to
        }
    }

    /** 3 years, or 1 year before a point A that is older than that. In milliseconds. */
    private fun keepFrom(store: Store): Long =
        AnchorLogic.keepFrom(Anchors.oldest(store), System.currentTimeMillis() / 1000) * 1000

    /**
     * Fetches older candles, newest first, until [want] are saved and the history reaches [since] (seconds),
     * or the broker has no more.
     */
    private fun backfill(store: Store, symbol: String, tf: String, want: Int, since: Long = Long.MAX_VALUE) {
        val cutoff = keepFrom(store)
        var to = number("SELECT MIN(t) FROM bars WHERE symbol=? AND tf=?", symbol, tf)?.times(1000) ?: System.currentTimeMillis()
        var empty = 0
        while (to > cutoff && empty < 3 && store.monitoring &&
            ((number("SELECT COUNT(*) FROM bars WHERE symbol=? AND tf=?", symbol, tf) ?: 0) < want ||
                (number("SELECT MIN(t) FROM bars WHERE symbol=? AND tf=?", symbol, tf) ?: Long.MAX_VALUE) > since)
        ) {
            val from = maxOf(to - CTraderLogic.chunkMs(tf), cutoff)
            val bars = CTraderFeed.trendbars(store, symbol, tf, from, to)
            save(symbol, tf, bars)
            empty = if (bars.isEmpty()) empty + 1 else 0
            to = from
        }
    }

    /** One saved candle as [seconds, open, high, low, close, tickVolume]. */
    private fun row(c: Cursor) = JSONArray().put(c.getLong(0)).put(c.getDouble(1)).put(c.getDouble(2))
        .put(c.getDouble(3)).put(c.getDouble(4)).put(c.getLong(5))

    /** Saved candles before [before] (seconds), oldest first. */
    fun read(symbol: String, tf: String, before: Long = Long.MAX_VALUE): JSONObject {
        val out = ArrayList<JSONArray>()
        readableDatabase.rawQuery(
            "SELECT t,o,h,l,c,v FROM bars WHERE symbol=? AND tf=? AND t<$before ORDER BY t DESC LIMIT $WINDOW",
            arrayOf(symbol, tf),
        ).use {
            while (it.moveToNext()) out.add(row(it))
        }
        out.reverse()
        return JSONObject().put("candles", JSONArray(out))
    }

    /** Every candle from [since] (seconds) to now, brought up to date first. */
    fun from(store: Store, symbol: String, tf: String, since: Long): List<Bar> {
        update(store, symbol, tf)
        backfill(store, symbol, tf, WINDOW, since)
        val out = ArrayList<Bar>()
        readableDatabase.rawQuery(
            "SELECT t,o,h,l,c FROM bars WHERE symbol=? AND tf=? AND t>=$since ORDER BY t",
            arrayOf(symbol, tf),
        ).use {
            while (it.moveToNext()) out.add(Bar(it.getLong(0), it.getDouble(1), it.getDouble(2), it.getDouble(3), it.getDouble(4)))
        }
        return out
    }

    /** Candles with volume from [since] (seconds) to now, for the volume profile. Brought up to date first. */
    fun since(store: Store, symbol: String, tf: String, since: Long): String {
        update(store, symbol, tf)
        backfill(store, symbol, tf, 0, since)
        val out = JSONArray()
        readableDatabase.rawQuery(
            "SELECT t,o,h,l,c,v FROM bars WHERE symbol=? AND tf=? AND t>=$since ORDER BY t",
            arrayOf(symbol, tf),
        ).use {
            while (it.moveToNext()) out.put(row(it))
        }
        return JSONObject().put("candles", out).toString()
    }

    /** Latest candles, brought up to date first. */
    fun candles(store: Store, symbol: String, tf: String): String {
        update(store, symbol, tf)
        backfill(store, symbol, tf, WINDOW)
        return read(symbol, tf).toString()
    }
}
