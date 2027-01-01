package com.structurezones.alarm

import android.content.Context
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** One cTrader Open API connection (JSON over WebSocket), shared by the service and the screens. */
object CTraderFeed {
    private val client = OkHttpClient()
    private val pending = ConcurrentHashMap<String, ArrayBlockingQueue<JSONObject>>()
    private val bids = ConcurrentHashMap<Long, Double>()
    private val asks = ConcurrentHashMap<Long, Double>()
    private val subscribed = ConcurrentHashMap.newKeySet<Long>()
    @Volatile private var socket: WebSocket? = null
    @Volatile private var ready = false
    @Volatile var error = ""
        private set
    @Volatile private var symbols = mapOf<String, Long>()
    private var account = 0L
    private var retryAt = 0L
    @Volatile private var lastUse = 0L
    private var lastHistory = 0L
    /** The symbol on the open chart, told of every tick: (bid, time in ms). */
    @Volatile private var watcher: Pair<String, (Double, Long) -> Unit>? = null

    fun watch(symbol: String, onTick: (Double, Long) -> Unit) {
        watcher = symbol to onTick
        // Time 0: a saved price must never open a new candle (the market may be closed).
        idOf(symbol)?.let { id -> bids[id]?.let { onTick(it, 0L) } }
    }

    fun unwatch() { watcher = null }

    init {
        // Heartbeat keeps the socket open; an unused socket is closed to save battery and data.
        Executors.newSingleThreadScheduledExecutor().scheduleWithFixedDelay({
            try {
                if (System.currentTimeMillis() - lastUse > 90_000) close()
                else socket?.send(JSONObject().put("payloadType", 51).put("payload", JSONObject()).toString())
            } catch (_: Exception) {}
        }, 10, 10, TimeUnit.SECONDS)
    }

    fun configured(s: Store) = listOf("ctClientId", "ctSecret", "ctAccess").all { s.secret(it) != null }

    val connected get() = ready

    /** Not synchronized: the main thread must never wait for a connect in progress. */
    fun close() {
        ready = false
        socket?.cancel()
        socket = null
        bids.clear()
        asks.clear()
        subscribed.clear()
        pending.values.forEach { it.offer(JSONObject()) }
    }

    /** Forget a failed attempt, so new credentials are tried at once. */
    fun reset() {
        close()
        retryAt = 0
        error = ""
    }

    private fun call(type: Int, payload: JSONObject): JSONObject {
        val id = UUID.randomUUID().toString()
        val box = ArrayBlockingQueue<JSONObject>(1)
        pending[id] = box
        try {
            val sent = socket?.send(
                JSONObject().put("clientMsgId", id).put("payloadType", type).put("payload", payload).toString()
            )
            if (sent != true) throw ApiException(0, "cTrader is not connected.")
            val reply = box.poll(15, TimeUnit.SECONDS) ?: throw ApiException(0, "cTrader did not answer.")
            val body = reply.optJSONObject("payload") ?: JSONObject()
            val replyType = reply.optInt("payloadType")
            if (replyType == 0) throw ApiException(0, "Connection to cTrader was lost.")
            if (replyType == 2142 || replyType == 50) {
                throw ApiException(0, "cTrader: ${body.optString("errorCode")} ${body.optString("description")}")
            }
            return body
        } finally {
            pending.remove(id)
        }
    }

