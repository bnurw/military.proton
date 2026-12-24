package com.military.proton

import java.util.Calendar
import java.util.TimeZone

/**
 * Pure enforcement logic: no Android framework types, so every rule here
 * is unit-testable on the JVM (android/app/src/test). The Android services
 * are thin adapters over these functions — one definition of each rule.
 *
 * Minutes are minutes-of-day (0..1439) in the contract timezone, end
 * exclusive. start == end is the full day; end < start wraps midnight.
 */
data class BlockWindow(val startMinute: Int, val endMinute: Int, val label: String) {
    fun contains(minuteOfDay: Int): Boolean = windowContains(startMinute, endMinute, minuteOfDay)
}

fun windowContains(startMinute: Int, endMinute: Int, minuteOfDay: Int): Boolean =
    if (startMinute == endMinute) true // full-day window
    else if (startMinute < endMinute) minuteOfDay in startMinute until endMinute
    else minuteOfDay >= startMinute || minuteOfDay < endMinute

/** A locked anchor / deep-work / gaming-cap window for today (Dart recomputes daily). */
data class LockedWindow(
    val startMinute: Int,
    val endMinute: Int,
    val label: String,
    val kind: String, // anchor | deep_work | gaming_cap
) {
    fun contains(minuteOfDay: Int): Boolean = windowContains(startMinute, endMinute, minuteOfDay)
}

fun minuteOfDay(now: Calendar): Int =
    now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)

/** Calendar in the contract timezone (falls back to device zone if unknown). */
fun contractCalendar(timezoneId: String, epochMs: Long = System.currentTimeMillis()): Calendar {
    val zone = try {
        if (timezoneId.isBlank()) TimeZone.getDefault() else TimeZone.getTimeZone(timezoneId)
    } catch (_: Exception) {
        TimeZone.getDefault()
    }
    return Calendar.getInstance(zone).apply { timeInMillis = epochMs }
}

/** Epoch ms of local midnight (contract timezone) for the day containing [epochMs]. */
fun dayStartEpochMs(timezoneId: String, epochMs: Long = System.currentTimeMillis()): Long {
    val cal = contractCalendar(timezoneId, epochMs)
    cal.set(Calendar.HOUR_OF_DAY, 0)
    cal.set(Calendar.MINUTE, 0)
    cal.set(Calendar.SECOND, 0)
    cal.set(Calendar.MILLISECOND, 0)
    return cal.timeInMillis
}

/** Epoch ms of Monday 00:00 (ISO week start, contract timezone). */
fun weekStartEpochMs(timezoneId: String, epochMs: Long = System.currentTimeMillis()): Long {
    val cal = contractCalendar(timezoneId, epochMs)
    cal.set(Calendar.HOUR_OF_DAY, 0)
    cal.set(Calendar.MINUTE, 0)
    cal.set(Calendar.SECOND, 0)
    cal.set(Calendar.MILLISECOND, 0)
    // Calendar.DAY_OF_WEEK: Sunday=1 .. Saturday=7. Days since Monday:
    val sinceMonday = (cal.get(Calendar.DAY_OF_WEEK) + 5) % 7
    cal.add(Calendar.DAY_OF_YEAR, -sinceMonday)
    return cal.timeInMillis
}

/**
 * Gaming cap evaluation. A cap of 0 means fully blocked, not unlimited.
 * At 100% of either cap, gaming is locked for the remainder of the
 * day (daily) or week (weekly) — usage only grows, so this never
 * un-locks inside the period.
 */
data class CapState(val dailyExceeded: Boolean, val weeklyExceeded: Boolean) {
    val exceeded: Boolean get() = dailyExceeded || weeklyExceeded
}

fun evaluateGamingCaps(
    minutesToday: Int,
    minutesWeek: Int,
    dailyLimitMinutes: Int,
    weeklyLimitMinutes: Int,
): CapState = CapState(
    dailyExceeded = minutesToday >= dailyLimitMinutes,
    weeklyExceeded = minutesWeek >= weeklyLimitMinutes,
)

/**
 * Short-video surface registry: ONE table for Reels/Shorts interception
 * inside hybrid apps. Heuristic by design — surfaces are matched on the
 * accessibility event's class name / content description, never on screen
 * text content. App updates can rename surfaces; a miss means the surface
 * is not shielded (the app itself can still be fully blocked), a false
 * positive shields one screen of an otherwise allowed app. Documented in
 * docs for store review.
 */
data class ShortVideoSurface(
    val packageName: String,
    val label: String,
    val classNameHints: List<String>,
    val descriptionHints: List<String>,
)

