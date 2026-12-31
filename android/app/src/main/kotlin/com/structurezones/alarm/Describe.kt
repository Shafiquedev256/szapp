package com.structurezones.alarm

import org.json.JSONObject
import java.text.SimpleDateFormat
import java.time.Instant
import java.util.Date
import java.util.Locale

fun parseTime(iso: String): Long = try { Instant.parse(iso).toEpochMilli() } catch (_: Exception) { 0L }

fun JSONObject.toAlert() = Alert(
    id = optString("_id"),
    alertId = optString("alertId").ifEmpty { optString("_id") },
    pairId = optString("pairId"),
    symbol = optString("symbol"),
    type = optString("type"),
    direction = optString("direction"),
    timeframe = optString("timeframe"),
    price = if (has("price") && !isNull("price")) optDouble("price") else null,
    digits = optInt("digits", 5),
    receivedAt = parseTime(optString("receivedAt")),
    late = optBoolean("late"),
    setup = optString("setup"),
)

fun Alert.title() = "$symbol  ${type.replace('_', ' ')}"

fun Alert.detail(): String {
    val p = price?.let { String.format(Locale.US, "%.${digits.coerceIn(0, 10)}f", it) } ?: "no price"
    val t = SimpleDateFormat("d MMM HH:mm", Locale.getDefault()).format(Date(receivedAt))
    val s = if (setup.isEmpty()) "" else "Confirmation $setup · "
    return "$s$direction · $timeframe · $p · $t"
}
