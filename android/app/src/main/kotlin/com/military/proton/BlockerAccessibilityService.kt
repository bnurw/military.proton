package com.military.proton

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.view.accessibility.AccessibilityEvent

/**
 * Foreground-app enforcement. Watches window-state changes only;
 * canRetrieveWindowContent=false in the config, so no screen content is read.
 *
 * Rules, in order:
 *  1. Whitelist always wins (dialer, emergency, alarms, SMS/OTP, own app,
 *     user-designated emergency/bank apps). Settings is blocked only if the
 *     user explicitly listed it and it is not whitelisted.
 *  2. A blocked package inside a block window -> shield.
 *  3. A gaming package after today's gaming limit is used up -> shield.
 */
class BlockerAccessibilityService : AccessibilityService() {

    private var lastShieldAtMs: Long = 0L
    private var lastShieldPackage: String = ""

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event?.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val pkg = event.packageName?.toString().orEmpty()
        if (pkg.isBlank() || pkg == packageName) return

        val policy = PolicyStore.load(this) ?: return
        if (!policy.signed || policy.isExpired()) return
        if (Whitelist.isWhitelisted(this, policy, pkg)) return

        val window = policy.inBlockWindow()
        val reason = when {
            pkg in policy.blockedPackages && window != null ->
                "Locked block window" + window.label.takeIf { it.isNotBlank() }
                    ?.let { ": $it" }.orEmpty() + "."
            pkg in policy.gamingPackages &&
                UsageStatsHelper.gamingLimitExceeded(this, policy) ->
                "Today's gaming limit (${policy.gamingDailyLimitMinutes} min) is used up."
            else -> return
        }

        // Debounce repeated window events for the same package.
        val now = System.currentTimeMillis()
        if (pkg == lastShieldPackage && now - lastShieldAtMs < 1_500L) return
        lastShieldPackage = pkg
        lastShieldAtMs = now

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
        WindowAlarmScheduler.reschedule(this)
    }
}
