package com.military.proton

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.view.accessibility.AccessibilityEvent

/**
 * Foreground enforcement. Rules, in order:
 *  1. Whitelist always wins (dialer, emergency, alarms, SMS/OTP, own app).
 *  2. Locked anchor/deep-work window: shield EVERY non-whitelisted app.
 *  3. Blocked package inside a block window -> shield.
 *  4. Gaming package at 100% of daily or weekly cap -> shield for the
 *     remainder of the day/week.
 *  5. Short-video surface (Reels/Shorts registry) when blockShortVideo.
 *
 * canRetrieveWindowContent=true is required to receive window class /
 * description signals for rule 5 on some OEM builds; we read ONLY the
 * event's package, class name and content description — never screen
 * text, never node trees. Justification documented for store review.
 */
class BlockerAccessibilityService : AccessibilityService() {

    private var lastShieldAtMs: Long = 0L
    private var lastShieldKey: String = ""

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        event ?: return
        if (event.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED &&
            event.eventType != AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED
        ) return
        val pkg = event.packageName?.toString().orEmpty()
        if (pkg.isBlank() || pkg == packageName) return

        val policy = PolicyStore.load(this) ?: return
        if (!policy.signed || policy.isExpired()) return
        if (Whitelist.isWhitelisted(this, policy, pkg)) return

        val locked = policy.activeLockedWindow()
        val reason: String = when {
            locked != null ->
                "${locked.label.ifBlank { "Locked window" }} is active. " +
                    "Only emergency and whitelisted apps are available."
            pkg in policy.blockedPackages && policy.inBlockWindow() != null ->
                "This app is inside a locked block window."
            pkg in policy.gamingPackages &&
                UsageStatsHelper.gamingCaps(this, policy).exceeded -> {
                val caps = UsageStatsHelper.gamingCaps(this, policy)
                if (caps.weeklyExceeded && !caps.dailyExceeded) {
                    "Weekly gaming limit (${policy.gamingWeeklyLimitMinutes} min) " +
                        "is used up. Gaming unlocks next week."
                } else {
                    "Today's gaming limit (${policy.gamingDailyLimitMinutes} min) " +
                        "is used up. Gaming unlocks tomorrow."
                }
            }
            policy.blockShortVideo -> {
                val surface = ShortVideoRegistry.match(
                    pkg,
                    event.className?.toString(),
                    event.contentDescription?.toString(),
                ) ?: return
                "$surface is blocked by your contract."
            }
            else -> return
        }

        val now = System.currentTimeMillis()
        val key = "$pkg|$reason"
        if (key == lastShieldKey && now - lastShieldAtMs < 1_500L) return
        lastShieldKey = key
        lastShieldAtMs = now
        TamperQueue.touchHeartbeat(this)

        startActivity(
            Intent(this, ShieldActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
                putExtra(ShieldActivity.EXTRA_BLOCKED_PACKAGE, pkg)
                putExtra(ShieldActivity.EXTRA_REASON, reason)
            }
        )
    }

    override fun onInterrupt() = Unit

    override fun onServiceConnected() {
        super.onServiceConnected()
        TamperQueue.checkForceStop(this)
        WindowAlarmScheduler.reschedule(this)
        RearmWorker.schedule(this)
    }

    override fun onUnbind(intent: Intent?): Boolean {
        TamperQueue.record(
            this, TamperKind.PERMISSION_REVOKED, "accessibility service unbound",
        )
        return super.onUnbind(intent)
    }
}
