package com.military.proton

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
        // Emergency key unlock (Nur): notifications behave
        // normally for the unlocked session; nothing is stored.
        if (policy.keyUnlockActive(this)) return
        // OS-12 decision in PureLogic: call/alarm category honoured
        // only from whitelisted/system packages (spoof guard); ongoing
        // notifications from blocked/gaming packages suppressed inside
        // locked/notification windows. Heads-up flash before cancel
        // is a platform limit that cannot be fully prevented.
        val whitelisted = if (policy.customLockActive(this) ||
            policy.activeLockedWindow(this)?.kind == "custom_lock"
        ) {
            Whitelist.isCustomLockWhitelisted(this, pkg)
        } else {
            Whitelist.isWhitelisted(this, policy, pkg)
        }
        // SECURITY (Nur): bank/OTP/alarm/emergency whitelist
        // notifications are never blocked and never stored in
        // the inbox. Return before any cancel or storage.
        if (whitelisted) return
        val suppress = shouldSuppressNotification(
            pkg = pkg,
            category = sbn.notification?.category,
            isOngoing = sbn.isOngoing,
            // Custom lock: only emergency-path packages keep
            // notifications (call/alarm/OTP); user whitelist silent.
            isWhitelisted = false,
            isSystemPackage = Whitelist.isTrustedCategoryPackage(this, pkg),
            isBlockedOrGaming = pkg in policy.blockedPackages ||
                pkg in policy.gamingPackages,
            suppressAllWindow = policy.activeLockedWindow(this) != null ||
                policy.customLockActive(this) ||
                policy.studyModeActive(this),
            notificationWindow = policy.inNotificationBlockWindow(this),
        )
        if (!suppress) return
        cancelNotification(sbn.key)
        // Today-only, encrypted, deduped by key + original post
        // time so updates of one notification count once. See
        // BlockedNotificationCounter.
        val count = BlockedNotificationCounter.recordBlocked(
            this, policy, "${sbn.key}|${sbn.postTime}",
        )
        // Inbox (Nur): keep the suppressed notification for
        // free-time review. Only suppressed ones reach here;
        // whitelist returned above, so bank/OTP/alarm/emergency
        // content is never stored.
        // Extra storage guard: even when a user-whitelisted app
        // is silenced by a custom lock, its content (e.g. a bank
        // app the user whitelisted) is never written to the
        // inbox. Same for emergency-contact apps and any
        // call/alarm category notification.
        val neverStore = pkg in policy.whitelistPackages ||
            policy.emergencyContacts.any {
                it.pkg.isNotBlank() && it.pkg == pkg
            } ||
            sbn.notification?.category == "call" ||
            sbn.notification?.category == "alarm"
        if (neverStore) {
            Log.i(TAG, "Cancelled notification from $pkg (today $count)")
            return
        }
        val extras = sbn.notification?.extras
        val title = extras?.getCharSequence("android.title")
            ?.toString().orEmpty()
        val text = (extras?.getCharSequence("android.bigText")
            ?: extras?.getCharSequence("android.text")
            ?: extras?.getCharSequence("android.subText"))
            ?.toString().orEmpty()
        NotificationInboxStore.record(
            this, "${sbn.key}|${sbn.postTime}", pkg, title, text,
            sbn.postTime,
        )
        Log.i(TAG, "Cancelled notification from $pkg (today $count)")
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
    }
}