object ShortVideoRegistry {
    val surfaces: List<ShortVideoSurface> = listOf(
        ShortVideoSurface(
            "com.google.android.youtube", "YouTube Shorts",
            listOf("Shorts", "ReelWatch", "reel"),
            listOf("Shorts"),
        ),
        ShortVideoSurface(
            "com.instagram.android", "Instagram Reels",
            listOf("Reels", "Clips"),
            listOf("Reels"),
        ),
        ShortVideoSurface(
            "com.facebook.katana", "Facebook Reels",
            listOf("Reels", "VideoHome"),
            listOf("Reels"),
        ),
        ShortVideoSurface(
            "com.zhiliaoapp.musically", "TikTok",
            listOf(""), // the whole app is a short-video surface
            listOf(""),
        ),
        ShortVideoSurface(
            "com.ss.android.ugc.trill", "TikTok",
            listOf(""),
            listOf(""),
        ),
        ShortVideoSurface(
            "com.snapchat.android", "Snapchat Spotlight",
            listOf("Spotlight"),
            listOf("Spotlight"),
        ),
    )

    /**
     * Returns the matched surface label, or null. Empty hint lists in the
     * registry mean "every surface of this package".
     */
    fun match(packageName: String, className: String?, contentDescription: String?): String? {
        val surface = surfaces.firstOrNull { it.packageName == packageName } ?: return null
        if (surface.classNameHints.all { it.isEmpty() }) return surface.label
        val cls = className.orEmpty()
        val desc = contentDescription.orEmpty()
        val classHit = surface.classNameHints.any { it.isNotEmpty() && cls.contains(it, true) }
        val descHit = surface.descriptionHints.any {
            it.isNotEmpty() && desc.contains(it, true)
        }
        return if (classHit || descHit) surface.label else null
    }
}

/** Tamper event kinds synced to daily_logs.bypass_attempts via Dart. */
object TamperKind {
    const val CLOCK_TAMPER = "clock_tamper"
    const val TIMEZONE_CHANGE = "timezone_change"
    const val PERMISSION_REVOKED = "permission_revoked"
    const val FORCE_STOP_SUSPECTED = "force_stop_suspected"
}

data class TamperEvent(
    val kind: String,
    val detectedAtEpochMs: Long,
    val detail: String,
) {
    /** One JSON object per line; manual escaping keeps this JVM-pure. */
    fun toJsonLine(): String =
        "{\"kind\":\"${escape(kind)}\",\"detectedAtEpochMs\":$detectedAtEpochMs," +
            "\"detail\":\"${escape(detail)}\"}"

    companion object {
        fun parseLine(line: String): TamperEvent? {
            val kind = stringField(line, "kind") ?: return null
            val at = longField(line, "detectedAtEpochMs") ?: return null
            val detail = stringField(line, "detail") ?: ""
            return TamperEvent(kind, at, detail)
        }

        private fun escape(value: String): String = buildString {
            for (ch in value) {
                when (ch) {
                    '"' -> append("\\\"")
                    '\\' -> append("\\\\")
                    '\n' -> append("\\n")
                    '\r' -> append("\\r")
                    '\t' -> append("\\t")
                    else -> if (ch < ' ') append("\\u%04x".format(ch.code)) else append(ch)
                }
            }
        }

        private fun stringField(json: String, key: String): String? {
            val marker = "\"$key\":\""
            val start = json.indexOf(marker)
            if (start < 0) return null
            val out = StringBuilder()
            var i = start + marker.length
            while (i < json.length) {
                val ch = json[i]
                if (ch == '\\' && i + 1 < json.length) {
                    when (val next = json[i + 1]) {
                        'n' -> out.append('\n')
                        'r' -> out.append('\r')
                        't' -> out.append('\t')
                        'u' -> {
                            if (i + 5 < json.length) {
                                json.substring(i + 2, i + 6).toIntOrNull(16)
                                    ?.let { out.append(it.toChar()) }
                                i += 4
                            }
                        }
                        else -> out.append(next)
                    }
                    i += 2
                } else if (ch == '"') {
                    return out.toString()
                } else {
                    out.append(ch)
                    i++
                }
            }
            return null
        }

        private fun longField(json: String, key: String): Long? {
            val marker = "\"$key\":"
            val start = json.indexOf(marker)
            if (start < 0) return null
            var i = start + marker.length
            val out = StringBuilder()
            while (i < json.length && (json[i].isDigit() || json[i] == '-')) {
                out.append(json[i])
                i++
            }
            return out.toString().toLongOrNull()
        }
    }
}
