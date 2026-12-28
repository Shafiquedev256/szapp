package com.structurezones.alarm

import android.app.Activity
import android.app.KeyguardManager
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.ViewGroup.LayoutParams
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONObject

/** Native ringing page so it appears instantly over the lock screen. */
class RingActivity : Activity() {
    private val handler = Handler(Looper.getMainLooper())
    private var shown = -1
    private val refresh = object : Runnable {
        override fun run() {
            render()
            handler.postDelayed(this, 1000)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        }
        @Suppress("DEPRECATION")
        window.addFlags(
            WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
        )
    }

    override fun onResume() { super.onResume(); shown = -1; handler.post(refresh) }
    override fun onPause() { handler.removeCallbacks(refresh); super.onPause() }

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private fun label(text: String, size: Float, color: Int = Color.WHITE) = TextView(this).apply {
        this.text = text
        textSize = size
        setTextColor(color)
        gravity = Gravity.CENTER
        setPadding(0, dp(4), 0, dp(4))
    }

    private fun button(text: String, onTap: () -> Unit) = Button(this).apply {
        this.text = text
        textSize = 22f
        isAllCaps = false
        setOnClickListener { onTap() }
        layoutParams = LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(76)).apply { topMargin = dp(12) }
    }

    private fun render() {
        val alerts = Store(this).ringing().map { it.toAlert() }
        if (alerts.isEmpty()) { finish(); return }
        if (alerts.size == shown) return
        shown = alerts.size
        val list = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER }
        alerts.asReversed().forEach {
            val color = if (it.direction == "bullish") Color.rgb(74, 222, 128) else Color.rgb(248, 113, 113)
            list.addView(label(it.title(), 30f, color).apply { setOnClickListener { _ -> open(it) } })
            list.addView(label(it.detail(), 18f).apply { setOnClickListener { _ -> open(it) } })
        }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.rgb(13, 27, 42))
            setPadding(dp(24), dp(48), dp(24), dp(32))
            addView(ScrollView(this@RingActivity).apply { isFillViewport = true; addView(list) },
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
            addView(button(if (alerts.size == 1) "Stop" else "Stop all") {
                MonitorService.send(this@RingActivity, MonitorService.STOP_ALARM)
                finish()
            })
            addView(button("Open chart") { open(alerts.last()) })
        }
        setContentView(root)
    }

    /** Opens the app; the alarm keeps ringing until Stop. */
    private fun open(alert: Alert) {
        val go = {
            if (alert.id != "test") {
                Store(this).prefs.edit().putString(
                    "openChart",
                    JSONObject().put("pairId", alert.pairId).put("symbol", alert.symbol)
                        .put("type", alert.type).put("timeframe", alert.timeframe).toString(),
                ).commit()
            }
            startActivity(Intent(this, MainActivity::class.java))
            finish()
        }
        val guard = getSystemService(KeyguardManager::class.java)
        if (Build.VERSION.SDK_INT >= 26 && guard.isKeyguardLocked) {
            guard.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
                override fun onDismissSucceeded() { go() }
            })
        } else go()
    }
}
