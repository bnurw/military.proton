package com.military.proton

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Build
import android.os.Looper
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * Foreground enforcement. Rules, in order:
 *  1. Whitelist always wins (dialer, emergency, alarms, SMS/OTP, own app).
 *  2. Locked anchor/deep-work window: shield EVERY non-whitelisted app.
 *  3. Blocked package inside a block window -> shield.
 *  4. Gaming package at 100% of daily or weekly cap -> shield for the
 *     remainder of the day/week.
 *  5. Short-video surface (Reels/Shorts registry) when blockShortVideo.
 *  6. Feed scrolling in Facebook/Instagram/YouTube/X (entry
 *     allowed so Messenger is reachable; scrolls shield) when
 *     blockShortVideo.
 *  7. Reels/Shorts tab TAP shields at once (click events only,
 *     exact label — passive tab visibility never shields).
 *  8. Study mode: YouTube watch allowed for one session; Shorts
 *     and feed scrolling still shield; locked/custom override.
 *  9. Emergency key unlock: one spent key cancels this lock
 *     session until it would have ended; next lock normal.
 *     Prayer/anchor lock can never be key-opened.
 *
 * Settings is NOT whitelisted: during locked windows it is shielded
 * like every other app, so permissions cannot be revoked mid-lock
 * from Settings (OS-06). The notification shade / quick settings
 * cannot be blocked by any consumer app — airplane-mode toggles from
 * the shade are detected and logged as tamper instead (Tamper.kt),
 * and authoritative time means airplane mode unlocks nothing.
 *
 * canRetrieveWindowContent=true is required to receive window class /
 * view-id signals (Reels/Shorts player ids, browser address bar);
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
    private var lastUrlCheckAtMs: Long = 0L
    private var lastShadeCloseAtMs: Long = 0L
    private var lastViewIdCheckAtMs: Long = 0L
    private var foregroundSinceMs: Long = 0L
    private var lastNudgeAtMs: Long = 0L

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
        // Long-use nudge (idea adapted from Curbox's sip-and-
        // stretch; original code): 20 continuous minutes in a
        // feed app earns one break reminder pill, at most one
        // per 20 minutes. A nudge, never a lock.
        if (pkg in FeedScrollGuard.feedPackages &&
            foregroundSinceMs > 0L
        ) {
            val nowMs = System.currentTimeMillis()
            if (nowMs - foregroundSinceMs >= 20 * 60_000L &&
                nowMs - lastNudgeAtMs >= 20 * 60_000L
            ) {
                lastNudgeAtMs = nowMs
                MindfulOverlay.showMessage(
                    this,
                    "20 minutes scrolling. Stand up, drink water.",
                )
            }
        }
        if (pkg.isBlank() || pkg == packageName) return
        val policy = PolicyStore.load(this) ?: return
        if (!policy.signed || policy.isExpired(this)) return
        if (policy.keyUnlockActive(this)) return
        // Delay session auto-kick: the short session ended while
        // inside the app, so the shield returns by itself. A
        // locked/custom window shields through the normal path.
        if (policy.delaySeconds > 0 && pkg in policy.blockedPackages &&
            !policy.customLockActive(this) &&
            policy.activeLockedWindow(this) == null
        ) {
            val until = DelayState.sessionUntilEpochMs(this, policy, pkg)
            val now = policy.effectiveNowMs(this)
            if (until > 0L && now != null && now >= until) {
                ShieldLauncher.launch(
                    this, pkg,
                    "Your ${DelayPlan.SESSION_MINUTES} minutes are up. " +
                        "Breathe again, or walk away.",
                )
                return
            }
            if (until > 0L) scheduleCapCheck()
        }
        if (pkg !in policy.gamingPackages) {
            // Curious plan: 5 min allowance ended while inside.
            if (policy.blockShortVideo &&
                pkg in FeedScrollGuard.feedPackages &&
                ScrollPlanState.allowanceExpired(this, policy)
            ) {
                ShieldLauncher.launch(
                    this, pkg,
                    "Scroll time is up. Blocked for 5 minutes.",
                )
            } else if (policy.blockShortVideo &&
                pkg in FeedScrollGuard.feedPackages
            ) {
                scheduleCapCheck()
            }
            return
        }
        if (Whitelist.isWhitelisted(this, policy, pkg)) return
        // Fresh query, bypassing the event cache.
        val caps = UsageStatsHelper.gamingCaps(this, policy)
        cachedCaps = caps
        cachedCapsAtMs = System.currentTimeMillis()
        cachedCapsPkg = pkg
        if (!caps.exceeded || GamingGrace.active(this, policy)) {
            scheduleCapCheck()
            return
        }
        // In-game cap (Nur): inside a game, ask for a few more
        // minutes to end it (phase-capped, once a day) instead
        // of kicking at once. Normal phase: direct block.
        if (UsageStatsHelper.hasUsageAccess(this) &&
            GamingGrace.canOffer(this, policy)
        ) {
            GamingGrace.showAsk(this, policy, pkg) {
                ShieldLauncher.launch(
                    this, pkg,
                    "Gaming limit is used up. " +
                        "Gaming unlocks tomorrow.",
                )
            }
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

    private var cachedSocialMinutes: Int = 0
    private var cachedSocialAtMs: Long = 0L

    /** Shared social-group minutes today, cached 10 s. Usage
     *  access off reads 0 here; gaming fail-closed stays, and
     *  locked windows still shield — revoking usage access is
     *  logged as tamper elsewhere. */
    private fun socialMinutesToday(policy: Policy): Int {
        val now = System.currentTimeMillis()
        if (now - cachedSocialAtMs < 10_000L) {
            return cachedSocialMinutes
        }
        cachedSocialMinutes = UsageStatsHelper
            .foregroundMinutesToday(this, policy, policy.blockedPackages)
        cachedSocialAtMs = now
        return cachedSocialMinutes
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
            event.eventType != AccessibilityEvent.TYPE_VIEW_SCROLLED &&
            event.eventType != AccessibilityEvent.TYPE_VIEW_FOCUSED &&
            event.eventType != AccessibilityEvent.TYPE_VIEW_CLICKED
        ) return
        val pkg = event.packageName?.toString().orEmpty()
        // Reel eye belongs to feed apps only: hide it when a
        // different app's window comes forward. Window-state
        // events only — content/scroll events from a keyboard or
        // from the eye's own overlay window (our package, a
        // LinearLayout class) must not hide it.
        if (event.eventType ==
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED &&
            pkg.isNotBlank() &&
            pkg != "com.android.systemui" &&
            pkg !in FeedScrollGuard.feedPackages &&
            (pkg != packageName ||
                event.className?.toString()
                    ?.endsWith("Activity") == true)
        ) {
            ReelEyeOverlay.hide()
        }
        if (pkg.isBlank() || pkg == packageName) return

        // Notification shade during a locked window ONLY: close
        // it at once (Nur). A short-video/blocked-app shield
        // never closes the shade — the drawer stays pullable.
        // Best effort only — Android gives consumer apps no API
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
                !shadePolicy.keyUnlockActive(this) &&
                !shadePolicy.nightGraceActive(this) &&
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
        // Emergency key unlock (Nur): this lock session only.
        // Everything opens until the unlock ends; the next lock
        // is normal. Emergency path was always free.
        if (policy.keyUnlockActive(this)) {
            stopCapCheck()
            return
        }
        if (pkg != foregroundPkg) {
            foregroundSinceMs = System.currentTimeMillis()
        }
        foregroundPkg = pkg
        if (pkg in policy.gamingPackages ||
            (policy.blockShortVideo && pkg in FeedScrollGuard.feedPackages) ||
            (policy.delaySeconds > 0 && pkg in policy.blockedPackages)
        ) {
            scheduleCapCheck()
        } else {
            stopCapCheck()
        }
        // Custom lock (Nur): NOTHING except the emergency path.
        // Call bypass closed: leaving the dialer/call UI for any
        // other app re-shields immediately (no debounce below).
        val customLock = policy.customLockActive(this)
        val lockedWindow = policy.activeLockedWindow(this)
        // My lock time (Nur): like custom lock session, only
        // emergency path opens; user whitelist stays shut.
        // Prayer window wins overlap (first match), so its
        // normal whitelist rules apply there.
        if (customLock || lockedWindow?.kind == "custom_lock") {
            if (Whitelist.isCustomLockWhitelisted(this, pkg)) return
        } else if (Whitelist.isWhitelisted(this, policy, pkg)) {
            return
        }

        // Reel eye is present inside feed apps from entry, not
        // only after the first scroll; scrolls tick it up. Not
        // during a lock (the shield owns the screen then).
        if (event.eventType ==
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED &&
            !customLock && lockedWindow == null &&
            pkg in FeedScrollGuard.feedPackages
        ) {
            ReelEyeOverlay.show(
                this,
                ReelScrollCounter.todayCount(this, policy, pkg),
            )
        }

        // Study mode (Nur): YouTube watch permission for one
        // session. Locked/custom windows override it below.
        val study = !customLock && lockedWindow == null &&
            policy.studyModeActive(this) && StudyMode.isYouTube(pkg)

        // Reels/Shorts tab tap (Nur): block screen at once, no
        // scroll needed. Click events only + exact label, so a
        // passive tab/shelf never shields. Applies in Study mode
        // too (Shorts always blocked) and whenever the contract
        // blocks short video.
        if (event.eventType == AccessibilityEvent.TYPE_VIEW_CLICKED &&
            !customLock && lockedWindow == null &&
            (policy.blockShortVideo || study)
        ) {
            val tapped = ShortVideoTapGuard.matchTap(
                pkg,
                event.className?.toString(),
                event.contentDescription?.toString(),
            )
            if (tapped != null &&
                ScrollPlanState.onEvent(this, policy, pkg, false) ==
                    ScrollPlanState.Decision.SHIELD
            ) {
                ShieldLauncher.launch(
                    this, pkg, "$tapped is blocked by your contract.",
                )
            }
            return
        }
        if (event.eventType == AccessibilityEvent.TYPE_VIEW_CLICKED) {
            // Ordinary taps never shield; window events decide.
            if (!customLock && lockedWindow == null) return
        }

        // Feed-scroll guard (Nur): entry/taps allowed so Messenger
        // is reachable inside Facebook; scrolling the feed shields.
        // In Study mode YouTube feed scrolling still shields even
        // if the contract toggle is off.
        if (event.eventType == AccessibilityEvent.TYPE_VIEW_SCROLLED &&
            !customLock && lockedWindow == null
        ) {
            // Accuracy (Nur): ignore scroll events with no real
            // movement (layout passes, comment-list settling) so
            // other places never false-block. When the platform
            // gives no delta/index, accept the event.
            val realScroll = if (Build.VERSION.SDK_INT >= 28 &&
                (event.scrollDeltaX != 0 || event.scrollDeltaY != 0)
            ) {
                true
            } else if (event.fromIndex >= 0 && event.toIndex >= 0 &&
                event.fromIndex != event.toIndex
            ) {
                true
            } else {
                // No movement signal at all: trust only when no
                // index signal exists either (some OEM builds).
                event.fromIndex < 0 || event.toIndex < 0
            }
            if (!realScroll) return
            // Count every feed/reel scroll for Analytics (Nur),
            // free time included, toggle on or off.
            if (pkg in FeedScrollGuard.feedPackages) {
                // Reel eye: small side capsule, today's count for
                // this app under an eye, ticking on each counted
                // scroll. Overlay-permission gated inside; drag
                // it to move it, it snaps back to a side.
                val counted = ReelScrollCounter.recordScroll(
                    this, policy, pkg,
                )
                if (counted != null) {
                    ReelEyeOverlay.show(this, counted)
                }
            }
            // Daily reels cap (idea adapted from Curbox's daily
            // reel limit): once today's scrolls reach the cap,
            // scrolling shields whatever the plan says. Entry
            // stays allowed so Messenger remains reachable.
            // YouTube home/subscriptions/profile exempt (Nur):
            // only a Shorts surface shields there, cap included
            // (handled in the surface branch below).
            if (policy.reelsDailyLimit > 0 &&
                (study || pkg !in StudyMode.youtubePackages) &&
                ReelScrollCounter.totalToday(this, policy) >=
                policy.reelsDailyLimit
            ) {
                ShieldLauncher.launch(
                    this, pkg,
                    "Daily reels limit (${policy.reelsDailyLimit}) " +
                        "is used up. It resets tomorrow.",
                )
                return
            }
            if (policy.blockShortVideo || study) {
                // Shorts/Reels surface on the scroll event itself
                // shields at once (Nur device: YouTube Shorts
                // scroll never shielded — this handler used to
                // return before any surface check).
                val surface = ShortVideoRegistry.match(
                    pkg,
                    event.className?.toString(),
                    event.contentDescription?.toString(),
                )
                val feedHit = surface == null &&
                    FeedScrollGuard.recordScroll(
                        pkg, System.currentTimeMillis(),
                        strict = study,
                    )
                if (surface != null || feedHit) {
                    val capped = surface != null &&
                        policy.reelsDailyLimit > 0 &&
                        ReelScrollCounter.totalToday(this, policy) >=
                        policy.reelsDailyLimit
                    val decision =
                        ScrollPlanState.onEvent(this, policy, pkg, true)
                    if (capped ||
                        decision == ScrollPlanState.Decision.SHIELD
                    ) {
                        ShieldLauncher.launch(
                            this, pkg,
                            surface?.let {
                                "$it is blocked by your contract."
                            } ?: FeedScrollGuard.reasonFor(pkg),
                        )
                    }
                }
            }
            return
        }

        // View-id short-video detection: node view-ids only
        // (never text), feed apps only, throttled. Catches
        // Reels/Shorts players whose event class is generic.
        if (!customLock && lockedWindow == null &&
            (policy.blockShortVideo || study) &&
            pkg in FeedScrollGuard.feedPackages
        ) {
            val viewSurface = viewIdSurface(pkg)
            if (viewSurface != null) {
                val capped = policy.reelsDailyLimit > 0 &&
                    ReelScrollCounter.totalToday(this, policy) >=
                    policy.reelsDailyLimit
                if (capped || study ||
                    ScrollPlanState.onEvent(this, policy, pkg, false) ==
                    ScrollPlanState.Decision.SHIELD
                ) {
                    ShieldLauncher.launch(
                        this, pkg,
                        if (capped) {
                            "Daily reels limit " +
                                "(${policy.reelsDailyLimit}) is used " +
                                "up. It resets tomorrow."
                        } else {
                            "$viewSurface is blocked by your contract."
                        },
                    )
                    return
                }
            }
        }

        // Website/domain blocking: address-bar text only.
        if (!customLock && lockedWindow == null &&
            policy.blockedWebsites.isNotEmpty() &&
            pkg in WebsiteBlock.browserPackages
        ) {
            val hit = WebsiteBlock.match(
                policy.blockedWebsites, browserHostPath(event),
            )
            if (hit != null) {
                MindfulOverlay.hide()
                ShieldLauncher.launch(
                    this, pkg,
                    "$hit is blocked by your contract.",
                )
                return
            }
        }

        val locked = lockedWindow
        val reason: String = when {
            customLock ->
                "Custom lock is active. Only emergency calls are " +
                    "available until it ends."
            locked != null && locked.kind == "night" ->
                "Night lock until 3:00 AM."
            locked != null && locked.kind == "custom_lock" ->
                "My lock time is active. Only emergency calls " +
                    "are available until it ends."
            locked != null ->
                "${locked.label.ifBlank { "Locked window" }} is active. " +
                    "Only emergency and whitelisted apps are available."
            pkg in policy.blockedPackages && policy.inBlockWindow(this) != null &&
                !study &&
                !DelayState.sessionActive(this, policy, pkg) &&
                // Legacy entry-allowed feed apps stay entry-allowed
                // only under a hard block (delay 0). A signed delay
                // plan puts the breathing shield on entry too; the
                // scroll guard still blocks scrolling inside.
                !(policy.delaySeconds == 0 && policy.blockShortVideo &&
                    pkg in FeedScrollGuard.feedPackages) ->
                "This app is inside a locked block window."
            !study && policy.socialDailyLimitMinutes > 0 &&
                pkg in policy.blockedPackages &&
                socialMinutesToday(policy) >=
                policy.socialDailyLimitMinutes ->
                "Social time for today " +
                    "(${policy.socialDailyLimitMinutes} min across " +
                    "blocked social apps) is used up. " +
                    "It resets tomorrow."
            !study && pkg in policy.gamingPackages &&
                !GamingGrace.active(this, policy) &&
                gamingCaps(policy, pkg).exceeded -> {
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
            policy.blockShortVideo || study -> {
                val surface = ShortVideoRegistry.match(
                    pkg,
                    event.className?.toString(),
                    event.contentDescription?.toString(),
                ) ?: return
                val capped = policy.reelsDailyLimit > 0 &&
                    ReelScrollCounter.totalToday(this, policy) >=
                    policy.reelsDailyLimit
                if (!capped && !study && ScrollPlanState.onEvent(
                        this, policy, pkg, false,
                    ) == ScrollPlanState.Decision.ALLOW
                ) return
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
        // Night try counting (Nur): each genuine return to an
        // app during the night lock is one try.
        if (locked?.kind == "night") {
            NightLockState.recordAttempt(this, policy)
        }
        // Heartbeat file write throttled (OS-16): at most every 5 min.
        if (now - lastHeartbeatAtMs > 300_000L) {
            lastHeartbeatAtMs = now
            TamperQueue.touchHeartbeat(this)
        }
        ShieldLauncher.launch(this, pkg, reason)
    }

    /**
     * Short-video surface from node view-ids, or null. Scans at
     * most twice a second, caps visited nodes, reads ids only.
     */
    private fun viewIdSurface(pkg: String): String? {
        val now = System.currentTimeMillis()
        if (now - lastViewIdCheckAtMs < 500L) return null
        lastViewIdCheckAtMs = now
        val root = rootInActiveWindow ?: return null
        try {
            return findViewIdSurface(root, pkg, intArrayOf(0))
        } finally {
            root.recycle()
        }
    }

    private fun findViewIdSurface(
        node: AccessibilityNodeInfo,
        pkg: String,
        visited: IntArray,
    ): String? {
        if (++visited[0] > 300) return null
        ShortVideoViewIds.match(pkg, node.viewIdResourceName)
            ?.let { return it }
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            try {
                findViewIdSurface(child, pkg, visited)
                    ?.let { return it }
            } finally {
                child.recycle()
            }
        }
        return null
    }

    /**
     * Current browser host/path from the address bar only:
     * event text/description first, then the URL-bar node
     * (view id containing url/omnibox/address). Page body is
     * never read. Node search throttled to twice a second.
     */
    private fun browserHostPath(event: AccessibilityEvent): String? {
        for (candidate in listOf(
            event.text.firstOrNull()?.toString(),
            event.contentDescription?.toString(),
        )) {
            WebsiteBlock.hostPathFromText(candidate)?.let { return it }
        }
        val now = System.currentTimeMillis()
        if (now - lastUrlCheckAtMs < 500L) return null
        lastUrlCheckAtMs = now
        val root = rootInActiveWindow ?: return null
        try {
            return findUrlBarText(root)?.let {
                WebsiteBlock.hostPathFromText(it)
            }
        } finally {
            root.recycle()
        }
    }

    private fun findUrlBarText(node: AccessibilityNodeInfo): String? {
        val id = node.viewIdResourceName?.lowercase().orEmpty()
        if (id.contains("url") || id.contains("omnibox") ||
            id.contains("address")
        ) {
            val text = node.text?.toString()
            if (!text.isNullOrBlank()) return text
        }
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            try {
                findUrlBarText(child)?.let { return it }
            } finally {
                child.recycle()
            }
        }
        return null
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
