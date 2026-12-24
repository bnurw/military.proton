package com.military.proton

import android.app.Notification
import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log

/**
 * Notification interception.
 *  - During a locked anchor/deep-work window or a notification block
 *    window: suppress ALL non-whitelisted notifications.
 *  - Outside those windows: suppress blocked/gaming packages only
 *    during notification block windows (previous behaviour).
 * Never touches: whitelist packages, call/alarm categories, ongoing
 * system notifications. OTP/bank messages survive via the default-SMS
 * whitelist. There is no unblock path here — rules only tighten.
 */
class NotificationBlockerService : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        sbn ?: return
        val pkg = sbn.packageName.orEmpty()
        if (pkg.isBlank() || pkg == packageName) return
        if (sbn.isOngoing) return

        val category = sbn.notification?.category
        if (category == Notification.CATEGORY_CALL ||
            category == Notification.CATEGORY_ALARM
        ) return

        val policy = PolicyStore.load(this) ?: return
        if (!policy.signed || policy.isExpired()) return
        if (Whitelist.isWhitelisted(this, policy, pkg)) return

        val suppressAll = policy.activeLockedWindow() != null ||
            policy.inNotificationBlockWindow()
        val suppressListed = (pkg in policy.blockedPackages ||
            pkg in policy.gamingPackages) && policy.inNotificationBlockWindow()
        if (!suppressAll && !suppressListed) return

        cancelNotification(sbn.key)
        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val count = prefs.getInt(KEY_CANCELLED_COUNT, 0) + 1
        prefs.edit().putInt(KEY_CANCELLED_COUNT, count).apply()
        Log.i(TAG, "Cancelled notification from $pkg (total $count)")
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        TamperQueue.touchHeartbeat(this)
        WindowAlarmScheduler.reschedule(this)
        RearmWorker.schedule(this)
    }

    override fun onListenerDisconnected() {
        TamperQueue.record(
            this, TamperKind.PERMISSION_REVOKED, "notification listener disconnected",
        )
        super.onListenerDisconnected()
    }

    companion object {
        private const val TAG = "MilitaryProtonNotif"
        const val PREFS = "military_proton_stats"
        const val KEY_CANCELLED_COUNT = "cancelled_notification_count"
    }
}
