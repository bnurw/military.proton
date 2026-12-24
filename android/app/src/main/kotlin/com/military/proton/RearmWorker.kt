package com.military.proton

import android.app.AlarmManager
import android.app.NotificationManager
import android.content.Context
import android.os.Build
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
 *  - records permission_revoked (once per episode) if Accessibility,
 *    Notification, Usage, Device Admin or Overlay was turned off while
 *    a signed contract is active,
 *  - touches the heartbeat used by force-stop detection.
 */
class RearmWorker(context: Context, params: WorkerParameters) :
    Worker(context, params) {

    override fun doWork(): Result {
        val context = applicationContext
        val policy = PolicyStore.load(context)
        if (policy?.signed == true && !policy.isExpired(context)) {
            sweepRevokedPermissions(context)
            WindowAlarmScheduler.reschedule(context)
        }
        PolicyStore.touchTimeGuard(context)
        TamperQueue.touchHeartbeat(context)
        return Result.success()
    }

    /**
     * Permission sweep (OS-04): accessibility, notification listener,
     * usage access, device admin and overlay. Each revocation is
     * recorded ONCE per episode (persisted set), not every 15 minutes;
     * restoring a permission clears its episode so a later revocation
     * records again.
     */
    private fun sweepRevokedPermissions(context: Context) {
        val currentlyRevoked = mutableSetOf<String>()
        if (!PermissionChecks.accessibilityEnabled(context)) {
            currentlyRevoked += "accessibility service disabled"
        }
        if (!PermissionChecks.notificationAccessEnabled(context)) {
            currentlyRevoked += "notification listener disabled"
        }
        if (!UsageStatsHelper.hasUsageAccess(context)) {
            currentlyRevoked += "usage access disabled"
        }
        if (!DeviceAdminHelper.isActive(context)) {
            currentlyRevoked += "device admin inactive"
        }
        if (!Settings.canDrawOverlays(context)) {
            currentlyRevoked += "overlay permission disabled"
        }
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE)
            as AlarmManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            !alarmManager.canScheduleExactAlarms()
        ) {
            currentlyRevoked += "exact alarm permission disabled"
        }
        val notificationManager = context.getSystemService(
            Context.NOTIFICATION_SERVICE,
        ) as NotificationManager
        if (!notificationManager.areNotificationsEnabled()) {
            currentlyRevoked += "notifications disabled"
        }
        // OS-06: airplane-mode state change between sweeps (shade
        // toggle that the broadcast may have missed on some OEMs).
        val airplaneOn = Settings.Global.getInt(
            context.contentResolver, Settings.Global.AIRPLANE_MODE_ON, 0,
        ) == 1
        val statePrefs = context.getSharedPreferences(
            "military_proton_state", Context.MODE_PRIVATE,
        )
        val wasAirplane = statePrefs.getBoolean("airplane_mode_on", false)
        if (airplaneOn != wasAirplane) {
            statePrefs.edit().putBoolean("airplane_mode_on", airplaneOn).apply()
            TamperQueue.record(
                context, TamperKind.PERMISSION_REVOKED,
                "airplane mode toggled during contract",
            )
        }
        val prefs = context.getSharedPreferences(
            "military_proton_state", Context.MODE_PRIVATE,
        )
        val previouslyRevoked =
            prefs.getStringSet(KEY_REVOKED_PERMISSIONS, emptySet()) ?: emptySet()
        for (detail in newlyRevokedPermissions(previouslyRevoked, currentlyRevoked)) {
            TamperQueue.record(context, TamperKind.PERMISSION_REVOKED, detail)
        }
        prefs.edit()
            .putStringSet(KEY_REVOKED_PERMISSIONS, currentlyRevoked)
            .apply()
        // OS-06: persistent re-prompt until core protection is back.
        ShieldLauncher.permissionReprompt(context, currentlyRevoked)
    }

    companion object {
        private const val WORK_NAME = "military_proton_rearm"
        private const val KEY_REVOKED_PERMISSIONS = "revoked_permissions"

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
