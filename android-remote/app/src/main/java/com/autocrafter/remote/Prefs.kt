package com.autocrafter.remote

import android.content.Context
import android.net.Uri

object Prefs {
    private const val NAME = "autocrafter_remote"
    private const val KEY_LINK = "link"
    private const val KEY_MONITOR = "monitor"
    private const val KEY_LAST_ALERT = "last_alert"

    private fun sp(context: Context) =
        context.getSharedPreferences(NAME, Context.MODE_PRIVATE)

    fun getLink(context: Context): String =
        sp(context).getString(KEY_LINK, "") ?: ""

    fun setLink(context: Context, link: String) {
        sp(context).edit().putString(KEY_LINK, link.trim()).apply()
    }

    fun clearLink(context: Context) {
        sp(context).edit()
            .remove(KEY_LINK)
            .putBoolean(KEY_MONITOR, false)
            .apply()
    }

    fun isMonitoring(context: Context): Boolean =
        sp(context).getBoolean(KEY_MONITOR, false)

    fun setMonitoring(context: Context, on: Boolean) {
        sp(context).edit().putBoolean(KEY_MONITOR, on).apply()
    }

    fun getLastAlert(context: Context): Long =
        sp(context).getLong(KEY_LAST_ALERT, 0L)

    fun setLastAlert(context: Context, alert: Long) {
        sp(context).edit().putLong(KEY_LAST_ALERT, alert).apply()
    }

    data class Endpoint(val baseUrl: String, val token: String) {
        fun hostLabel(): String = baseUrl.removePrefix("http://").removePrefix("https://")
    }

    fun parseLink(raw: String): Endpoint? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        return try {
            val uri = Uri.parse(trimmed)
            val scheme = uri.scheme?.lowercase()
            if (scheme != "http" && scheme != "https") return null
            val host = uri.host ?: return null
            val port = if (uri.port != -1) ":${uri.port}" else ""
            val token = uri.getQueryParameter("k")?.trim().orEmpty()
            if (token.isEmpty()) return null
            Endpoint("$scheme://$host$port", token)
        } catch (_: Exception) {
            null
        }
    }
}
