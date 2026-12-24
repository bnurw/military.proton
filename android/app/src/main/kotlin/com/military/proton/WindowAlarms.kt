package com.military.proton

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import java.util.Calendar

/**
 * Exact alarms at every block/locked-window boundary. Their job is to
 * wake the enforcement layer at window start/end and re-arm the next
 * boundary. RearmWorker (WorkManager) is the periodic safety net;
 * AlarmManager gives exact boundary timing.
 */
object WindowAlarmScheduler {

    fun reschedule(context: Context) {
        val policy = PolicyStore.load(context) ?: return
        if (!policy.signed || policy.isExpired()) return
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val boundaries = (policy.blockWindows + policy.notificationBlockWindows)
            .flatMap { listOf(it.startMinute, it.endMinute) } +
            policy.lockedWindows.flatMap { listOf(it.startMinute, it.endMinute) }
            .distinct()
        boundaries.forEachIndexed { index, minute ->
            val triggerAt = nextOccurrence(minute)
            val pending = PendingIntent.getBroadcast(
                context,
                REQUEST_BASE + index,
                Intent(context, WindowAlarmReceiver::class.java),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                alarmManager.canScheduleExactAlarms()
            if (canExact) {
                alarmManager.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP, triggerAt, pending,
                )
            } else {
                // Without the exact-alarm grant we still wake near the boundary.
                alarmManager.setAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP, triggerAt, pending,
                )
            }
        }
    }

    private fun nextOccurrence(minuteOfDay: Int): Long {
        val cal = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, minuteOfDay / 60)
            set(Calendar.MINUTE, minuteOfDay % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        if (cal.timeInMillis <= System.currentTimeMillis()) {
            cal.add(Calendar.DAY_OF_YEAR, 1)
        }
        return cal.timeInMillis
    }

    private const val REQUEST_BASE = 9_000
}

class WindowAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        // Boundary reached: re-arm the next boundary. Enforcement itself is
        // evaluated live by the accessibility/notification services.
        WindowAlarmScheduler.reschedule(context)
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        when (intent?.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                TamperQueue.checkForceStop(context)
                WindowAlarmScheduler.reschedule(context)
                RearmWorker.schedule(context)
            }
        }
    }
}
