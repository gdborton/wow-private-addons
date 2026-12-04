package com.autocrafter.remote

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != Intent.ACTION_BOOT_COMPLETED) return
        if (!Prefs.isMonitoring(context)) return
        if (Prefs.parseLink(Prefs.getLink(context)) == null) return
        MonitorService.start(context)
    }
}
