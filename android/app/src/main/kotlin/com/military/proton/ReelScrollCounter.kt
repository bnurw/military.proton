package com.military.proton

import android.content.Context
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

/**
 * Reels/Shorts scroll counter (Nur): how many feed/reel scrolls
 * happened, per app, today and this week — including free time
 * when no lock is active, so Analytics can show the real loop.
 *
 * Honest count: one counted scroll = one TYPE_VIEW_SCROLLED event
 * in a feed app, debounced 800 ms per app so one swipe's event
 * burst counts once. Apps that never emit scroll events undercount;
 * the UI says so. Stored encrypted (PolicyStore blob, AES-GCM),
 * bucketed by contract-local date, last 14 days kept.
 */
object ReelScrollCounter {

    private const val BLOB_NAME = "reel_scrolls"
    private const val DEBOUNCE_MS = 800L
    private const val KEEP_DAYS = 14

    private val lastCountedAtMs = mutableMapOf<String, Long>()

    private fun dateKey(cal: Calendar): String = String.format(
        Locale.US, "%04d-%02d-%02d",
        cal.get(Calendar.YEAR),
        cal.get(Calendar.MONTH) + 1,
        cal.get(Calendar.DAY_OF_MONTH),
    )

    private fun load(context: Context): JSONObject = try {
        JSONObject(PolicyStore.loadBlob(context, BLOB_NAME).orEmpty())
    } catch (_: Exception) {
        JSONObject()
    }

    @Synchronized
    fun recordScroll(context: Context, policy: Policy, pkg: String) {
        val nowWall = System.currentTimeMillis()
        val last = lastCountedAtMs[pkg] ?: 0L
        if (nowWall - last < DEBOUNCE_MS) return
        lastCountedAtMs[pkg] = nowWall
        val nowMs = policy.effectiveNowMs(context) ?: nowWall
        val cal = contractCalendar(policy.timezoneId, nowMs)
        val today = dateKey(cal)
        val root = load(context)
        val day = root.optJSONObject(today) ?: JSONObject()
        day.put(pkg, day.optInt(pkg, 0) + 1)
        root.put(today, day)
        // Prune older than KEEP_DAYS.
        val cutoff = (cal.clone() as Calendar).apply {
            add(Calendar.DAY_OF_YEAR, -(KEEP_DAYS - 1))
        }
        val cutoffKey = dateKey(cutoff)
        val stale = root.keys().asSequence()
            .filter { it < cutoffKey }.toList()
        stale.forEach { root.remove(it) }
        PolicyStore.saveBlob(context, BLOB_NAME, root.toString())
    }

    /** Today's count for one app (mindful overlay). */
    @Synchronized
    fun todayCount(context: Context, policy: Policy, pkg: String): Int {
        val nowMs = policy.effectiveNowMs(context)
            ?: System.currentTimeMillis()
        val cal = contractCalendar(policy.timezoneId, nowMs)
        return load(context).optJSONObject(dateKey(cal))
            ?.optInt(pkg, 0) ?: 0
    }

    /** Today's scrolls across every feed app (daily cap). */
    @Synchronized
    fun totalToday(context: Context, policy: Policy): Int {
        val nowMs = policy.effectiveNowMs(context)
            ?: System.currentTimeMillis()
        val cal = contractCalendar(policy.timezoneId, nowMs)
        val day = load(context).optJSONObject(dateKey(cal))
            ?: return 0
        return day.keys().asSequence().sumOf { day.optInt(it, 0) }
    }

    /** [{packageName, today, week}] for every app with scrolls. */
    @Synchronized
    fun summary(context: Context, policy: Policy?): List<Map<String, Any>> {
        val nowMs = policy?.effectiveNowMs(context)
            ?: System.currentTimeMillis()
        val cal = contractCalendar(policy?.timezoneId.orEmpty(), nowMs)
        val root = load(context)
        val todayCounts = mutableMapOf<String, Int>()
        val weekCounts = mutableMapOf<String, Int>()
        for (offset in 0 until 7) {
            val dayCal = (cal.clone() as Calendar).apply {
                add(Calendar.DAY_OF_YEAR, -offset)
            }
            val day = root.optJSONObject(dateKey(dayCal)) ?: continue
            day.keys().forEach { pkg ->
                val count = day.optInt(pkg, 0)
                weekCounts[pkg] = (weekCounts[pkg] ?: 0) + count
                if (offset == 0) todayCounts[pkg] = count
            }
        }
        return weekCounts.keys
            .sortedByDescending { weekCounts[it] ?: 0 }
            .map { pkg ->
                mapOf(
                    "packageName" to pkg,
                    "today" to (todayCounts[pkg] ?: 0),
                    "week" to (weekCounts[pkg] ?: 0),
                )
            }
    }
}
