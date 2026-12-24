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
        if (!policy.signed || policy.isExpired(context)) return
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val effectiveNow = policy.effectiveNowMs(context)
        if (effectiveNow == null) {
            // Fail-closed time (OS-01): enforcement is already locked;
            // wake periodically to re-evaluate once Dart re-syncs.
            scheduleAt(
                context, alarmManager, REQUEST_BASE,
                System.currentTimeMillis() + 15 * 60 * 1000L,
            )
            return
        }
        val boundaries = (policy.blockWindows + policy.notificationBlockWindows)
            .flatMap { listOf(it.startMinute, it.endMinute) } +
            policy.lockedWindows.flatMap { listOf(it.startMinute, it.endMinute) } +
            // Night lock boundaries are exact too (12:30 / 3:00),
            // judged in the contract timezone like every window.
            listOf(policy.nightLockStartMinute, policy.nightLockEndMinute)
            .distinct()
        // OS-11: contract-timezone midnight boundary so rolling
        // locked windows + alarms re-evaluate on the new contract day
        // even if Dart never opens.
        val allBoundaries = (boundaries + 0).distinct()
        allBoundaries.forEachIndexed { index, minute ->
            // Boundary in contract timezone on authoritative time,
            // converted to a wall-clock trigger by elapsed delta so a
            // manipulated device clock cannot shift the wake-up.
            val boundaryEpoch = nextOccurrenceEpochMs(
                policy.timezoneId, minute, effectiveNow,
            )
            val triggerAt = System.currentTimeMillis() +
                (boundaryEpoch - effectiveNow)
            scheduleAt(context, alarmManager, REQUEST_BASE + index, triggerAt)
        }
        // Session ends are exact boundaries too: custom lock,
        // study, key unlock and the night grace re-lock/re-open
        // on time even for a static foreground app and even if
        // the overlay clock process died.
        val sessionEnds = listOf(
            policy.customLockEndEpochMs,
            policy.studyModeEndEpochMs,
            EmergencyKeys.mergedState(context, policy)
                .keyUnlockUntilEpochMs,
            NightLockState.graceUntilEpochMs(context, policy),
        ).filter { it > effectiveNow }
        sessionEnds.forEachIndexed { index, endEpoch ->
            val triggerAt = System.currentTimeMillis() +
                (endEpoch - effectiveNow)
            scheduleAt(
                context, alarmManager,
                REQUEST_BASE + 100 + index, triggerAt,
            )
        }
    }

    private fun scheduleAt(
        context: Context,
        alarmManager: AlarmManager,
        requestCode: Int,
        triggerAtMs: Long,
    ) {
        val pending = PendingIntent.getBroadcast(
            context,
            requestCode,
            Intent(context, WindowAlarmReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            alarmManager.canScheduleExactAlarms()
        if (canExact) {
            alarmManager.setExactAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP, triggerAtMs, pending,
            )
        } else {
            // Without the exact-alarm grant we still wake near the boundary.
            alarmManager.setAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP, triggerAtMs, pending,
            )
        }
    }

    /** Next epoch ms at which contract-timezone minute-of-day occurs. */
    private fun nextOccurrenceEpochMs(
        timezoneId: String,
        minuteOfDay: Int,
        effectiveNowMs: Long,
    ): Long {
        val cal = contractCalendar(timezoneId, effectiveNowMs).apply {
            set(Calendar.HOUR_OF_DAY, minuteOfDay / 60)
            set(Calendar.MINUTE, minuteOfDay % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        if (cal.timeInMillis <= effectiveNowMs) {
            cal.add(Calendar.DAY_OF_YEAR, 1)
        }
        return cal.timeInMillis
    }

    private const val REQUEST_BASE = 9_000
}

class WindowAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        // OS-10: boundary reached — re-arm, and shield an app that is
        // ALREADY foreground when the window starts (no window-state
        // event fires for a static screen/game already open).
        WindowAlarmScheduler.reschedule(context)
        val policy = PolicyStore.load(context) ?: return
        if (!policy.signed || policy.isExpired(context)) return
        // Key-cancelled session: boundary alarms must not bring
        // the shield back inside the cancelled lock.
        if (policy.keyUnlockActive(context)) return
        val foreground = foregroundPackage(context) ?: return
        if (foreground == context.packageName) return
        if (policy.customLockActive(context)) {
            if (!Whitelist.isCustomLockWhitelisted(context, foreground)) {
                ShieldLauncher.launch(
                    context, foreground,
                    "Custom lock is active. Only emergency calls " +
                        "are available until it ends.",
                )
            }
            return
        }
        if (Whitelist.isWhitelisted(context, policy, foreground)) return
        val locked = policy.activeLockedWindow(context)
        val blockedNow = foreground in policy.blockedPackages &&
            policy.inBlockWindow(context) != null
        val gamingNow = foreground in policy.gamingPackages &&
            UsageStatsHelper.gamingCaps(context, policy).exceeded
        if (locked == null && !blockedNow && !gamingNow) return
        if (locked?.kind == "night") {
            NightLockState.recordAttempt(context, policy)
        }
        ShieldLauncher.launch(
            context, foreground,
            when {
                locked?.kind == "night" -> "Night lock until 3:00 AM."
                locked != null ->
                    "${locked.label.ifBlank { "Locked window" }} is active."
                else -> "This app is inside a locked block window."
            },
        )
    }

    /** Most recent foreground package from usage events (needs usage
     *  access; null when unavailable — accessibility still covers
     *  app switches). */
    private fun foregroundPackage(context: Context): String? {
        if (!UsageStatsHelper.hasUsageAccess(context)) return null
        return try {
            val usm = context.getSystemService(Context.USAGE_STATS_SERVICE)
                as android.app.usage.UsageStatsManager
            val end = System.currentTimeMillis()
            val events = usm.queryEvents(end - 120_000L, end)
            var latest: String? = null
            val event = android.app.usage.UsageEvents.Event()
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                if (event.eventType ==
                    android.app.usage.UsageEvents.Event.MOVE_TO_FOREGROUND
                ) {
                    latest = event.packageName
                }
            }
            latest
        } catch (_: Exception) {
            null
        }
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
