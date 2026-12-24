package com.military.proton

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityEvent

/**
 * Foreground enforcement. Rules, in order:
 *  1. Whitelist always wins (dialer, emergency, alarms, SMS/OTP, own app).
 *  2. Locked anchor/deep-work window: shield EVERY non-whitelisted app.
 *  3. Blocked package inside a block window -> shield.
 *  4. Gaming package at 100% of daily or weekly cap -> shield for the
 *     remainder of the day/week.
 *  5. Short-video surface (Reels/Shorts registry) when blockShortVideo.
 *  6. Feed scrolling in Facebook/Instagram (entry allowed so
 *     Messenger is reachable; scrolls shield) when blockShortVideo.
 *
 * Settings is NOT whitelisted: during locked windows it is shielded
 * like every other app, so permissions cannot be revoked mid-lock
 * from Settings (OS-06). The notification shade / quick settings
 * cannot be blocked by any consumer app — airplane-mode toggles from
 * the shade are detected and logged as tamper instead (Tamper.kt),
 * and authoritative time means airplane mode unlocks nothing.
 *
 * canRetrieveWindowContent=true is required to receive window class /
 * description signals for rule 5 on some OEM builds; we read ONLY the
 * event's package, class name and content description — never screen
 * text, never node trees. Justification documented for store review.
 */
class BlockerAccessibilityService : AccessibilityService() {

    private var lastShieldAtMs: Long = 0L
    private var lastShieldKey: String = ""
    // OS-16: gaming caps are usage-stats queries — reuse for 10 s
    // across events (was 30 s; shorter = less cap overshoot).
    private var cachedCaps: CapState? = null
    private var cachedCapsAtMs: Long = 0L
    private var cachedCapsPkg: String = ""
    private var lastHeartbeatAtMs: Long = 0L
    private var lastShadeCloseAtMs: Long = 0L

    // In-session gaming cap (Nur): cap checks used to run only on
    // accessibility events, so a game already in the foreground could
    // run past its cap until the next window event. While a gaming
    // package is foreground, re-check every 15 s with a fresh
    // (uncached) usage query and shield the moment the cap is hit.
    private val capHandler = Handler(Looper.getMainLooper())
    private var foregroundPkg: String = ""
    private var capCheckScheduled: Boolean = false
    private val capCheckRunnable = Runnable {
        capCheckScheduled = false
        checkGamingCapInSession()
    }

    private fun scheduleCapCheck() {
        if (capCheckScheduled) return
        capCheckScheduled = true
        capHandler.postDelayed(capCheckRunnable, 15_000L)
    }

    private fun stopCapCheck() {
        capCheckScheduled = false
        capHandler.removeCallbacks(capCheckRunnable)
    }

    private fun checkGamingCapInSession() {
        val pkg = foregroundPkg
        if (pkg.isBlank() || pkg == packageName) return
        val policy = PolicyStore.load(this) ?: return
        if (!policy.signed || policy.isExpired(this)) return
        if (pkg !in policy.gamingPackages) return
        if (Whitelist.isWhitelisted(this, policy, pkg)) return
        // Fresh query, bypassing the event cache.
        val caps = UsageStatsHelper.gamingCaps(this, policy)
        cachedCaps = caps
        cachedCapsAtMs = System.currentTimeMillis()
        cachedCapsPkg = pkg
        if (!caps.exceeded) {
            scheduleCapCheck()
            return
        }
        val reason = if (!UsageStatsHelper.hasUsageAccess(this)) {
            "Usage access is off, so gaming stays locked. " +
                "Re-enable usage access in Military Proton setup."
        } else if (caps.weeklyExceeded && !caps.dailyExceeded) {
            "Weekly gaming limit (${policy.gamingWeeklyLimitMinutes} min) " +
                "is used up. Gaming unlocks next week."
        } else {
            "Today's gaming limit (${policy.gamingDailyLimitMinutes} min) " +
                "is used up. Gaming unlocks tomorrow."
        }
        lastShieldKey = "$pkg|$reason"
        lastShieldAtMs = System.currentTimeMillis()
        ShieldLauncher.launch(this, pkg, reason)
    }

