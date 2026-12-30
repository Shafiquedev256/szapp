package com.structurezones.alarm

import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONArray
import org.json.JSONObject

/** Candles kept on the phone: 3 years, or as far back as a download asked for. Stored without gaps between the oldest and newest. */
class History private constructor(context: Context) : SQLiteOpenHelper(context, "history.db", null, 1) {
    companion object {
        /** Candles handed to the chart and the phone's market structure. */
        const val WINDOW = 500

        private var instance: History? = null

        @Synchronized fun get(c: Context): History = instance ?: History(c.applicationContext).also { instance = it }

        @Volatile private var running = false
        @Volatile private var progress = ""

        fun status(): Map<String, Any> = mapOf("running" to running, "progress" to progress)

        /**
         * Downloads [years] of every timeframe for [only], or for every database pair when it is empty.
         * Safe to run again: it carries on where it stopped.
         */
        @Synchronized fun download(context: Context, only: String, years: Int) {
            if (running) return
            val store = Store(context)
            val pairs = if (only.isEmpty()) store.set("dbPairs").sorted() else listOf(only)
            val start = System.currentTimeMillis() - CTraderLogic.yearsMs(years)
            if (pairs.isEmpty()) { progress = "No pairs yet. Wait a minute after turning monitoring on."; return }
            running = true
            Thread {
                val failed = mutableListOf<String>()
                val short = mutableListOf<String>() // timeframes the broker could not fill
                val history = get(context)
                for (symbol in pairs) {
                    for (tf in CTraderLogic.PERIODS.keys) {
                        if (!store.monitoring) break
                        progress = "Downloading $symbol $tf, $years ${if (years == 1) "year" else "years"}…"
                        try {
                            // Remembered first, so the cleanup in update() keeps these candles.
                            val saved = store.long("historyFrom-$symbol")
                            if (saved == 0L || start < saved) store.setLong("historyFrom-$symbol", start)
                            history.update(store, symbol, tf)
                            history.backfill(store, symbol, tf, Int.MAX_VALUE, floor = start)
                            val oldest = history.number("SELECT MIN(t) FROM bars WHERE symbol=? AND tf=?", symbol, tf)
                            // Two weeks of slack for weekends and holidays at the far end.
                            if (oldest == null || oldest * 1000 > start + 14 * 86_400_000L) short += "$symbol $tf"
                        } catch (e: Exception) {
                            failed += "$symbol $tf: ${e.message}"
                        }
                    }
                }
                progress = when {
                    !store.monitoring -> "Stopped: the app was switched off."
                    failed.isEmpty() && short.isEmpty() -> "Done."
                    failed.isEmpty() -> "Done. The broker has less than asked for: ${short.joinToString()}."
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
        val cutoff = keepFrom(store, symbol)
        writableDatabase.execSQL("DELETE FROM bars WHERE symbol=? AND tf=? AND t<?", arrayOf<Any>(symbol, tf, cutoff / 1000))
        var from = (number("SELECT MAX(t) FROM bars WHERE symbol=? AND tf=?", symbol, tf) ?: return) * 1000
        val now = System.currentTimeMillis()
        while (from < now && store.monitoring) {
            val to = minOf(from + CTraderLogic.chunkMs(tf), now)
            save(symbol, tf, CTraderFeed.trendbars(store, symbol, tf, from, to))
            from = to
        }
    }

    /** 3 years, or 1 year before an older point A, or further if a download asked for it. In milliseconds. */
    private fun keepFrom(store: Store, symbol: String): Long {
        val usual = AnchorLogic.keepFrom(Anchors.oldest(store), System.currentTimeMillis() / 1000) * 1000
        val asked = store.long("historyFrom-$symbol")
        return if (asked > 0) minOf(usual, asked) else usual
    }

    /**
     * Fetches older candles, newest first, until [want] are saved and the history reaches [since] (seconds),
     * or the broker has no more. Never goes back past [floor] (milliseconds).
     */
    private fun backfill(
        store: Store, symbol: String, tf: String, want: Int, since: Long = Long.MAX_VALUE,
        floor: Long = keepFrom(store, symbol),
    ) {
        var to = number("SELECT MIN(t) FROM bars WHERE symbol=? AND tf=?", symbol, tf)?.times(1000) ?: System.currentTimeMillis()
        var empty = 0
        while (to > floor && empty < 3 && store.monitoring &&
            ((number("SELECT COUNT(*) FROM bars WHERE symbol=? AND tf=?", symbol, tf) ?: 0) < want ||
                (number("SELECT MIN(t) FROM bars WHERE symbol=? AND tf=?", symbol, tf) ?: Long.MAX_VALUE) > since)
        ) {
            val from = maxOf(to - CTraderLogic.chunkMs(tf), floor)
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

    /** Saved ranges as [symbol, tf, first, last]. Reads the phone only. */
    fun saved(): String {
        val out = JSONArray()
        readableDatabase.rawQuery("SELECT symbol,tf,MIN(t),MAX(t) FROM bars GROUP BY symbol,tf", null).use {
            while (it.moveToNext()) out.put(JSONArray().put(it.getString(0)).put(it.getString(1)).put(it.getLong(2)).put(it.getLong(3)))
        }
        return out.toString()
    }

    /** Candles on both sides of [at] (seconds), oldest first, for bar replay. Reads the phone only. */
    fun around(symbol: String, tf: String, at: Long): String {
        val out = read(symbol, tf, at).getJSONArray("candles")
        readableDatabase.rawQuery(
            "SELECT t,o,h,l,c,v FROM bars WHERE symbol=? AND tf=? AND t>=$at ORDER BY t LIMIT 3000",
            arrayOf(symbol, tf),
        ).use {
            while (it.moveToNext()) out.put(row(it))
        }
        return JSONObject().put("candles", out).toString()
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
