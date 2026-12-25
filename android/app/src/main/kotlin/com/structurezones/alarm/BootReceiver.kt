package com.structurezones.alarm

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Restarts monitoring after a reboot, an app update, or if the system killed the service. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!Store(context).monitoring) return
        try {
            MonitorService.send(context, MonitorService.START)
        } catch (e: Exception) {
            Notify.channels(context)
            Notify.warn(context, Notify.SERVER_ID, "Monitoring stopped", "Open the app to restart it.")
        }
    }
}
