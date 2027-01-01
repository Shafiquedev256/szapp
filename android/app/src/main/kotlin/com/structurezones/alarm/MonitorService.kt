package com.structurezones.alarm

import android.app.AlarmManager
import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.time.Instant
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

class MonitorService : Service() {
    companion object {
        const val START = "start"
        const val STOP_ALARM = "stopAlarm"
        const val TEST = "test"
        const val REPOST = "repost"

        fun send(c: Context, action: String) {
            c.startForegroundService(Intent(c, MonitorService::class.java).setAction(action))
        }

        /** Master switch off: stops the service, sound, requests and restarts. */
        fun shutdown(c: Context) {
            val store = Store(c)
            store.monitoring = false
            store.stopRinging()
            CTraderFeed.close()
            c.getSystemService(AlarmManager::class.java).cancel(watchdog(c))
            c.stopService(Intent(c, MonitorService::class.java))
            Notify.manager(c).cancelAll()
        }

        private fun watchdog(c: Context): PendingIntent = PendingIntent.getBroadcast(
            c, 1, Intent(c, BootReceiver::class.java).setAction("watchdog"),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private lateinit var store: Store
    private lateinit var api: Api
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private var next: ScheduledFuture<*>? = null
    private var player: MediaPlayer? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var status = "Starting…"
    private var lastPairsCheck = 0L
    private lateinit var watcher: PriceWatcher
    private lateinit var confirmations: ConfirmWatcher
    private lateinit var trades: TradeWatcher
    private var lastTradeSync = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        store = Store(this)
        api = Api(this)
        Notify.channels(this)
        val onHit = { hits: List<JSONObject> ->
            if (store.monitoring) {
                store.addRinging(hits)
                ring()
            }
        }
        watcher = PriceWatcher(this, store, onHit)
        confirmations = ConfirmWatcher(this, store, onHit)
        trades = TradeWatcher(this, store, onHit)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        foreground()
        when (intent?.action) {
            STOP_ALARM -> {
                silence()
                store.stopRinging()
                Notify.manager(this).cancel(Notify.ALARM_ID)
                if (store.monitoring) worker.execute { flushRead() }
                else { stopSelf(); return START_NOT_STICKY }
            }
            TEST -> {
                store.addRinging(listOf(JSONObject()
                    .put("_id", "test").put("alertId", "test").put("symbol", "TEST")
                    .put("type", "BOS").put("direction", "bullish").put("timeframe", "H1")
                    .put("price", 1.2345).put("digits", 4).put("receivedAt", Instant.now().toString())))
                ring()
            }
            REPOST -> if (store.ringing().isNotEmpty()) ring()
            else -> {
                if (!store.monitoring && store.ringing().isEmpty()) { stopSelf(); return START_NOT_STICKY }
                if (store.ringing().isNotEmpty()) ring() // resume after being killed
                if (store.monitoring) schedule(0)
            }
        }
        if (store.monitoring) { holdAwake(); armWatchdog(); watcher.start(); confirmations.start(); trades.start() }
        return START_STICKY
    }

    private fun foreground() {
        val n = Notify.monitor(this, status)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(Notify.MONITOR_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(Notify.MONITOR_ID, n)
        }
    }

    private fun holdAwake() {
        if (wakeLock?.isHeld == true) return
        wakeLock = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "sz:monitor").apply { acquire() }
    }

    private fun armWatchdog() {
        getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(
            AlarmManager.ELAPSED_REALTIME_WAKEUP,
            SystemClock.elapsedRealtime() + 10 * 60_000, watchdog(this),
        )
    }

    @Synchronized private fun schedule(seconds: Long) {
        next?.cancel(false)
        next = worker.schedule({
            try { poll() } catch (e: Exception) { failed(e) }
            if (store.monitoring) schedule(store.interval.toLong())
        }, seconds, TimeUnit.SECONDS)
    }

    private fun serverNow() = System.currentTimeMillis() + store.long("clockOffset")

