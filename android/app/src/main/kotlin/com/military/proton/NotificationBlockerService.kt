package com.military.proton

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
 * Never touches: whitelist packages and genuine call/alarm
 * notifications from system/whitelisted packages. Spoofed call/alarm
 * categories from blocked apps are suppressed (OS-12); ongoing
 * notifications from blocked/gaming apps are suppressed inside
 * windows. OTPs survive via the default-SMS/RCS whitelist (OS-15).
 * There is no unblock path here — rules only tighten.
 */
class NotificationBlockerService : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        sbn ?: return
        val pkg = sbn.packageName.orEmpty()
        if (pkg.isBlank() || pkg == packageName) return
        val policy = PolicyStore.load(this) ?: return
        if (!policy.signed || policy.isExpired(this)) return
        // OS-12 decision in PureLogic: call/alarm category honoured
        // only from whitelisted/system packages (spoof guard); ongoing
        // notifications from blocked/gaming packages suppressed inside
        // locked/notification windows. Heads-up flash before cancel
        // is a platform limit that cannot be fully prevented.
        val suppress = shouldSuppressNotification(
            pkg = pkg,
            category = sbn.notification?.category,
            isOngoing = sbn.isOngoing,
            // Custom lock: only emergency-path packages keep
            // notifications (call/alarm/OTP); user whitelist silent.
            isWhitelisted = if (policy.customLockActive(this)) {
                Whitelist.isCustomLockWhitelisted(this, pkg)
            } else {
                Whitelist.isWhitelisted(this, policy, pkg)
            },
            isSystemPackage = Whitelist.isTrustedCategoryPackage(this, pkg),
            isBlockedOrGaming = pkg in policy.blockedPackages ||
                pkg in policy.gamingPackages,
            suppressAllWindow = policy.activeLockedWindow(this) != null ||
                policy.customLockActive(this),
            notificationWindow = policy.inNotificationBlockWindow(this),
        )
        if (!suppress) return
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
