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

    /** Foreground minutes per package between [startMs] and now. */
    fun foregroundMinutes(
        context: Context, startMs: Long, packages: Set<String>? = null,
    ): Map<String, Int> {
        if (!hasUsageAccess(context)) return emptyMap()
        val usm = context.getSystemService(Context.USAGE_STATS_SERVICE)
            as UsageStatsManager
        val stats = usm.queryUsageStats(
            UsageStatsManager.INTERVAL_DAILY, startMs, System.currentTimeMillis(),
        ) ?: return emptyMap()
        val totals = HashMap<String, Long>()
        for (stat in stats) {
            val pkg = stat.packageName ?: continue
            if (packages != null && pkg !in packages) continue
            if (stat.totalTimeInForeground <= 0) continue
            totals[pkg] = (totals[pkg] ?: 0L) + stat.totalTimeInForeground
        }
        return totals.mapValues { (it.value / 60_000L).toInt() }
    }

    fun foregroundMinutesToday(
        context: Context, policy: Policy, packages: Set<String>,
    ): Int = foregroundMinutes(
        context, dayStartEpochMs(policy.timezoneId), packages,
    ).values.sum()

    fun foregroundMinutesWeek(
        context: Context, policy: Policy, packages: Set<String>,
    ): Int = foregroundMinutes(
        context, weekStartEpochMs(policy.timezoneId), packages,
    ).values.sum()

    /**
     * Daily + weekly gaming cap state. No gaming packages or no usage
     * access means caps cannot be proven exceeded — but a zero cap with
     * gaming packages listed is fully blocked regardless of stats.
     */
    fun gamingCaps(context: Context, policy: Policy): CapState {
        if (policy.gamingPackages.isEmpty()) return CapState(false, false)
        return evaluateGamingCaps(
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
     * Per-app breakdown for the analytics screen: every app with
     * foreground time today, gaming flagged by policy list OR Android
     * game category, sorted by today's minutes descending.
     */
    fun usageBreakdown(context: Context, policy: Policy?): List<AppUsage> {
        val timezoneId = policy?.timezoneId.orEmpty()
        val today = foregroundMinutes(context, dayStartEpochMs(timezoneId))
        val week = foregroundMinutes(context, weekStartEpochMs(timezoneId))
        val gaming = policy?.gamingPackages ?: emptySet()
        return today.entries
            .map { (pkg, minutes) ->
                AppUsage(
                    packageName = pkg,
                    minutesToday = minutes,
                    minutesWeek = week[pkg] ?: minutes,
                    isGaming = pkg in gaming || isGameCategory(context, pkg),
                )
            }
            .sortedByDescending { it.minutesToday }
    }
}
