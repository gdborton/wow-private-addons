package com.autocrafter.remote

import android.Manifest
import android.content.pm.PackageManager
import android.content.res.ColorStateList
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import com.autocrafter.remote.databinding.ActivityMainBinding
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.DateFormat
import java.util.Date
import kotlin.math.roundToInt

class MainActivity : AppCompatActivity() {
    private lateinit var binding: ActivityMainBinding

    private val notificationPermission = registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { }

    private val scanLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        if (result.resultCode == RESULT_OK) {
            refreshPairingUi()
            maybeRequestNotificationPermission()
            MonitorService.start(this)
            updateMonitorButton(true)
            Toast.makeText(this, "Link saved — monitoring started", Toast.LENGTH_SHORT).show()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        binding = ActivityMainBinding.inflate(layoutInflater)
        setContentView(binding.root)

        binding.scanButton.setOnClickListener {
            scanLauncher.launch(android.content.Intent(this, ScanActivity::class.java))
        }
        binding.clearButton.setOnClickListener {
            MonitorService.stop(this)
            Prefs.clearLink(this)
            StatusBus.publish(StatusBus.Snapshot(note = "Link cleared"))
            refreshPairingUi()
            render(StatusBus.Snapshot())
            Toast.makeText(this, "Saved link cleared", Toast.LENGTH_SHORT).show()
        }
        binding.monitorButton.setOnClickListener {
            if (Prefs.parseLink(Prefs.getLink(this)) == null) {
                Toast.makeText(this, "Scan the QR from Vendor Arb Remote first", Toast.LENGTH_LONG).show()
                return@setOnClickListener
            }
            if (Prefs.isMonitoring(this)) {
                MonitorService.stop(this)
                Prefs.setMonitoring(this, false)
                updateMonitorButton(false)
            } else {
                maybeRequestNotificationPermission()
                MonitorService.start(this)
                updateMonitorButton(true)
            }
        }
        binding.nextButton.setOnClickListener { runAction(next = true) }
        binding.leftButton.setOnClickListener { runAction(next = false) }

        lifecycleScope.launch {
            StatusBus.snapshot.collect { snap ->
                updateMonitorButton(snap.monitoring || Prefs.isMonitoring(this@MainActivity))
                render(snap)
            }
        }

        refreshPairingUi()
        if (Prefs.parseLink(Prefs.getLink(this)) != null) {
            maybeRequestNotificationPermission()
            if (Prefs.isMonitoring(this)) MonitorService.start(this)
            else {
                // Auto-monitor once paired.
                Prefs.setMonitoring(this, true)
                MonitorService.start(this)
            }
            updateMonitorButton(true)
        }
    }

    private fun refreshPairingUi() {
        val endpoint = Prefs.parseLink(Prefs.getLink(this))
        if (endpoint == null) {
            binding.pairStatus.text = getString(R.string.no_link)
            binding.clearButton.visibility = View.GONE
            binding.monitorButton.visibility = View.GONE
            binding.scanButton.text = getString(R.string.scan_qr)
        } else {
            binding.pairStatus.text = "Paired with ${endpoint.hostLabel()}"
            binding.clearButton.visibility = View.VISIBLE
            binding.monitorButton.visibility = View.VISIBLE
            binding.scanButton.text = "Rescan QR"
        }
    }

