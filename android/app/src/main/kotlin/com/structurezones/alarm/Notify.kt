package com.structurezones.alarm

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent

object Notify {
    const val MONITOR_ID = 1
    const val ALARM_ID = 2
    const val SERVER_ID = 3
    const val EA_ID = 4
    const val AUTH_ID = 5
    const val PRICE_ID = 6
    const val CONFIRM_ID = 7
    const val TRADE_ID = 8

    fun manager(c: Context) = c.getSystemService(NotificationManager::class.java)

    fun channels(c: Context) {
        val alarm = NotificationChannel("alarm", "Ringing alarm", NotificationManager.IMPORTANCE_HIGH)
        alarm.setSound(null, null) // sound is played on the alarm stream by the service
        alarm.enableVibration(false)
        alarm.lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        manager(c).createNotificationChannels(
            listOf(
                alarm,
                NotificationChannel("monitor", "Monitoring status", NotificationManager.IMPORTANCE_LOW),
                NotificationChannel("warn", "Warnings", NotificationManager.IMPORTANCE_DEFAULT),
            )
        )
    }

    fun openApp(c: Context): PendingIntent = PendingIntent.getActivity(
        c, 0, Intent(c, MainActivity::class.java),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    fun monitor(c: Context, text: String): Notification = Notification.Builder(c, "monitor")
        .setSmallIcon(R.drawable.ic_stat)
        .setContentTitle("Structure & Zones")
        .setContentText(text)
        .setOngoing(true)
        .setOnlyAlertOnce(true)
        .setContentIntent(openApp(c))
        .build()

    fun warn(c: Context, id: Int, title: String, text: String) {
        manager(c).notify(
            id, Notification.Builder(c, "warn")
                .setSmallIcon(R.drawable.ic_stat)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setContentIntent(openApp(c))
                .setAutoCancel(true)
                .build()
        )
    }
}
