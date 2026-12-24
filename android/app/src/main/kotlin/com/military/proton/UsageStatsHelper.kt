package com.military.proton

import android.app.AppOpsManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.os.Process
import java.util.Calendar

object UsageStatsHelper {

    fun hasUsageAccess(context: Context): Boolean {
        val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = appOps.checkOpNoThrow(
            AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName,
        )
        return mode == AppOpsManager.MODE_ALLOWED
    }

    /** Foreground minutes today (local midnight -> now) for [packages]. */
    fun foregroundMinutesToday(context: Context, packages: Set<String>): Int {
        if (packages.isEmpty() || !hasUsageAccess(context)) return 0
        val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val start = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val stats = usm.queryUsageStats(
            UsageStatsManager.INTERVAL_DAILY, start, System.currentTimeMillis(),
        ) ?: return 0
        val totalMs = stats.filter { it.packageName in packages }
            .sumOf { it.totalTimeInForeground }
        return (totalMs / 60_000L).toInt()
    }

    fun gamingLimitExceeded(context: Context, policy: Policy): Boolean {
        if (policy.gamingPackages.isEmpty()) return false
        // A zero cap means gaming is fully blocked, not unlimited.
        if (policy.gamingDailyLimitMinutes <= 0) return true
        return foregroundMinutesToday(context, policy.gamingPackages) >=
            policy.gamingDailyLimitMinutes
    }
}
