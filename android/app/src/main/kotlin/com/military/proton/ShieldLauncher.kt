package com.military.proton

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * One way to raise the shield (OS-09/OS-10), shared by the
 * accessibility service and the window-alarm receiver.
 *
 * Primary: direct activity start (accessibility services and exact
 * alarms are background-activity-launch exempt on stock Android).
 * Fallback: if the start throws or overlay permission was revoked on
 * an OEM build that blocks background starts, a full-screen-intent
 * notification raises the same ShieldActivity. Full-screen intent
 * needs USE_FULL_SCREEN_INTENT; on Android 14+ it may need the user
 * grant — if that is also denied the notification still shows as a
 * heads-up the user cannot miss, and the next accessibility event
 * re-shields. That residual is a platform limit, documented.
 */
object ShieldLauncher {

    private const val CHANNEL_ID = "military_proton_shield"
    private const val NOTIF_ID = 9101
    const val REPROMPT_NOTIF_ID = 9102

    fun shieldIntent(context: Context, pkg: String, reason: String): Intent =
        Intent(context, ShieldActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
            putExtra(ShieldActivity.EXTRA_BLOCKED_PACKAGE, pkg)
            putExtra(ShieldActivity.EXTRA_REASON, reason)
        }

    fun launch(context: Context, pkg: String, reason: String) {
        try {
            context.startActivity(shieldIntent(context, pkg, reason))
        } catch (_: Exception) {
            fullScreenFallback(context, pkg, reason)
        }
    }

    private fun fullScreenFallback(context: Context, pkg: String, reason: String) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as NotificationManager
        ensureChannel(manager)
        val pending = PendingIntent.getActivity(
            context, NOTIF_ID, shieldIntent(context, pkg, reason),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentTitle("Military Proton — locked window")
            .setContentText(reason.ifBlank { "This app is inside a locked block window." })
            .setCategory(Notification.CATEGORY_ALARM)
            .setFullScreenIntent(pending, true)
            .setContentIntent(pending)
            .setAutoCancel(true)
            .build()
        try {
            manager.notify(NOTIF_ID, notification)
        } catch (_: Exception) {
            // Notifications revoked too: next accessibility event retries.
        }
    }

    /**
     * Re-prompt when a core permission is revoked mid-contract (OS-06):
     * a persistent notification naming what was turned off, tapping it
     * opens Military Proton setup. Cleared when all core permissions
     * are back.
     */
    fun permissionReprompt(context: Context, revoked: Set<String>) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as NotificationManager
        if (revoked.isEmpty()) {
            manager.cancel(REPROMPT_NOTIF_ID)
            return
        }
        ensureChannel(manager)
        val open = PendingIntent.getActivity(
            context, REPROMPT_NOTIF_ID,
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentTitle("Contract protection is off")
            .setContentText(
                "Turned off: ${revoked.joinToString(", ")}. " +
                    "Your contract is still active — re-enable in setup.",
            )
            .setStyle(
                Notification.BigTextStyle().bigText(
                    "Turned off: ${revoked.joinToString(", ")}. " +
                        "Your 90-day contract is still active and this " +
                        "revocation was logged. Re-enable protection " +
                        "in Military Proton setup.",
                ),
            )
            .setOngoing(true)
            .setContentIntent(open)
            .build()
        try {
            manager.notify(REPROMPT_NOTIF_ID, notification)
        } catch (_: Exception) {
            // Best effort; worker retries next sweep.
        }
    }

    private fun ensureChannel(manager: NotificationManager) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID, "Contract lock",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Locked-window shield and protection alerts"
                setSound(null, null)
                enableVibration(false)
            },
        )
    }
}
