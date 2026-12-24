package com.military.proton

import android.app.AppOpsManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Process

data class AppUsage(
    val packageName: String,
    val minutesToday: Int,
    val minutesWeek: Int,
    val isGaming: Boolean,
)

object UsageStatsHelper {

    fun hasUsageAccess(context: Context): Boolean {
        val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = appOps.checkOpNoThrow(
            AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName,
        )
        return mode == AppOpsManager.MODE_ALLOWED
    }

    /**
     * Foreground minutes per package between [startMs] and [endMs].
     * Callers pass authoritative (server-anchored) bounds (OS-01); the
     * wall clock only timestamps the underlying usage buckets, which is
     * an Android platform limit documented in the audit.
     */
    fun foregroundMillis(
        context: Context,
        startMs: Long,
        packages: Set<String>? = null,
        endMs: Long = System.currentTimeMillis(),
    ): Map<String, Long> {
        if (!hasUsageAccess(context)) return emptyMap()
        val usm = context.getSystemService(Context.USAGE_STATS_SERVICE)
            as UsageStatsManager
        val stats = usm.queryUsageStats(
            UsageStatsManager.INTERVAL_DAILY, startMs, endMs,
        ) ?: return emptyMap()
        val totals = HashMap<String, Long>()
        for (stat in stats) {
            val pkg = stat.packageName ?: continue
            if (packages != null && pkg !in packages) continue
            if (stat.totalTimeInForeground <= 0) continue
            totals[pkg] = (totals[pkg] ?: 0L) + stat.totalTimeInForeground
        }
        return totals
    }

    fun foregroundMinutes(
        context: Context,
        startMs: Long,
        packages: Set<String>? = null,
        endMs: Long = System.currentTimeMillis(),
    ): Map<String, Int> = foregroundMillis(context, startMs, packages, endMs)
        .mapValues { (it.value / 60_000L).toInt() }

    // Totals sum milliseconds BEFORE converting to minutes:
    // truncating each package first undercounted the cap total
    // (two games at 90s each read as 1+1=2 minutes, not 3; a game
    // under 60s read as 0 and never moved the cap at all).
    fun foregroundMinutesToday(
        context: Context, policy: Policy, packages: Set<String>,
    ): Int {
        val now = policy.effectiveNowMs(context) ?: return 0
        return (foregroundMillis(
            context, dayStartEpochMs(policy.timezoneId, now), packages, now,
        ).values.sum() / 60_000L).toInt()
    }

    fun foregroundMinutesWeek(
        context: Context, policy: Policy, packages: Set<String>,
    ): Int {
        val now = policy.effectiveNowMs(context) ?: return 0
        return (foregroundMillis(
            context, weekStartEpochMs(policy.timezoneId, now), packages, now,
        ).values.sum() / 60_000L).toInt()
    }

    /**
     * Daily + weekly gaming cap state, fail closed (OS-01/OS-04):
     *  - no authoritative time (reboot without re-sync) => exceeded;
     *  - usage access revoked => exceeded, so revoking the permission
     *    locks gaming instead of unlocking it;
     *  - zero cap with gaming packages listed is fully blocked.
     * No gaming packages listed means nothing to cap.
     */
    fun gamingCaps(context: Context, policy: Policy): CapState {
        if (policy.gamingPackages.isEmpty()) return CapState(false, false)
        if (policy.timeFailClosed(context)) return CapState(true, true)
        return evaluateGamingCapsWithAccess(
            hasUsageAccess = hasUsageAccess(context),
            minutesToday = foregroundMinutesToday(context, policy, policy.gamingPackages),
            minutesWeek = foregroundMinutesWeek(context, policy, policy.gamingPackages),
            dailyLimitMinutes = policy.gamingDailyLimitMinutes,
            weeklyLimitMinutes = policy.gamingWeeklyLimitMinutes,
        )
    }

    /** True if Android categorises the app as a game (API 26+ category). */
    fun isGameCategory(context: Context, packageName: String): Boolean = try {
        val info = context.packageManager.getApplicationInfo(packageName, 0)
        info.category == ApplicationInfo.CATEGORY_GAME
    } catch (_: Exception) {
        false
    }

    /**
     * Per-day per-app foreground minutes for the last [days] days
     * from the Android system usage log (UsageStats) — real past
     * record even if this app was never opened those days (Nur).
     * One calendar day at a time in the contract timezone, same
     * query as today/week. Days with no log are omitted (Android /
     * OEM retention is limited, often only days-to-weeks), never
     * invented. Oldest first: [{date, minutes:{package: minutes}}].
     * Call off the main thread: [days] usage queries.
     */
    fun usageHistoryDays(
        context: Context, policy: Policy?, days: Int,
    ): List<Map<String, Any>> {
        if (!hasUsageAccess(context)) return emptyList()
        val timezoneId = policy?.timezoneId.orEmpty()
        val now = policy?.effectiveNowMs(context) ?: System.currentTimeMillis()
        val todayStart = dayStartEpochMs(timezoneId, now)
        val out = ArrayList<Map<String, Any>>()
        for (back in (days - 1) downTo 0) {
            // Calendar arithmetic via dayStart of a probe instant so
            // DST days stay calendar days, not fixed 24h blocks.
            val probe = todayStart - back * 86_400_000L
            val start = dayStartEpochMs(timezoneId, probe)
            val end = if (back == 0) now
                else dayStartEpochMs(timezoneId, probe + 86_400_000L)
            val minutes = foregroundMinutes(context, start, null, end)
                .filterValues { it > 0 }
            if (minutes.isEmpty()) continue
            val cal = contractCalendar(timezoneId, start)
            val date = java.lang.String.format(
                java.util.Locale.US, "%04d-%02d-%02d",
                cal.get(java.util.Calendar.YEAR),
                cal.get(java.util.Calendar.MONTH) + 1,
                cal.get(java.util.Calendar.DAY_OF_MONTH),
            )
            out.add(mapOf("date" to date, "minutes" to minutes))
        }
        return out
    }

    /**
     * Per-app breakdown for the analytics screen: every app with
     * foreground time today, gaming flagged by policy list OR Android
     * game category, sorted by today's minutes descending.
     */
    fun usageBreakdown(context: Context, policy: Policy?): List<AppUsage> {
        val timezoneId = policy?.timezoneId.orEmpty()
        val now = policy?.effectiveNowMs(context) ?: System.currentTimeMillis()
        val today = foregroundMinutes(
            context, dayStartEpochMs(timezoneId, now), null, now,
        )
        val week = foregroundMinutes(
            context, weekStartEpochMs(timezoneId, now), null, now,
        )
        val gaming = policy?.gamingPackages ?: emptySet()
        // Union of today and week keys: iterating today only dropped
        // apps used earlier this week but not today, so the Dart
        // gaming-week total undercounted against the native cap.
        return (today.keys + week.keys)
            .map { pkg ->
                val minutesToday = today[pkg] ?: 0
                AppUsage(
                    packageName = pkg,
                    minutesToday = minutesToday,
                    minutesWeek = week[pkg] ?: minutesToday,
                    isGaming = pkg in gaming || isGameCategory(context, pkg),
                )
            }
            .sortedWith(
                compareByDescending<AppUsage> { it.minutesToday }
                    .thenByDescending { it.minutesWeek }
            )
    }
}