    private fun poll() {
        if (!store.monitoring) return
        flushRead()
        syncTrades()
        // Switch-on time is stored in phone time and compared in server time.
        val enabled = store.long("enabledAt") + store.long("clockOffset")
        val since = Instant.ofEpochMilli(Logic.since(store.long("cursor"), enabled)).toString()
        val text = api.request("GET", "/api/alerts?since=${URLEncoder.encode(since, "UTF-8")}&limit=500")
        if (!store.monitoring) return
        val array = JSONObject(text).optJSONArray("alerts") ?: JSONArray()
        val raw = (0 until array.length()).map { array.getJSONObject(it) }
        val byId = raw.associateBy { it.toAlert().alertId }
        val seen = store.list("seen")
        // Recheck with the offset learned from this response (matters on the very first poll).
        val threshold = store.long("enabledAt") + store.long("clockOffset") - 2000
        val fresh = Logic.fresh(raw.map { it.toAlert() }, seen.toSet(), threshold)
        val rules = store.rules
        val loud = fresh.filter { Logic.shouldRing(it, rules) }
            // The phone may already have rung for this H4 confirmation.
            .filter {
                it.type != "CONFIRMATION" || it.timeframe != "H4" ||
                    LocalData.claimRing(store, "ea", it.symbol, it.direction, it.late)
            }
            .map { byId.getValue(it.alertId) }
        if (loud.isNotEmpty()) store.addRinging(loud)
        store.saveList("seen", (seen + fresh.map { it.alertId }).takeLast(3000))
        raw.maxOfOrNull { it.toAlert().receivedAt }?.let {
            if (it > store.long("cursor")) store.setLong("cursor", it)
        }
        if (loud.isNotEmpty()) ring()
        succeeded()
        checkEa()
    }

    private fun succeeded() {
        store.setLong("lastSuccess", System.currentTimeMillis())
        store.setLong("failingSince", 0)
        Notify.manager(this).cancel(Notify.SERVER_ID)
        Notify.manager(this).cancel(Notify.AUTH_ID)
        show("Last check " + SimpleDateFormat("HH:mm:ss", Locale.getDefault()).format(Date()))
    }

    private fun failed(e: Exception) {
        if (!store.monitoring) return
        val auth = e is ApiException && e.status == 401
        if (auth) Notify.warn(this, Notify.AUTH_ID, "Sign-in needed", "Alerts are not being checked. Open the app and sign in.")
        val since = store.long("failingSince")
        if (since == 0L) store.setLong("failingSince", System.currentTimeMillis())
        else if (!auth && System.currentTimeMillis() - since >= Logic.UNREACHABLE_MS) {
            Notify.warn(this, Notify.SERVER_ID, "Server unreachable", "No successful check for over 5 minutes.")
        }
        show("Check failed: ${e.message ?: "network error"}")
    }

    private fun show(text: String) {
        status = text
        if (store.monitoring) Notify.manager(this).notify(Notify.MONITOR_ID, Notify.monitor(this, text))
    }

    private fun checkEa() {
        if (SystemClock.elapsedRealtime() - lastPairsCheck < 60_000) return
        lastPairsCheck = SystemClock.elapsedRealtime()
        try {
            val pairs = JSONObject(api.request("GET", "/api/pairs")).optJSONArray("pairs") ?: return
            syncZones(pairs)
            try {
                Anchors.sync(this, store, (0 until pairs.length()).map { pairs.getJSONObject(it).optString("broker") })
            } catch (_: Exception) { /* keeps the saved starting points */ }
            val stale = (0 until pairs.length()).map { pairs.getJSONObject(it) }
                .filter { serverNow() - parseTime(it.optString("eaLastSeen")) > Logic.EA_STALE_MS }
                .map { it.optString("symbol") }.sorted()
            val key = stale.joinToString(", ")
            if (key == store.prefs.getString("eaStale", "")) return
            store.prefs.edit().putString("eaStale", key).apply()
            if (stale.isEmpty()) Notify.manager(this).cancel(Notify.EA_ID)
            else Notify.warn(this, Notify.EA_ID, "MT5 EA offline", "No EA signal for over 3 minutes: $key")
        } catch (_: Exception) { /* the alerts check already reports connection problems */ }
    }

