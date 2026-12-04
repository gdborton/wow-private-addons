package com.autocrafter.remote

import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.nio.charset.StandardCharsets

data class QueueStep(
    val kind: String,
    val name: String,
    val done: Int = 0,
    val total: Int = 0,
    val qty: Int = 0,
    val active: Boolean = false,
    val frac: Double = 0.0,
)

data class GameState(
    val action: String,
    val detail: String,
    val hint: String,
    val urgent: Boolean,
    val alert: Long,
    val left: Int,
    val total: Int,
    val finish: Int,
    val eta: Int,
    val crafting: Boolean,
    val live: Boolean,
    val afk: Boolean?,
    val craft: List<String>,
    val sell: List<String>,
    val buy: List<String>,
    val making: String,
    val steps: List<QueueStep>,
)

data class RemoteState(
    val updatedAt: Long?,
    val error: String,
    val captureNote: String,
    val pressNote: String,
    val autoNote: String,
    val linkHidden: Boolean,
    val autoDrive: Boolean,
    val game: GameState?,
)

object RemoteApi {
    fun status(endpoint: Prefs.Endpoint): RemoteState {
        val url = "${endpoint.baseUrl}/api/status?k=${urlEncode(endpoint.token)}"
        return parseState(JSONObject(request("GET", url)))
    }

    fun next(endpoint: Prefs.Endpoint): String {
        val url = "${endpoint.baseUrl}/api/next?k=${urlEncode(endpoint.token)}"
        val json = JSONObject(request("POST", url))
        return if (json.optBoolean("ok")) json.optString("note", "Pressed =")
        else json.optString("error", "Next step failed")
    }

    fun left(endpoint: Prefs.Endpoint): String {
        val url = "${endpoint.baseUrl}/api/left?k=${urlEncode(endpoint.token)}"
        val json = JSONObject(request("POST", url))
        return if (json.optBoolean("ok")) "Focused the game and pressed left arrow."
        else json.optString("error", "Left turn failed")
    }

    private fun urlEncode(value: String): String =
        java.net.URLEncoder.encode(value, StandardCharsets.UTF_8.name())

    private fun request(method: String, url: String): String {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 4000
            readTimeout = 6000
            useCaches = false
            doInput = true
            if (method == "POST") {
                doOutput = true
                setRequestProperty("Content-Length", "0")
            }
        }
        try {
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = BufferedReader(InputStreamReader(stream, StandardCharsets.UTF_8)).use { it.readText() }
            if (code !in 200..299) throw IllegalStateException("HTTP $code: ${text.take(160)}")
            return text
        } finally {
            conn.disconnect()
        }
    }

    private fun parseState(json: JSONObject): RemoteState {
        val gameJson = json.optJSONObject("game")
        val game = gameJson?.let { parseGame(it) }
        return RemoteState(
            updatedAt = if (json.isNull("updatedAt")) null else json.optLong("updatedAt"),
            error = json.optString("error", ""),
            captureNote = json.optString("captureNote", ""),
            pressNote = json.optString("pressNote", ""),
            autoNote = json.optString("autoNote", ""),
            linkHidden = json.optBoolean("linkHidden", false),
            autoDrive = json.optBoolean("autoDrive", false),
            game = game,
        )
    }

    private fun parseGame(it: JSONObject): GameState {
        val steps = mutableListOf<QueueStep>()
        val arr = it.optJSONArray("steps")
        if (arr != null) {
            for (i in 0 until arr.length()) {
                val step = arr.optJSONObject(i) ?: continue
                val kind = if (step.optString("k") == "s" || step.optString("kind") == "sell") "sell" else "craft"
                steps += QueueStep(
                    kind = kind,
                    name = step.optString("n", step.optString("name", "?")),
                    done = step.optInt("d", step.optInt("done", 0)),
                    total = step.optInt("t", step.optInt("total", 0)),
                    qty = step.optInt("q", step.optInt("qty", 0)),
                    active = step.optBoolean("a", step.optBoolean("active", false)),
                    frac = step.optDouble("f", step.optDouble("frac", 0.0)),
                )
            }
        }
        val afk = when {
            !it.has("afk") || it.isNull("afk") -> null
            else -> it.optBoolean("afk")
        }
        return GameState(
            action = it.optString("action", "—"),
            detail = it.optString("detail", ""),
            hint = it.optString("hint", ""),
            urgent = it.optBoolean("urgent", false),
            alert = it.optLong("alert", 0L),
            left = it.optInt("left", 0),
            total = it.optInt("total", 0),
            finish = it.optInt("finish", 0),
            eta = it.optInt("eta", 0),
            crafting = it.optBoolean("crafting", false),
            live = it.optBoolean("live", false),
            afk = afk,
            craft = stringList(it.opt("craft")),
            sell = stringList(it.opt("sell")),
            buy = stringList(it.opt("buy")),
            making = it.optString("making", ""),
            steps = steps,
        )
    }

    private fun stringList(value: Any?): List<String> {
        return when (value) {
            is JSONArray -> (0 until value.length()).mapNotNull { index ->
                value.opt(index)?.toString()?.takeIf { it.isNotBlank() }
            }
            is String -> if (value.isBlank()) emptyList() else listOf(value)
            else -> emptyList()
        }
    }
}