    private fun gamingCaps(policy: Policy, pkg: String): CapState {
        val now = System.currentTimeMillis()
        val hit = cachedCaps
        if (hit != null && pkg == cachedCapsPkg && now - cachedCapsAtMs < 10_000L) {
            return hit
        }
        val caps = UsageStatsHelper.gamingCaps(this, policy)
        cachedCaps = caps
        cachedCapsAtMs = now
        cachedCapsPkg = pkg
        return caps
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        event ?: return
        if (event.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED &&
            event.eventType != AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED &&
            event.eventType != AccessibilityEvent.TYPE_VIEW_SCROLLED
        ) return
        val pkg = event.packageName?.toString().orEmpty()
        if (pkg.isBlank() || pkg == packageName) return

        // Notification shade during a locked window: close it at once
        // (Nur). Best effort only — Android gives consumer apps no API
        // to truly disable the shade; lock-task pinning on the shield
        // blocks it properly when pinning is accepted/provisioned.
        // GLOBAL_ACTION_BACK collapses the shade on most OEM builds.
        if (pkg == "com.android.systemui") {
            // Never BACK on the keyguard: it cancels the unlock /
            // pin prompt and traps emergency access (Nur). Shade
            // closing only applies once the phone is unlocked.
            val km = getSystemService(Context.KEYGUARD_SERVICE)
                as? KeyguardManager
            if (km?.isKeyguardLocked == true) return
            val shadePolicy = PolicyStore.load(this)
            if (shadePolicy != null && shadePolicy.signed &&
                (shadePolicy.activeLockedWindow(this) != null ||
                    shadePolicy.customLockActive(this))
            ) {
                val nowMs = System.currentTimeMillis()
                if (nowMs - lastShadeCloseAtMs > 800L) {
                    lastShadeCloseAtMs = nowMs
                    performGlobalAction(GLOBAL_ACTION_BACK)
                }
            }
            return
        }

        val policy = PolicyStore.load(this) ?: return
        if (!policy.signed || policy.isExpired(this)) return
        foregroundPkg = pkg
        if (pkg in policy.gamingPackages) {
            scheduleCapCheck()
        } else {
            stopCapCheck()
        }
        // Custom lock (Nur): NOTHING except the emergency path.
        // Call bypass closed: leaving the dialer/call UI for any
        // other app re-shields immediately (no debounce below).
        val customLock = policy.customLockActive(this)
        if (customLock) {
            if (Whitelist.isCustomLockWhitelisted(this, pkg)) return
        } else if (Whitelist.isWhitelisted(this, policy, pkg)) {
            return
        }

        // Feed-scroll guard (Nur): entry/taps allowed so Messenger
        // is reachable inside Facebook; scrolling the feed shields.
        if (event.eventType == AccessibilityEvent.TYPE_VIEW_SCROLLED &&
            !customLock && policy.activeLockedWindow(this) == null
        ) {
            if (policy.blockShortVideo &&
                FeedScrollGuard.recordScroll(pkg, System.currentTimeMillis())
            ) {
                ShieldLauncher.launch(this, pkg, FeedScrollGuard.reasonFor(pkg))
            }
            return
        }

        val locked = policy.activeLockedWindow(this)
        val reason: String = when {
            customLock ->
                "Custom lock is active. Only emergency calls are " +
                    "available until it ends."
            locked != null ->
                "${locked.label.ifBlank { "Locked window" }} is active. " +
                    "Only emergency and whitelisted apps are available."
            pkg in policy.blockedPackages && policy.inBlockWindow(this) != null &&
                !(policy.blockShortVideo && pkg in FeedScrollGuard.feedPackages) ->
                "This app is inside a locked block window."
            pkg in policy.gamingPackages && gamingCaps(policy, pkg).exceeded -> {
                val caps = gamingCaps(policy, pkg)
                if (!UsageStatsHelper.hasUsageAccess(this)) {
                    // OS-04: revoking usage access locks gaming.
                    "Usage access is off, so gaming stays locked. " +
                        "Re-enable usage access in Military Proton setup."
                } else if (caps.weeklyExceeded && !caps.dailyExceeded) {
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
        // No debounce during custom lock: call -> other app must
        // re-cover at once.
        if (!customLock && key == lastShieldKey && now - lastShieldAtMs < 1_500L) return
        lastShieldKey = key
        lastShieldAtMs = now
        // Heartbeat file write throttled (OS-16): at most every 5 min.
        if (now - lastHeartbeatAtMs > 300_000L) {
            lastHeartbeatAtMs = now
            TamperQueue.touchHeartbeat(this)
        }
        ShieldLauncher.launch(this, pkg, reason)
    }

    override fun onInterrupt() = Unit

    override fun onServiceConnected() {
        super.onServiceConnected()
        TamperQueue.checkForceStop(this)
        WindowAlarmScheduler.reschedule(this)
        RearmWorker.schedule(this)
    }

    override fun onDestroy() {
        stopCapCheck()
        super.onDestroy()
    }

    override fun onUnbind(intent: Intent?): Boolean {
        stopCapCheck()
        TamperQueue.record(
            this, TamperKind.PERMISSION_REVOKED, "accessibility service unbound",
        )
        return super.onUnbind(intent)
    }
}