    /** Saved on the phone, so zones stay watched when the EA or the server is offline. */
    private fun syncZones(pairs: JSONArray) {
        try {
            val zones = JSONObject(api.request("GET", "/api/zones?state=active")).optJSONArray("zones") ?: return
            if (store.monitoring) {
                PriceAlarms.sync(store, zones, pairs)
                LocalData.saveZones(store, zones, pairs)
            }
        } catch (_: Exception) { /* keeps the last saved zones */ }
    }

    private fun flushRead() {
        val ids = store.list("pendingRead")
        if (ids.isEmpty() || !store.monitoring) return
        try {
            api.request("PATCH", "/api/alerts", JSONObject().put("ids", JSONArray(ids)).put("read", true).toString())
            store.sentRead(ids)
        } catch (_: Exception) { /* offline: retried on the next check */ }
    }

    /** Changes go at once; otherwise a fetch every 5 minutes. */
    private fun syncTrades() {
        if (!Trades.pending(store) && SystemClock.elapsedRealtime() - lastTradeSync < 5 * 60_000) return
        try {
            Trades.sync(store, api)
            lastTradeSync = SystemClock.elapsedRealtime()
        } catch (_: Exception) { /* kept on the phone and retried on the next check */ }
    }

    @Synchronized private fun ring() {
        val alerts = store.ringing().map { it.toAlert() }
        if (alerts.isEmpty()) return
        val screen = PendingIntent.getActivity(
            this, 2, Intent(this, RingActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        fun service(code: Int, action: String) = PendingIntent.getForegroundService(
            this, code, Intent(this, MonitorService::class.java).setAction(action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n = Notification.Builder(this, "alarm")
            .setSmallIcon(R.drawable.ic_stat)
            .setContentTitle(if (alerts.size == 1) alerts[0].title() else "${alerts.size} alerts")
            .setContentText(alerts.last().detail())
            .setCategory(Notification.CATEGORY_ALARM)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setContentIntent(screen)
            .setFullScreenIntent(screen, true)
            .setDeleteIntent(service(4, REPOST)) // Android 14+ lets ongoing notifications be swiped
            .addAction(Notification.Action.Builder(null, if (alerts.size == 1) "Stop" else "Stop all", service(3, STOP_ALARM)).build())
            .build()
        Notify.manager(this).notify(Notify.ALARM_ID, n)
        holdAwake()
        startSound()
    }

    private fun startSound() {
        if (player != null) return
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
        val choices = listOfNotNull(
            store.sound?.let { Uri.parse(it) },
            RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM),
            RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
        )
        for (uri in choices) {
            val p = MediaPlayer()
            try {
                p.setAudioAttributes(attrs)
                p.setDataSource(this, uri)
                p.isLooping = true
                p.setWakeMode(this, PowerManager.PARTIAL_WAKE_LOCK)
                p.prepare()
                p.start()
                player = p
                break
            } catch (e: Exception) { p.release() }
        }
        if (store.vibrate) {
            @Suppress("DEPRECATION")
            (getSystemService(Context.VIBRATOR_SERVICE) as Vibrator)
                .vibrate(VibrationEffect.createWaveform(longArrayOf(0, 800, 600), 0), attrs)
        }
    }

    @Synchronized private fun silence() {
        player?.release()
        player = null
        @Suppress("DEPRECATION")
        (getSystemService(Context.VIBRATOR_SERVICE) as Vibrator).cancel()
    }

    override fun onDestroy() {
        watcher.stop()
        confirmations.stop()
        trades.stop()
        silence()
        worker.shutdownNow()
        if (wakeLock?.isHeld == true) wakeLock?.release()
        super.onDestroy()
    }
}