    private val listener = object : WebSocketListener() {
        override fun onMessage(webSocket: WebSocket, text: String) {
            if (webSocket !== socket) return
            val m = JSONObject(text)
            val body = m.optJSONObject("payload") ?: JSONObject()
            val box = pending[m.optString("clientMsgId")]
            if (box != null) { box.offer(m); return }
            when (m.optInt("payloadType")) {
                2131 -> {
                    val id = body.getLong("symbolId")
                    // A tick carries only the side that changed.
                    if (body.has("ask")) asks[id] = CTraderLogic.price(body.getLong("ask"))
                    if (!body.has("bid")) return
                    val bid = CTraderLogic.price(body.getLong("bid"))
                    bids[id] = bid
                    watcher?.let { (symbol, onTick) ->
                        if (idOf(symbol) == id) onTick(bid, body.optLong("timestamp", System.currentTimeMillis()))
                    }
                }
                2147, 2148, 2164 -> drop(webSocket, "cTrader ended the session.")
            }
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) =
            drop(webSocket, "Can't reach cTrader.")

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) =
            drop(webSocket, "cTrader closed the connection.")
    }

    private fun drop(from: WebSocket, why: String) {
        if (from !== socket) return
        ready = false
        socket = null
        bids.clear()
        asks.clear()
        subscribed.clear()
        error = why
        from.cancel()
        pending.values.forEach { it.offer(JSONObject()) }
    }

    @Synchronized private fun connect(store: Store) {
        lastUse = System.currentTimeMillis()
        if (ready) return
        if (!configured(store)) throw ApiException(0, "Add your cTrader keys first.")
        if (System.currentTimeMillis() < retryAt) throw ApiException(0, error)
        try {
            close()
            val live = store.prefs.getBoolean("ctLive", false)
            val host = if (live) "live.ctraderapi.com" else "demo.ctraderapi.com"
            socket = client.newWebSocket(Request.Builder().url("wss://$host:5036").build(), listener)
            call(2100, JSONObject().put("clientId", store.secret("ctClientId")).put("clientSecret", store.secret("ctSecret")))
            account = try {
                authAccount(store, live)
            } catch (e: ApiException) {
                if (e.message?.contains("TOKEN") != true) throw e
                refresh(store)
                authAccount(store, live)
            }
            val list = call(2114, forAccount()).getJSONArray("symbol")
            symbols = (0 until list.length()).map { list.getJSONObject(it) }
                .filter { it.optBoolean("enabled", true) }
                .associate { CTraderLogic.symbolKey(it.optString("symbolName")) to it.getLong("symbolId") }
            ready = true
            error = ""
        } catch (e: Exception) {
            error = e.message ?: "Can't reach cTrader."
            retryAt = System.currentTimeMillis() + if ("TOKEN" in error || "AUTH" in error) 60_000 else 10_000
            close()
            throw ApiException(0, error)
        }
    }

    private fun forAccount() = JSONObject().put("ctidTraderAccountId", account)

    private fun authAccount(store: Store, live: Boolean): Long {
        val token = store.secret("ctAccess")
        val all = call(2149, JSONObject().put("accessToken", token)).getJSONArray("ctidTraderAccount")
        val login = store.prefs.getString("ctLogin", "")!!
        val match = (0 until all.length()).map { all.getJSONObject(it) }
            .filter { it.optBoolean("isLive") == live && (login.isEmpty() || it.optString("traderLogin") == login) }
        if (match.size != 1) throw ApiException(0, if (match.isEmpty()) "No matching cTrader account."
            else "Several accounts: enter the account number.")
        val id = match[0].getLong("ctidTraderAccountId")
        call(2102, JSONObject().put("ctidTraderAccountId", id).put("accessToken", token))
        return id
    }

    /** A refresh token works once, so the new pair is saved straight away. */
    private fun refresh(store: Store) {
        val token = store.secret("ctRefresh") ?: throw ApiException(0, "cTrader TOKEN expired. Enter a new one.")
        val r = call(2173, JSONObject().put("refreshToken", token))
        store.putSecret("ctAccess", r.getString("accessToken"))
        store.putSecret("ctRefresh", r.getString("refreshToken"))
    }

    private fun idOf(symbol: String): Long? =
        PriceLogic.quoteKey(symbols.keys, symbol)?.let { symbols[it] }

    @Synchronized private fun subscribe(ids: List<Long>) {
        val new = ids.filter { it !in subscribed }.distinct()
        if (new.isEmpty()) return
        call(2127, forAccount().put("symbolId", JSONArray(new)).put("subscribeToSpotTimestamp", true))
        subscribed.addAll(new)
    }

    /** Same shape the price server returned: {connected, prices: {SYMBOL: {bid}}}. */
    fun prices(context: Context): JSONObject {
        val store = Store(context)
        connect(store)
        val alarms = JSONArray(PriceAlarms.json(store))
        val wanted = store.set("dbPairs") + (0 until alarms.length()).map { alarms.getJSONObject(it).optString("symbol") } +
            Trades.open(store).map { it.optString("symbol") }
        subscribe(wanted.mapNotNull { idOf(it) })
        val out = JSONObject()
        for ((name, id) in symbols) bids[id]?.let { out.put(name, JSONObject().put("bid", it).putOpt("ask", asks[id])) }
        return JSONObject().put("connected", ready).put("prices", out)
    }

    /** Candles with open time in [fromMs, toMs], as [seconds, open, high, low, close, tickVolume]. */
    fun trendbars(store: Store, symbol: String, tf: String, fromMs: Long, toMs: Long): List<JSONArray> {
        connect(store)
        val id = idOf(symbol) ?: throw ApiException(0, "$symbol is not on this cTrader account.")
        subscribe(listOf(id))
        throttle()
        val reply = call(2137, forAccount().put("symbolId", id).put("period", CTraderLogic.PERIODS.getValue(tf))
            .put("fromTimestamp", fromMs).put("toTimestamp", toMs))
        if (reply.optBoolean("hasMore") && toMs - fromMs > 3_600_000) {
            val middle = (fromMs + toMs) / 2
            return trendbars(store, symbol, tf, fromMs, middle) + trendbars(store, symbol, tf, middle, toMs)
        }
        val bars = reply.optJSONArray("trendbar") ?: return emptyList()
        return (0 until bars.length()).map {
            val b = bars.getJSONObject(it)
            val low = b.getLong("low")
            JSONArray().put(b.getLong("utcTimestampInMinutes") * 60)
                .put(CTraderLogic.price(low + b.optLong("deltaOpen")))
                .put(CTraderLogic.price(low + b.optLong("deltaHigh")))
                .put(CTraderLogic.price(low))
                .put(CTraderLogic.price(low + b.optLong("deltaClose")))
                .put(b.optLong("volume"))
        }
    }

    /** cTrader allows 5 history requests a second. */
    @Synchronized private fun throttle() {
        val wait = lastHistory + 250 - System.currentTimeMillis()
        if (wait > 0) Thread.sleep(wait)
        lastHistory = System.currentTimeMillis()
        lastUse = lastHistory
    }
}
