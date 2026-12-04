package com.autocrafter.remote

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.IBinder
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.DateFormat
import java.util.Date

class MonitorService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var loopJob: Job? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannels()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                Prefs.setMonitoring(this, false)
                stopMonitor()
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                Prefs.setMonitoring(this, true)
                startMonitor()
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        loopJob?.cancel()
        scope.cancel()
        StatusBus.publish(StatusBus.Snapshot(monitoring = false, note = "Monitoring stopped"))
        super.onDestroy()
    }

    private fun startMonitor() {
        val endpoint = Prefs.parseLink(Prefs.getLink(this))
        if (endpoint == null) {
            StatusBus.publish(StatusBus.Snapshot(error = "Paste a valid phone link first."))
            Prefs.setMonitoring(this, false)
            stopSelf()
            return
        }

        val notification = buildStatusNotification("Connecting…", "Polling ${endpoint.baseUrl}")
        ServiceCompat.startForeground(
            this,
            STATUS_ID,
            notification,
            if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
        )

        if (loopJob?.isActive == true) return
        loopJob = scope.launch {
            var lastSignature = ""
            while (isActive) {
                try {
                    val state = withContext(Dispatchers.IO) { RemoteApi.status(endpoint) }
                    val game = state.game
                    val action = game?.action ?: if (state.linkHidden) "Hidden" else "—"
                    val crafting = game?.crafting == true || game?.live == true || action == "craft"
                    val presence = when (game?.afk) {
                        true -> "AFK"
                        false -> "HERE"
                        null -> "—"
                    }
                    val activity = if (crafting) "CRAFTING" else "IDLE"
                    val detail = game?.detail.orEmpty().ifBlank {
                        state.autoNote.ifBlank { state.captureNote.ifBlank { state.error } }
                    }
                    val whenText = when {
                        state.error.isNotBlank() -> state.error
                        game == null -> state.captureNote.ifBlank { "Looking for game / data link" }
                        state.updatedAt != null -> "Updated " + DateFormat.getTimeInstance(DateFormat.MEDIUM)
                            .format(Date(state.updatedAt))
                        else -> "Connected"
                    }
                    StatusBus.publish(
                        StatusBus.Snapshot(
                            monitoring = true,
                            state = state,
                            note = whenText,
                        )
                    )
                    val left = game?.left ?: 0
                    val eta = game?.eta ?: 0
                    val statusBody = buildString {
                        append("$presence · $activity")
                        if (left > 0) append(" · $left left")
                        if (eta > 0) append(" · ETA ${eta}s")
                        if (detail.isNotBlank()) append(" · $detail")
                    }
                    updateStatusNotification(action.replaceFirstChar { it.uppercase() }, statusBody)

                    val alert = game?.alert ?: 0L
                    val urgent = game?.urgent == true
                    val signature = listOf(
                        action,
                        presence,
                        activity,
                        left.toString(),
                        urgent.toString(),
                        alert.toString(),
                    ).joinToString("|")

                    if (alert > Prefs.getLastAlert(this@MonitorService) && alert > 0) {
                        Prefs.setLastAlert(this@MonitorService, alert)
                        notifyAlert(
                            title = getString(R.string.notif_alert_title),
                            body = game?.hint?.takeIf { it.isNotBlank() }
                                ?: "$action — ${detail.ifBlank { "Check the remote" }}",
                        )
                        vibrateAlert()
                    } else if (urgent && signature != lastSignature) {
                        notifyAlert(
                            title = getString(R.string.notif_alert_title),
                            body = game?.hint?.takeIf { it.isNotBlank() }
                                ?: "$action — ${detail.ifBlank { "Urgent" }}",
                        )
                        vibrateAlert()
                    } else if (!crafting && lastSignature.contains("CRAFTING") && signature != lastSignature) {
                        notifyAlert(
                            title = "Crafting finished",
                            body = detail.ifBlank { "Queue is idle" },
                        )
                    }
                    lastSignature = signature
                } catch (error: Exception) {
                    val message = error.message ?: "Connection failed"
                    StatusBus.publish(
                        StatusBus.Snapshot(
                            monitoring = true,
                            error = message,
                            note = "Retrying…",
                        )
                    )
                    updateStatusNotification("Offline", message)
                }
                delay(POLL_MS)
            }
        }
    }

    private fun stopMonitor() {
        loopJob?.cancel()
        loopJob = null
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val status = NotificationChannel(
            CHANNEL_STATUS,
            getString(R.string.channel_status),
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Keeps Auto Crafter polling while the screen is off"
            setShowBadge(false)
        }
        val alert = NotificationChannel(
            CHANNEL_ALERT,
            getString(R.string.channel_alert),
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "Fires when the craft queue needs attention"
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 300, 120, 300, 120, 300)
            setSound(
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_EVENT)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
        }
        manager.createNotificationChannel(status)
        manager.createNotificationChannel(alert)
    }

    private fun openAppIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun stopIntent(): PendingIntent {
        val intent = Intent(this, MonitorService::class.java).apply { action = ACTION_STOP }
        return PendingIntent.getService(
            this,
            1,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun buildStatusNotification(title: String, body: String): Notification {
        return NotificationCompat.Builder(this, CHANNEL_STATUS)
            .setSmallIcon(R.drawable.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openAppIntent())
            .addAction(0, "Stop", stopIntent())
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .build()
    }

    private fun updateStatusNotification(title: String, body: String) {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.notify(STATUS_ID, buildStatusNotification(title, body))
    }

    private fun notifyAlert(title: String, body: String) {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val notification = NotificationCompat.Builder(this, CHANNEL_ALERT)
            .setSmallIcon(R.drawable.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setAutoCancel(true)
            .setContentIntent(openAppIntent())
            .build()
        manager.notify(ALERT_ID, notification)
    }

    private fun vibrateAlert() {
        val pattern = longArrayOf(0, 300, 120, 300, 120, 300, 240)
        if (Build.VERSION.SDK_INT >= 31) {
            val vibrator = getSystemService(VibratorManager::class.java)?.defaultVibrator ?: return
            vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
        } else {
            @Suppress("DEPRECATION")
            val vibrator = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator ?: return
            if (Build.VERSION.SDK_INT >= 26) {
                vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(pattern, -1)
            }
        }
    }

    companion object {
        const val ACTION_STOP = "com.autocrafter.remote.STOP"
        private const val CHANNEL_STATUS = "status"
        private const val CHANNEL_ALERT = "alert"
        private const val STATUS_ID = 42
        private const val ALERT_ID = 43
        private const val POLL_MS = 2500L

        fun start(context: Context) {
            val intent = Intent(context, MonitorService::class.java)
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
            else context.startService(intent)
        }

        fun stop(context: Context) {
            val intent = Intent(context, MonitorService::class.java).apply { action = ACTION_STOP }
            context.startService(intent)
        }
    }
}
