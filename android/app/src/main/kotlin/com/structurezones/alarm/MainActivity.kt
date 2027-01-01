package com.structurezones.alarm

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val io = Executors.newFixedThreadPool(3)
    private val structureWork = Executors.newSingleThreadExecutor()
    private val profileWork = Executors.newSingleThreadExecutor()
    private var soundResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        Notify.channels(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sz/native")
            .setMethodCallHandler { call, result -> handle(call, result) }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "sz/prices")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    CTraderFeed.watch(arguments as String) { bid, at -> runOnUiThread { events.success(listOf(bid, at)) } }
                }

                override fun onCancel(arguments: Any?) = CTraderFeed.unwatch()
            })
    }

    override fun onResume() {
        super.onResume()
        val s = Store(this)
        if (s.monitoring || s.ringing().isNotEmpty()) MonitorService.send(this, MonitorService.START)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val store = Store(this)
        val api = Api(this)
        fun background(work: () -> Any?) {
            io.execute {
                try {
                    val value = work()
                    runOnUiThread { result.success(value) }
                } catch (e: Exception) {
                    val code = (e as? ApiException)?.status?.toString() ?: "network"
                    val message = if (e is ApiException) e.message else "Can't reach the server. Check your internet."
                    runOnUiThread { result.error(code, message, null) }
                }
            }
        }
        when (call.method) {
            "state" -> result.success(mapOf(
                "signedIn" to (store.secret("password") != null && !store.prefs.getBoolean("rejected", false)),
                "monitoring" to store.monitoring,
                "lastSuccess" to store.long("lastSuccess"),
                "ringing" to store.ringing().size,
                "setupDone" to store.prefs.getBoolean("setupDone", false),
                "interval" to store.interval,
                "vibrate" to store.vibrate,
                "silenceLate" to store.rules.silenceLate,
                "mutedPairs" to store.rules.mutedPairs.toList(),
                "mutedTypes" to store.rules.mutedTypes.toList(),
                "sound" to soundName(store.sound),
                "checkedPairs" to store.set("checkedPairs").toList(),
                // Set by the ringing page; handed to Flutter once.
                "open" to store.prefs.getString("openChart", null)?.also { store.prefs.edit().remove("openChart").apply() },
            ))
            "localAlerts" -> result.success(LocalData.alerts(store))
            "readLocal" -> { LocalData.markRead(store, call.argument<List<String>>("ids")); result.success(null) }
            // Its own thread: a first history download is long and must not hold up prices.
            "structure" -> structureWork.execute {
                try {
                    val value = Anchors.structure(
                        applicationContext, call.argument<String>("symbol")!!, call.argument<String>("tf")!!,
                        call.argument<String>("broker") ?: "", call.argument<Number>("digits")?.toInt() ?: 5,
                    )
                    runOnUiThread { result.success(value) }
                } catch (e: Exception) {
                    runOnUiThread { result.error("structure", e.message ?: "Market structure failed.", null) }
                }
            }
            "anchorState" -> result.success(Anchors.state(store))
            "saveEa" -> background {
                Anchors.saveSettings(store, call.argument<String>("key")!!, call.argument<String>("broker")!!)
                if (store.monitoring) Anchors.sync(applicationContext, store, emptyList(), force = true)
                null
            }
            "login" -> background { api.login(call.argument<String>("username")!!, call.argument<String>("password")!!); null }
            "logout" -> {
                MonitorService.shutdown(this)
                background { api.logout(); null }
            }
            "request" -> background {
                if (!store.monitoring) throw ApiException(0, "The app is switched off. Turn it on from Home.")
                api.request(call.argument<String>("method")!!, call.argument<String>("path")!!, call.argument<String>("body"))
            }
            "setMonitoring" -> {
                if (call.argument<Boolean>("on") == true) {
                    // A new switch-on: alerts older than this moment never ring.
                    val now = System.currentTimeMillis()
                    store.prefs.edit().putLong("enabledAt", now).putLong("cursor", 0)
                        .putLong("failingSince", 0).putLong("lastSuccess", 0).remove("eaStale").commit()
                    store.monitoring = true
                    MonitorService.send(this, MonitorService.START)
                } else MonitorService.shutdown(this)
                result.success(null)
            }
            "save" -> {
                val edit = store.prefs.edit()
                call.argument<Int>("interval")?.let { edit.putInt("interval", it) }
                call.argument<Boolean>("vibrate")?.let { edit.putBoolean("vibrate", it) }
                call.argument<Boolean>("silenceLate")?.let { edit.putBoolean("silenceLate", it) }
                call.argument<Boolean>("setupDone")?.let { edit.putBoolean("setupDone", it) }
                call.argument<List<String>>("mutedPairs")?.let { edit.putStringSet("mutedPairs", it.toSet()) }
                call.argument<List<String>>("mutedTypes")?.let { edit.putStringSet("mutedTypes", it.toSet()) }
                call.argument<List<String>>("checkedPairs")?.let { edit.putStringSet("checkedPairs", it.toSet()) }
                edit.commit()
                if (store.monitoring) MonitorService.send(this, MonitorService.START)
                result.success(null)
            }
            "priceState" -> io.execute {
                val feed = try { CTraderFeed.prices(this).toString() } catch (e: Exception) { null }
                val value = mapOf(
                    "configured" to CTraderFeed.configured(store), "feedError" to CTraderFeed.error,
                    "feed" to feed, "alarms" to PriceAlarms.json(store),
                    "monitoring" to store.monitoring,
                    "dbPairs" to store.set("dbPairs").toList(),
                )
                runOnUiThread { result.success(value) }
            }
            "candles" -> background {
                if (!store.monitoring) throw ApiException(0, "The app is switched off. Turn it on from Home.")
                History.get(this).candles(store, call.argument<String>("symbol")!!, call.argument<String>("tf")!!)
            }
            // Its own thread: finer candles for a long range take a while.
            "profileBars" -> profileWork.execute {
                try {
                    if (!store.monitoring) throw ApiException(0, "The app is switched off. Turn it on from Home.")
                    val value = History.get(this).since(
                        store, call.argument<String>("symbol")!!, call.argument<String>("tf")!!,
                        call.argument<Number>("since")!!.toLong(),
                    )
                    runOnUiThread { result.success(value) }
                } catch (e: Exception) {
                    runOnUiThread { result.error("profile", e.message ?: "Volume data failed.", null) }
                }
            }
            "replaySaved" -> background { History.get(this).saved() }
            "replayBars" -> background {
                History.get(this).around(
                    call.argument<String>("symbol")!!, call.argument<String>("tf")!!,
                    call.argument<Number>("at")!!.toLong(),
                )
            }
            "olderCandles" -> background {
                History.get(this).read(
                    call.argument<String>("symbol")!!, call.argument<String>("tf")!!,
                    call.argument<Number>("before")!!.toLong(),
                ).toString()
            }
            "ctraderState" -> result.success(History.status() + mapOf(
                "configured" to CTraderFeed.configured(store), "connected" to CTraderFeed.connected,
                "error" to CTraderFeed.error, "live" to store.prefs.getBoolean("ctLive", false),
                "login" to store.prefs.getString("ctLogin", ""),
                "monitoring" to store.monitoring,
                "pairs" to store.set("dbPairs").sorted(),
            ))
            "saveCtrader" -> {
                // A blank field keeps the saved value.
                for (name in listOf("ctClientId", "ctSecret", "ctAccess", "ctRefresh")) {
                    call.argument<String>(name)?.trim()?.takeIf { it.isNotEmpty() }?.let { store.putSecret(name, it) }
                }
                store.prefs.edit().putBoolean("ctLive", call.argument<Boolean>("live") == true)
                    .putString("ctLogin", call.argument<String>("login")!!.trim()).commit()
                CTraderFeed.reset()
                result.success(null)
            }
            "downloadHistory" -> {
                if (store.monitoring) {
                    History.download(
                        applicationContext, call.argument<String>("symbol") ?: "",
                        call.argument<Int>("years") ?: 3,
                    )
                }
                result.success(null)
            }
            "loadShapes" -> result.success(store.prefs.getString("shapes-" + call.argument<String>("symbol"), "[]"))
            "saveShapes" -> {
                store.prefs.edit().putString("shapes-" + call.argument<String>("symbol"), call.argument<String>("json")).apply()
                result.success(null)
            }
            "loadProfile" -> result.success(store.prefs.getString("volumeProfile", "{}"))
            "saveProfile" -> {
                store.prefs.edit().putString("volumeProfile", call.argument<String>("json")).apply()
                result.success(null)
            }
            "addPriceAlarm" -> {
                PriceAlarms.add(
                    store, call.argument<String>("symbol")!!,
                    call.argument<Number>("low")!!.toDouble(), call.argument<Number>("high")!!.toDouble(),
                    call.argument<Number>("digits")?.toInt() ?: 5,
                    call.argument<String>("when"),
                )
                result.success(null)
            }
            "setPriceAlarm" -> {
                PriceAlarms.set(store, call.argument<String>("id")!!, call.argument<Boolean>("on")!!)
                result.success(null)
            }
            "deletePriceAlarm" -> {
                PriceAlarms.delete(store, call.argument<String>("id")!!)
                result.success(null)
            }
            "trades" -> result.success(Trades.json(store))
            "saveTrade" -> {
                Trades.save(store, org.json.JSONObject(call.argument<String>("json")!!))
                result.success(null)
            }
            "deleteTrade" -> { Trades.delete(store, call.argument<String>("id")!!); result.success(null) }
            "ignoreHit" -> { Trades.ignoreHit(store, call.argument<String>("id")!!); result.success(null) }
            "syncTrades" -> background {
                if (!store.monitoring) throw ApiException(0, "The app is switched off. Turn it on from Home.")
                Trades.sync(store, api)
                null
            }
            "testAlarm" -> { MonitorService.send(this, MonitorService.TEST); result.success(null) }
            "stopAlarm" -> { MonitorService.send(this, MonitorService.STOP_ALARM); result.success(null) }
            "pickSound" -> {
                soundResult = result
                val pick = Intent(RingtoneManager.ACTION_RINGTONE_PICKER)
                    .putExtra(RingtoneManager.EXTRA_RINGTONE_TYPE, RingtoneManager.TYPE_ALARM)
                    .putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false)
                    .putExtra(RingtoneManager.EXTRA_RINGTONE_EXISTING_URI, store.sound?.let { Uri.parse(it) })
                startActivityForResult(pick, 7)
            }
            "permissions" -> result.success(mapOf(
                "notifications" to Notify.manager(this).areNotificationsEnabled(),
                "fullScreen" to (Build.VERSION.SDK_INT < 34 || Notify.manager(this).canUseFullScreenIntent()),
                "battery" to getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName),
                "maker" to Build.MANUFACTURER,
            ))
            "openPermission" -> { openPermission(call.argument<String>("name")!!); result.success(null) }
            else -> result.notImplemented()
        }
    }

    private fun soundName(uri: String?): String =
        uri?.let { RingtoneManager.getRingtone(this, Uri.parse(it))?.getTitle(this) } ?: "Default alarm"

    private fun tryStart(intent: Intent): Boolean = try { startActivity(intent); true } catch (e: Exception) { false }

    private fun openPermission(name: String) {
        val app = Uri.parse("package:$packageName")
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)
        when (name) {
            "notifications" -> {
                val asked = Store(this).prefs.getBoolean("askedNotify", false)
                if (Build.VERSION.SDK_INT >= 33 && !asked &&
                    checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                ) {
                    Store(this).prefs.edit().putBoolean("askedNotify", true).apply()
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 8)
                } else tryStart(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
            }
            "fullScreen" -> if (Build.VERSION.SDK_INT >= 34) {
                if (!tryStart(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, app))) tryStart(details)
            }
            "battery" -> if (!tryStart(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, app))) tryStart(details)
            "autostart" -> {
                // Vendor screens differ between versions; fall back to the app's settings page.
                val screens = listOf(
                    "com.transsion.phonemaster" to "com.cyin.himgr.autostart.AutoStartActivity",
                    "com.miui.securitycenter" to "com.miui.permcenter.autostart.AutoStartManagementActivity",
                    "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
                    "com.oplus.safecenter" to "com.oplus.safecenter.startupapp.view.StartupAppListActivity",
                    "com.samsung.android.lool" to "com.samsung.android.sm.ui.battery.BatteryActivity",
                )
                val opened = screens.any { tryStart(Intent().setComponent(ComponentName(it.first, it.second))) }
                if (!opened) tryStart(details)
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 7) return
        if (resultCode == Activity.RESULT_OK) {
            @Suppress("DEPRECATION")
            val uri = data?.getParcelableExtra<Uri>(RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
            Store(this).prefs.edit().putString("sound", uri?.toString()).apply()
        }
        soundResult?.success(null)
        soundResult = null
    }
}