    private fun maybeRequestNotificationPermission() {
        if (Build.VERSION.SDK_INT < 33) return
        val granted = ContextCompat.checkSelfPermission(
            this, Manifest.permission.POST_NOTIFICATIONS
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
    }

    private fun updateMonitorButton(monitoring: Boolean) {
        binding.monitorButton.text = if (monitoring) {
            getString(R.string.stop_monitor)
        } else {
            getString(R.string.start_monitor)
        }
    }

    private fun render(snap: StatusBus.Snapshot) {
        val state = snap.state
        val game = state?.game

        when (game?.afk) {
            true -> {
                binding.presenceValue.text = "AFK"
                binding.presenceValue.setTextColor(Color.parseColor("#FFB0B0"))
                binding.presenceChip.setBackgroundColor(Color.parseColor("#2A1212"))
            }
            false -> {
                binding.presenceValue.text = "HERE"
                binding.presenceValue.setTextColor(Color.parseColor("#66E080"))
                binding.presenceChip.setBackgroundColor(Color.parseColor("#142016"))
            }
            null -> {
                binding.presenceValue.text = "—"
                binding.presenceValue.setTextColor(ContextCompat.getColor(this, R.color.dim))
                binding.presenceChip.setBackgroundColor(ContextCompat.getColor(this, R.color.panel))
            }
        }

        val crafting = game?.crafting == true || game?.live == true || game?.action == "craft"
        if (crafting) {
            binding.activityValue.text = "CRAFTING"
            binding.activityValue.setTextColor(ContextCompat.getColor(this, R.color.accent))
            binding.activityChip.setBackgroundColor(Color.parseColor("#221A10"))
            binding.activityDetail.text = game?.detail?.ifBlank { game.making }?.ifBlank { "Crafting…" }
                ?: "Crafting…"
        } else {
            binding.activityValue.text = "IDLE"
            binding.activityValue.setTextColor(Color.parseColor("#9EC0FF"))
            binding.activityChip.setBackgroundColor(Color.parseColor("#121828"))
            binding.activityDetail.text = when {
                state?.autoDrive == true -> "Auto-driving · ${game?.detail.orEmpty()}".trim()
                !game?.detail.isNullOrBlank() -> game!!.detail
                state?.linkHidden == true -> "Data link hidden — press = in game"
                game == null && snap.monitoring -> state?.captureNote?.ifBlank { "Waiting for data link…" }
                    ?: "Waiting for data link…"
                else -> "Idle — not crafting"
            }
        }

        val etaSec = game?.eta ?: 0
        val left = game?.left ?: 0
        val total = game?.total ?: 0
        binding.etaText.text = if (etaSec > 0 || left > 0 || total > 0) {
            "ETA ${formatEta(etaSec)}"
        } else {
            "ETA —"
        }
        binding.craftsLeftText.text = when {
            total > 0 && game?.crafting == true -> "$left of $total crafts left"
            total > 0 -> "$total crafts queued"
            left > 0 -> "$left crafts left"
            else -> "No crafts queued"
        }
        binding.whenText.text = when {
            snap.error.isNotBlank() -> snap.error
            snap.note.isNotBlank() -> snap.note
            state?.updatedAt != null -> "Updated " + DateFormat.getTimeInstance(DateFormat.MEDIUM)
                .format(Date(state.updatedAt))
            else -> if (Prefs.parseLink(Prefs.getLink(this)) == null) "Not paired" else "Connecting…"
        }

        renderSteps(game)
        binding.noteText.text = state?.pressNote?.ifBlank { state.autoNote }.orEmpty()
            .ifBlank { snap.error }
    }

    private fun renderSteps(game: GameState?) {
        val container = binding.stepsContainer
        container.removeAllViews()
        val steps = game?.steps.orEmpty()
        if (steps.isEmpty()) {
            binding.emptyQueue.visibility = View.VISIBLE
            return
        }
        binding.emptyQueue.visibility = View.GONE
        val inflater = LayoutInflater.from(this)
        steps.forEachIndexed { index, step ->
            val row = inflater.inflate(R.layout.item_step, container, false)
            val bar = row.findViewById<ProgressBar>(R.id.bar)
            val label = row.findViewById<TextView>(R.id.label)
            val number = index + 1
            if (step.kind == "sell") {
                label.text = "$number. Sell ${step.name}  x${step.qty}"
                bar.progress = 0
                bar.progressTintList = ColorStateList.valueOf(Color.parseColor("#3A2412"))
            } else {
                val done = step.done
                val total = step.total.coerceAtLeast(1)
                val frac = if (step.frac > 0) step.frac else done.toDouble() / total
                label.text = "$number. Craft ${step.name}  $done/$total"
                bar.progress = (frac * 1000).roundToInt().coerceIn(0, 1000)
                val color = when {
                    step.active -> Color.parseColor("#387A4D")
                    frac >= 1.0 -> Color.parseColor("#385C42")
                    else -> Color.parseColor("#85571F")
                }
                bar.progressTintList = ColorStateList.valueOf(color)
                if (step.active) label.setTextColor(Color.WHITE)
            }
            container.addView(row)
        }
    }

    private fun formatEta(seconds: Int): String {
        val s = seconds.coerceAtLeast(0)
        val h = s / 3600
        val m = (s % 3600) / 60
        val sec = s % 60
        return when {
            h > 0 -> "${h}h ${m}m"
            m > 0 -> "${m}m ${sec}s"
            else -> "${sec}s"
        }
    }

    private fun runAction(next: Boolean) {
        val endpoint = Prefs.parseLink(Prefs.getLink(this))
        if (endpoint == null) {
            Toast.makeText(this, "Scan the QR from Vendor Arb Remote first", Toast.LENGTH_SHORT).show()
            return
        }
        binding.noteText.text = if (next) "Pressing = …" else "Turning left…"
        lifecycleScope.launch {
            val message = try {
                withContext(Dispatchers.IO) {
                    if (next) RemoteApi.next(endpoint) else RemoteApi.left(endpoint)
                }
            } catch (error: Exception) {
                error.message ?: "Request failed"
            }
            binding.noteText.text = message
        }
    }
}
