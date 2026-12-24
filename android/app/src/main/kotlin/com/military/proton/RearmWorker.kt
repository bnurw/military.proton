package com.military.proton

import android.content.Context
import android.provider.Settings
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/**
 * Periodic re-arm + tamper sweep. AlarmManager handles exact window
 * boundaries; this worker is the safety net across reboot, force-stop
 * recovery, OEM battery killers and permission revocation:
 *  - re-schedules window alarms,
 *  - records permission_revoked if Accessibility / Notification access
 *    was turned off while a signed contract is active,
 *  - touches the heartbeat used by force-stop detection.
 */
class RearmWorker(context: Context, params: WorkerParameters) :
    Worker(context, params) {

    override fun doWork(): Result {
        val context = applicationContext
        val policy = PolicyStore.load(context)
        if (policy?.signed == true && !policy.isExpired()) {
            if (!PermissionChecks.accessibilityEnabled(context)) {
                TamperQueue.record(
                    context, TamperKind.PERMISSION_REVOKED,
                    "accessibility service disabled",
                )
            }
            if (!PermissionChecks.notificationAccessEnabled(context)) {
                TamperQueue.record(
                    context, TamperKind.PERMISSION_REVOKED,
                    "notification listener disabled",
                )
            }
            WindowAlarmScheduler.reschedule(context)
        }
        TamperQueue.touchHeartbeat(context)
        return Result.success()
    }

    companion object {
        private const val WORK_NAME = "military_proton_rearm"

        fun schedule(context: Context) {
            val request = PeriodicWorkRequestBuilder<RearmWorker>(
                15, TimeUnit.MINUTES,
            )
                .setConstraints(Constraints.Builder().build())
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                WORK_NAME, ExistingPeriodicWorkPolicy.KEEP, request,
            )
        }
    }
}

/** One definition of each permission check, shared by UI status + worker. */
object PermissionChecks {
    fun accessibilityEnabled(context: Context): Boolean =
        Settings.Secure.getString(
            context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ).orEmpty().contains("${context.packageName}/")

    fun notificationAccessEnabled(context: Context): Boolean =
        Settings.Secure.getString(
            context.contentResolver, "enabled_notification_listeners",
        ).orEmpty().contains(context.packageName)
}
