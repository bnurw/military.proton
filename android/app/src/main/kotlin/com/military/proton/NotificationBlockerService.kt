package com.military.proton

import android.app.Notification
import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log

/**
 * Cancels notifications from blocked packages during notification block
 * windows. Never touches: whitelist packages, calls, alarms, or ongoing
 * system notifications. OTP/bank messages survive via the SMS/bank whitelist.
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
        if (pkg !in policy.blockedPackages && pkg !in policy.gamingPackages) return
        if (Whitelist.isWhitelisted(this, policy, pkg)) return
        if (!policy.inNotificationBlockWindow()) return

        cancelNotification(sbn.key)
        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val count = prefs.getInt(KEY_CANCELLED_COUNT, 0) + 1
        prefs.edit().putInt(KEY_CANCELLED_COUNT, count).apply()
        Log.i(TAG, "Cancelled notification from $pkg (total $count)")
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        WindowAlarmScheduler.reschedule(this)
    }

    companion object {
        private const val TAG = "MilitaryProtonNotif"
        const val PREFS = "military_proton_stats"
        const val KEY_CANCELLED_COUNT = "cancelled_notification_count"
    }
}
