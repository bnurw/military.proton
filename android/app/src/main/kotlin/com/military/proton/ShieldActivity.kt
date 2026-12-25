package com.military.proton

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.app.KeyguardManager
import android.os.Build
import android.view.WindowManager
import android.view.Gravity
import android.text.InputType
import android.view.MotionEvent
import android.widget.Button
import android.widget.EditText
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Calm, low-dopamine block screen. Plain Android views, no Compose.
 * Actions: return home, or emergency call (dialer always whitelisted).
 * No countdown games, no "unlock early".
 *
 * OS-09: attempts lock-task (screen pinning) ONLY for a real
 * lock window (prayer/deep/my/night) or custom lock. A
 * short-video / blocked-app shield never pins (Nur): pinning
 * there locked the whole phone and the notification drawer
 * could not be pulled. Without device-owner provisioning
 * Android may show the pinning prompt or refuse, so failure
 * is graceful and the shield still stands.
 * Split-screen/PiP entry exits to Home rather than leaving the
 * blocked app visible beside/over the shield.
 */
class ShieldActivity : Activity() {

    /** True once the key confirm flow starts: the pin prompt must
     *  not interrupt a deliberate double confirm. */
    private var keyFlowStarted: Boolean = false


    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Emergency access must survive screen-off (Nur): show over
        // the keyguard, wake the screen, keep it on while shielded,
        // and ask Android to dismiss a non-secure keyguard.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        }
        @Suppress("DEPRECATION")
        window.addFlags(
            WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD,
        )
        try {
            val km = getSystemService(Context.KEYGUARD_SERVICE)
                as KeyguardManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                km.isKeyguardLocked && !km.isKeyguardSecure
            ) {
                km.requestDismissKeyguard(this, null)
            }
        } catch (_: Exception) {
        }
        val policy = PolicyStore.load(this)
        val blockedPkg = intent.getStringExtra(EXTRA_BLOCKED_PACKAGE).orEmpty()
        val reason = intent.getStringExtra(EXTRA_REASON).orEmpty()

        // Pastel multi-colour (Nur): one calm tint per contract
        // day, dark text on top. Colour never carries meaning.
        val pastel = listOf(
            "#E8F0E9", "#E9EEF7", "#F7EFE3", "#F3E9F7", "#E6F2F2",
        )
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(
                Color.parseColor(
                    pastel[((policy?.contractDay ?: 1) - 1)
                        .coerceAtLeast(0) % pastel.size],
                ),
            )
            setPadding(64, 64, 64, 64)
        }
        fun text(value: String, size: Float, color: String, bold: Boolean = false) =
            TextView(this).apply {
                text = value
                textSize = size
                setTextColor(Color.parseColor(color))
                gravity = Gravity.CENTER
                if (bold) setTypeface(typeface, android.graphics.Typeface.BOLD)
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { bottomMargin = 24 }
            }

        val day = policy?.contractDay ?: 0
        root.addView(text("MILITARY PROTON", 13f, "#5C5C58", bold = true))
        root.addView(
            text(
                if (day in 1..90) "Day $day of 90" else "Your contract is active",
                30f, "#111111", bold = true,
            )
        )
        // Period label, never a prayer/anchor name (Nur).
        val customLock = policy?.customLockActive(this) == true
        root.addView(
            text(
                if (customLock) "Custom lock"
                else "${dayPartLabel(policy)} lock",
                16f, "#5C5C58",
            )
        )
        if (customLock && policy != null) {
            val countdown = text("", 34f, "#111111", bold = true)
            root.addView(countdown)
            val handler = Handler(Looper.getMainLooper())
            val tick = object : Runnable {
                override fun run() {
                    val remaining = policy.customLockRemainingMs(
                        this@ShieldActivity,
                    )
                    if (remaining <= 0L) {
                        countdown.text = "Lock ended"
                        return
                    }
                    val totalSeconds = remaining / 1000
                    countdown.text = String.format(
                        "%02d:%02d:%02d",
                        totalSeconds / 3600,
                        (totalSeconds % 3600) / 60,
                        totalSeconds % 60,
                    )
                    handler.postDelayed(this, 1000L)
                }
            }
            handler.post(tick)
        }
        root.addView(
            text(
                when {
                    reason.isNotBlank() -> reason
                    blockedPkg.isNotBlank() -> "This app is inside a locked block window."
                    else -> "This is inside a locked block window."
                },
                16f, "#5C5C58",
            )
        )
        // Usage line (idea adapted from Nudge; original code):
        // honest minutes for this app today, only when usage
        // access actually knows. Unknown shows nothing.
        if (policy != null && blockedPkg.isNotBlank() &&
            UsageStatsHelper.hasUsageAccess(this)
        ) {
            val used = UsageStatsHelper.foregroundMinutesToday(
                this, policy, setOf(blockedPkg),
            )
            val label = try {
                packageManager.getApplicationLabel(
                    packageManager.getApplicationInfo(blockedPkg, 0),
                ).toString()
            } catch (_: Exception) {
                "This app"
            }
            val usedText = if (used < 60) {
                "$used min"
            } else {
                "${used / 60}h ${used % 60}m"
            }
            root.addView(text("$label: used $usedText today", 15f, "#5C5C58"))
        }
        // Breathing pause (original): calm circle, in 4s out 4s.
        val breath = text("Breathe in…", 18f, "#111111", bold = true)
        breath.gravity = android.view.Gravity.CENTER
        root.addView(breath)
        val breathHandler = Handler(Looper.getMainLooper())
        var breathIn = true
        val breathTick = object : Runnable {
            override fun run() {
                breathIn = !breathIn
                breath.text = if (breathIn) "Breathe in…" else "Breathe out…"
                breath.animate().scaleX(if (breathIn) 1.25f else 1f)
                    .scaleY(if (breathIn) 1.25f else 1f)
                    .setDuration(3800L).start()
                breathHandler.postDelayed(this, 4000L)
            }
        }
        breathHandler.post(breathTick)
        // Emergency contacts first, then dialer (always whitelisted).
        policy?.emergencyContacts?.forEach { contact ->
            root.addView(Button(this).apply {
                text = "Emergency call: ${contact.phone}"
                textSize = 16f
                setOnClickListener { openDialer(contact.phone) }
            })
        }
        root.addView(Button(this).apply {
            text = "Emergency call"
            textSize = 16f
            setOnClickListener { openDialer(null) }
        })
        // Repeated night tries: one short opening, no key spent.
        // No duration is promised on screen.
        if (policy != null && NightLockState.graceOffered(this, policy)) {
            root.addView(Button(this).apply {
                text = "Open for a few minutes"
                textSize = 16f
                setOnClickListener {
                    val current = PolicyStore.load(this@ShieldActivity)
                    val until = if (current == null) 0L else {
                        NightLockState.startGrace(
                            this@ShieldActivity, current, blockedPkg,
                        )
                    }
                    if (until > 0L) {
                        try {
                            stopLockTask()
                        } catch (_: Exception) {
                        }
                        finish()
                    } else {
                        recreate()
                    }
                }
            })
        }
        // Delay-to-open (signed plan only): breathing countdown,
        // then press-and-hold Open anyway for one short session.
        // Locked/prayer/custom/night windows and used-up caps
        // never reach here (DelayPlan.eligible).
        if (policy != null && delayEligibleNow(policy, blockedPkg)) {
            addDelaySection(root, policy, blockedPkg)
        }
        // Redirect bubbles: go somewhere good instead. Hidden
        // during custom/my lock time, where only the emergency
        // path opens.
        if (policy != null) {
            addRedirectBubbles(root, policy)
        }
        // Emergency key (Nur): 3 keys for the 90 days.
        // Emergency calls above are always free, never a key.
        // Prayer/anchor lock: no key button at all — the plain
        // line instead. Native consume refuses it too.
        if (policy != null && policy.signed && !policy.synthetic) {
            val prayerLock = !emergencyKeyAllowedForWindowKind(
                policy.activeLockedWindow(this)?.kind,
            )
            if (prayerLock) {
                root.addView(
                    text(
                        "It's prayer time. " +
                            "You cannot open this lock.",
                        17f, "#111111", bold = true,
                    )
                )
            } else {
                val keyState =
                    EmergencyKeys.mergedState(this, policy)
                val left = keyState.keysLeft
                val nextAvailable =
                    keyState.nextKeyAvailableEpochMs
                val nowMs = policy.effectiveNowMs(this) ?: 0L
                val coolingDown =
                    left > 0 && nextAvailable > nowMs
                root.addView(
                    text(
                        when {
                            left <= 0 -> "No keys left."
                            coolingDown ->
                                "You have $left " +
                                    (if (left == 1) {
                                        "key left. "
                                    } else {
                                        "keys left. "
                                    }) +
                                    "One key per week. " +
                                    "Next key available " +
                                    formatKeyDate(
                                        policy.timezoneId,
                                        nextAvailable,
                                    ) + "."
                            else ->
                                "You have $left " +
                                    if (left == 1) {
                                        "key left."
                                    } else {
                                        "keys left."
                                    }
                        },
                        15f, "#5C5C58",
                    )
                )
                if (left > 0 && !coolingDown) {
                    root.addView(Button(this).apply {
                        text = "Use a key ($left left)"
                        textSize = 16f
                        setOnClickListener { showKeyConfirmType() }
                    })
                }
            }
        }
        // Walked away (idea adapted from Nudge; original code):
        // the deliberate choice not to open, counted per day.
        root.addView(Button(this).apply {
            text = "Walk away"
            textSize = 17f
            setOnClickListener {
                DelayState.recordWalkedAway(
                    this@ShieldActivity, PolicyStore.load(this@ShieldActivity),
                )
                goHome()
            }
        })
        setContentView(root)
        watchForLockEnd(policy?.customLockActive(this) == true)
    }

    /** The shield never outlives its lock (Nur audit): every
     *  2 seconds re-check, and leave by itself when the contract
     *  expired, a key cancelled this session, or the custom lock
     *  ended with no locked window behind it. Emergency and
     *  Walk away stay available the whole time regardless. */
    private fun watchForLockEnd(wasCustomLock: Boolean) {
        val handler = Handler(Looper.getMainLooper())
        val tick = object : Runnable {
            override fun run() {
                if (isFinishing || isDestroyed) return
                val current = PolicyStore.load(this@ShieldActivity)
                val done = current == null || !current.signed ||
                    current.isExpired(this@ShieldActivity) ||
                    current.keyUnlockActive(this@ShieldActivity) ||
                    current.nightGraceActive(this@ShieldActivity) ||
                    // Night lock ended (3:00 AM) with nothing
                    // behind it: shield leaves by itself.
                    (!current.nightLockActive(this@ShieldActivity) &&
                        !current.customLockActive(this@ShieldActivity) &&
                        current.activeLockedWindow(
                            this@ShieldActivity,
                        ) == null &&
                        intent.getStringExtra(EXTRA_REASON)
                            ?.startsWith("Night lock") == true) ||
                    (wasCustomLock &&
                        !current.customLockActive(this@ShieldActivity) &&
                        current.activeLockedWindow(
                            this@ShieldActivity,
                        ) == null) ||
                    // My lock time / deep-work window ended with
                    // nothing behind it: leave by itself.
                    (!current.customLockActive(this@ShieldActivity) &&
                        current.activeLockedWindow(
                            this@ShieldActivity,
                        ) == null &&
                        intent.getStringExtra(EXTRA_REASON)
                            ?.contains("is active") == true)
                if (done) {
                    try {
                        stopLockTask()
                    } catch (_: Exception) {
                    }
                    finish()
                    return
                }
                handler.postDelayed(this, 2_000L)
            }
        }
        handler.postDelayed(tick, 2_000L)
    }

    private fun keyRoot(): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        setBackgroundColor(Color.WHITE)
        setPadding(64, 64, 64, 64)
    }

    private fun keyText(
        value: String,
        size: Float,
        bold: Boolean = false,
    ): TextView = TextView(this).apply {
        text = value
        textSize = size
        setTextColor(Color.BLACK)
        gravity = Gravity.CENTER
        if (bold) setTypeface(typeface, android.graphics.Typeface.BOLD)
        layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ).apply { bottomMargin = 24 }
    }

    /** Confirm 1 of 2: type KEY. An accidental tap gets nowhere. */
    private fun showKeyConfirmType() {
        keyFlowStarted = true
        val policy = PolicyStore.load(this) ?: return
        val left = EmergencyKeys.mergedState(this, policy).keysLeft
        val root = keyRoot()
        root.addView(keyText("Use one key?", 26f, bold = true))
        root.addView(
            keyText(
                "This cancels only this lock. It stays open " +
                    "until this lock would have ended. The " +
                    "next lock is normal. Emergency calls " +
                    "never need a key.",
                16f,
            )
        )
        root.addView(
            keyText(
                "After this, ${left - 1} " +
                    (if (left - 1 == 1) "key" else "keys") +
                    " left for the 90 days.",
                16f,
            )
        )
        // Unlock task (contract): math / sentence / type KEY.
        val task = policy.unlockTask
        val keysUsed = EmergencyKeys.mergedState(this, policy).keysUsed
        val seed = (System.currentTimeMillis() / 1000).toInt()
        val level = keysUsed.coerceIn(0, 2)
        val ma = 12 + kotlin.math.abs(seed) % (20 + level * 30)
        val mb = 3 + kotlin.math.abs(seed) / 7 % (6 + level * 6)
        val mc = 5 + kotlin.math.abs(seed) / 13 % 40
        val mathAnswer = ma * mb + mc
        val sentence =
            "I am breaking my own lock and I accept the cost"
        if (task == "math") {
            root.addView(keyText("$ma x $mb + $mc = ?", 24f, bold = true))
        } else if (task == "sentence") {
            root.addView(
                keyText("Type this exactly:\n$sentence", 16f),
            )
        }
        val input = EditText(this).apply {
            hint = when (task) {
                "math" -> "Your answer"
                "sentence" -> "Type the sentence"
                else -> "Type KEY"
            }
            textSize = 20f
            gravity = Gravity.CENTER
            inputType = when (task) {
                "math" -> InputType.TYPE_CLASS_NUMBER
                "sentence" -> InputType.TYPE_CLASS_TEXT
                else -> InputType.TYPE_CLASS_TEXT or
                    InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { bottomMargin = 24 }
        }
        root.addView(input)
        val error = keyText("", 15f)
        root.addView(error)
        root.addView(Button(this).apply {
            text = "Continue"
            textSize = 16f
            setOnClickListener {
                val typed = input.text.toString().trim()
                val passed = when (task) {
                    "math" -> typed.toIntOrNull() == mathAnswer
                    "sentence" -> typed == sentence
                    else -> typed.uppercase() == "KEY"
                }
                if (passed) {
                    showKeyConfirmHold()
                } else {
                    error.text = when (task) {
                        "math" -> "Wrong answer. Solve it to continue."
                        "sentence" ->
                            "Type the sentence exactly to continue."
                        else -> "Type KEY exactly to continue."
                    }
                }
            }
        })
        root.addView(Button(this).apply {
            text = "Keep the lock"
            textSize = 16f
            setOnClickListener { recreate() }
        })
        setContentView(root)
    }

    /** Confirm 2 of 2: press and hold 3 seconds. Releasing
     *  early cancels; nothing is spent until the hold completes. */
    private fun showKeyConfirmHold() {
        val root = keyRoot()
        root.addView(keyText("Are you sure?", 26f, bold = true))
        root.addView(
            keyText(
                "Press and hold the button for 3 seconds to " +
                    "spend one key. Let go to cancel.",
                16f,
            )
        )
        val hold = Button(this).apply {
            text = "Press and hold to use one key"
            textSize = 16f
        }
        val handler = Handler(Looper.getMainLooper())
        var holdStartMs = 0L
        val tick = object : Runnable {
            override fun run() {
                val held = System.currentTimeMillis() - holdStartMs
                if (held >= 3_000L) {
                    spendKey()
                    return
                }
                hold.text = "Keep holding... ${3 - held / 1000}"
                handler.postDelayed(this, 200L)
            }
        }
        hold.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    holdStartMs = System.currentTimeMillis()
                    handler.post(tick)
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    handler.removeCallbacks(tick)
                    hold.text = "Press and hold to use one key"
                    true
                }
                else -> false
            }
        }
        root.addView(hold)
        root.addView(Button(this).apply {
            text = "Keep the lock"
            textSize = 16f
            setOnClickListener { recreate() }
        })
        setContentView(root)
    }

    /** Spend the key natively, then leave the shield. Refusal
     *  (no key left / untrusted time) keeps the lock. */
    private fun spendKey() {
        val policy = PolicyStore.load(this)
        val state = if (policy == null) null else EmergencyKeys.consume(
            this, policy, currentLockEndEpochMs(policy),
        )
        if (state == null) {
            val root = keyRoot()
            root.addView(keyText("No key was used", 24f, bold = true))
            root.addView(
                keyText(
                    "No keys left, one key per week, it is " +
                        "prayer time, or time could not be " +
                        "trusted. The lock stays. Emergency " +
                        "calls are still free.",
                    16f,
                )
            )
            root.addView(Button(this).apply {
                text = "Back to lock screen"
                textSize = 16f
                setOnClickListener { recreate() }
            })
            setContentView(root)
            return
        }
        try {
            stopLockTask()
        } catch (_: Exception) {
            // Was not in lock task.
        }
        finish()
    }

    /** When the current lock would end anyway (0 = unknown:
     *  blocked app / gaming cap, so native uses the end of
     *  the contract day). Prayer windows never reach here:
     *  consume refuses them before any spend. */
    private fun currentLockEndEpochMs(policy: Policy): Long {
        if (policy.customLockActive(this)) {
            return policy.customLockEndEpochMs
        }
        val window = policy.activeLockedWindow(this) ?: return 0L
        val nowMs = policy.effectiveNowMs(this) ?: return 0L
        var end = dayStartEpochMs(policy.timezoneId, nowMs) +
            window.endMinute * 60_000L
        if (end <= nowMs) end += 86_400_000L
        return end
    }

    override fun onResume() {
        super.onResume()
        maybePinOnce()
    }

    /**
     * Screen pinning, stable (Nur): keep the blue OK/Cancel page —
     * it makes the lock stronger — but show it ONCE per lock
     * session, never on every resume, and never again after the
     * user cancels it in that session. The attempt is delayed so
     * the emergency buttons are already visible first, and it only
     * fires while the keyguard is unlocked.
     */
    private fun maybePinOnce() {
        if (keyFlowStarted) return
        val policy = PolicyStore.load(this) ?: return
        // Short-video / blocked-app / gaming / website shield
        // outside a lock window: never pin, drawer stays
        // pullable, Walk away / Back go Home (Nur). Release
        // any stale pin from an earlier lock shield too.
        if (!policy.customLockActive(this) &&
            policy.activeLockedWindow(this) == null
        ) {
            try {
                stopLockTask()
            } catch (_: Exception) {
            }
            return
        }
        val sessionKey = pinSessionKey(policy)
        if (sessionKey == lastPinAttemptKey) return
        Handler(Looper.getMainLooper()).postDelayed({
            if (isFinishing || isDestroyed) return@postDelayed
            if (sessionKey == lastPinAttemptKey) return@postDelayed
            try {
                val km = getSystemService(Context.KEYGUARD_SERVICE)
                    as KeyguardManager
                if (km.isKeyguardLocked) return@postDelayed
                val am = getSystemService(Context.ACTIVITY_SERVICE)
                    as ActivityManager
                if (am.lockTaskModeState !=
                    ActivityManager.LOCK_TASK_MODE_NONE
                ) {
                    lastPinAttemptKey = sessionKey
                    return@postDelayed
                }
                // Mark BEFORE starting: accept or cancel, this
                // session never prompts again.
                lastPinAttemptKey = sessionKey
                startLockTask()
            } catch (_: Exception) {
                // Pinning refused: shield still stands via
                // accessibility re-shield.
            }
        }, 800L)
    }

    /** One key per lock episode; a new episode may prompt once. */
    private fun pinSessionKey(policy: Policy): String {
        if (policy.customLockActive(this)) {
            return "custom:${policy.customLockEndEpochMs}"
        }
        val window = policy.activeLockedWindow(this)
        if (window != null) {
            return "locked:${policy.contractDay}:" +
                "${window.startMinute}-${window.endMinute}"
        }
        val pkg = intent.getStringExtra(EXTRA_BLOCKED_PACKAGE).orEmpty()
        return "blocked:${policy.contractDay}:$pkg"
    }

    override fun onMultiWindowModeChanged(isInMultiWindowMode: Boolean) {
        super.onMultiWindowModeChanged(isInMultiWindowMode)
        if (isInMultiWindowMode) goHome()
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode)
        if (isInPictureInPictureMode) goHome()
    }

    override fun onBackPressed() {
        // Back must not reveal the blocked app underneath.
        goHome()
    }

    private fun openDialer(phone: String?) {
        try {
            stopLockTask()
        } catch (_: Exception) {
            // Was not in lock task.
        }
        startActivity(
            Intent(
                Intent.ACTION_DIAL,
                phone?.let { android.net.Uri.parse("tel:$it") },
            ).apply { flags = Intent.FLAG_ACTIVITY_NEW_TASK }
        )
        finish()
    }

    /** Plain date for next-key wording, e.g. "31 Dec 2026",
     *  in the contract timezone. */
    private fun formatKeyDate(timezoneId: String, epochMs: Long): String {
        val format = java.text.SimpleDateFormat(
            "d MMM yyyy", java.util.Locale.US,
        )
        format.timeZone = try {
            java.util.TimeZone.getTimeZone(timezoneId)
        } catch (_: Exception) {
            java.util.TimeZone.getDefault()
        }
        return format.format(java.util.Date(epochMs))
    }

    private fun dayPartLabel(policy: Policy?): String {
        val nowMs = policy?.effectiveNowMs(this)
            ?: System.currentTimeMillis()
        val calendar = contractCalendar(policy?.timezoneId ?: "", nowMs)
        val hour = calendar.get(java.util.Calendar.HOUR_OF_DAY)
        return when (hour) {
            in 5..11 -> "Morning"
            in 12..16 -> "Afternoon"
            in 17..20 -> "Evening"
            else -> "Night"
        }
    }

    /** Fresh delay eligibility from live policy state. */
    private fun delayEligibleNow(policy: Policy, pkg: String): Boolean {
        if (!policy.signed || policy.synthetic || pkg.isBlank()) {
            return false
        }
        val socialExceeded = policy.socialDailyLimitMinutes > 0 &&
            UsageStatsHelper.foregroundMinutesToday(
                this, policy, policy.blockedPackages,
            ) >= policy.socialDailyLimitMinutes
        val gamingExceeded = pkg in policy.gamingPackages &&
            UsageStatsHelper.gamingCaps(this, policy).exceeded
        return DelayPlan.eligible(
            delaySeconds = policy.delaySeconds,
            packageBlocked = pkg in policy.blockedPackages,
            customLockActive = policy.customLockActive(this),
            lockedWindowKind = policy.activeLockedWindow(this)?.kind,
            socialCapExceeded = socialExceeded,
            gamingCapExceeded = gamingExceeded,
        )
    }

    /** Countdown, then press-and-hold to open one short session. */
    private fun addDelaySection(
        root: LinearLayout,
        policy: Policy,
        pkg: String,
    ) {
        val total = policy.delaySeconds
        val countdown = TextView(this).apply {
            text = "$total"
            textSize = 44f
            setTextColor(Color.parseColor("#111111"))
            gravity = Gravity.CENTER
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }
        root.addView(countdown)
        root.addView(TextView(this).apply {
            text = "Breathe. Wait $total seconds. " +
                "Then you may open it for " +
                "${DelayPlan.SESSION_MINUTES} minutes."
            textSize = 15f
            setTextColor(Color.parseColor("#5C5C58"))
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { bottomMargin = 16 }
        })
        val open = Button(this).apply {
            text = "Open anyway ($total)"
            textSize = 16f
            isEnabled = false
        }
        root.addView(open)
        val handler = Handler(Looper.getMainLooper())
        val startedAt = System.currentTimeMillis()
        var ready = false
        val tick = object : Runnable {
            override fun run() {
                if (isFinishing || isDestroyed) return
                val left = total -
                    ((System.currentTimeMillis() - startedAt) / 1000).toInt()
                if (left > 0) {
                    countdown.text = "$left"
                    open.text = "Open anyway ($left)"
                    handler.postDelayed(this, 250L)
                } else {
                    ready = true
                    countdown.text = "0"
                    open.isEnabled = true
                    open.text = "Press and hold to open anyway"
                }
            }
        }
        handler.post(tick)
        var holdStartMs = 0L
        val holdTick = object : Runnable {
            override fun run() {
                val held = System.currentTimeMillis() - holdStartMs
                if (held >= 2_000L) {
                    openAfterDelay(pkg)
                    return
                }
                open.text = "Keep holding... ${2 - held / 1000}"
                handler.postDelayed(this, 200L)
            }
        }
        open.setOnTouchListener { _, event ->
            if (!ready) {
                false
            } else {
                when (event.action) {
                    MotionEvent.ACTION_DOWN -> {
                        holdStartMs = System.currentTimeMillis()
                        handler.post(holdTick)
                        true
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        handler.removeCallbacks(holdTick)
                        open.text = "Press and hold to open anyway"
                        true
                    }
                    else -> false
                }
            }
        }
    }

    /** Grant the short session, re-checking live rules first:
     *  a prayer/locked window that started during the countdown
     *  wins, and no session is granted into it. */
    private fun openAfterDelay(pkg: String) {
        val policy = PolicyStore.load(this)
        if (policy == null || !delayEligibleNow(policy, pkg)) {
            recreate()
            return
        }
        val until = DelayState.grantSession(this, policy, pkg)
        if (until <= 0L) {
            recreate()
            return
        }
        try {
            stopLockTask()
        } catch (_: Exception) {
        }
        val launch = packageManager.getLaunchIntentForPackage(pkg)
        if (launch != null) {
            launch.flags = Intent.FLAG_ACTIVITY_NEW_TASK
            startActivity(launch)
        }
        finish()
    }

    /**
     * Redirect bubbles (idea adapted from Nudge; original code):
     * always-allowed apps first, then known study/Quran/notes
     * apps on this phone when no locked window is active.
     * Blocked and gaming apps never appear. Tapping opens that
     * app; the blocked app stays blocked.
     */
    private fun addRedirectBubbles(root: LinearLayout, policy: Policy) {
        if (policy.customLockActive(this)) return
        val locked = policy.activeLockedWindow(this)
        if (locked?.kind == "custom_lock") return
        val studyPackages = listOf(
            "com.quran.labs.androidquran",
            "com.google.android.keep",
            "com.samsung.android.app.notes",
            "com.miui.notes",
            "com.coloros.note",
            "org.mozilla.firefox",
            "com.google.android.apps.books",
            "com.amazon.kindle",
        )
        val candidates = LinkedHashSet<String>()
        candidates.addAll(policy.whitelistPackages)
        if (locked == null) candidates.addAll(studyPackages)
        val bubbles = candidates.filter { pkg ->
            pkg != packageName &&
                pkg !in policy.blockedPackages &&
                pkg !in policy.gamingPackages &&
                packageManager.getLaunchIntentForPackage(pkg) != null
        }.take(6)
        if (bubbles.isEmpty()) return
        root.addView(TextView(this).apply {
            text = "Go here instead"
            textSize = 15f
            setTextColor(Color.parseColor("#5C5C58"))
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { topMargin = 16; bottomMargin = 8 }
        })
        val density = resources.displayMetrics.density
        fun dp(value: Int) = (value * density).toInt()
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        val bubbleColors = listOf(
            "#DCEBDD", "#DCE6F5", "#F5E8D3", "#EBDFF5", "#D3EEEE", "#F5DCDC",
        )
        bubbles.forEachIndexed { index, pkg ->
            val label = try {
                packageManager.getApplicationLabel(
                    packageManager.getApplicationInfo(pkg, 0),
                ).toString()
            } catch (_: Exception) {
                pkg
            }
            val bubble = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                setPadding(dp(8), dp(8), dp(8), dp(8))
                background = android.graphics.drawable.GradientDrawable()
                    .apply {
                        cornerRadius = dp(24).toFloat()
                        setColor(
                            Color.parseColor(
                                bubbleColors[index % bubbleColors.size],
                            ),
                        )
                    }
                layoutParams = LinearLayout.LayoutParams(
                    dp(84), LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { marginEnd = dp(10) }
                isClickable = true
                isFocusable = true
                contentDescription = "Open $label instead"
                setOnClickListener { openRedirect(pkg) }
            }
            bubble.addView(ImageView(this).apply {
                try {
                    setImageDrawable(packageManager.getApplicationIcon(pkg))
                } catch (_: Exception) {
                }
                layoutParams = LinearLayout.LayoutParams(dp(44), dp(44))
            })
            bubble.addView(TextView(this).apply {
                text = label
                textSize = 12f
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
                gravity = Gravity.CENTER
                setTextColor(Color.parseColor("#111111"))
            })
            row.addView(bubble)
        }
        root.addView(HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false
            addView(row)
        })
    }

    private fun openRedirect(pkg: String) {
        // Re-check: a custom lock that started meanwhile wins.
        val policy = PolicyStore.load(this)
        if (policy != null && policy.customLockActive(this)) {
            recreate()
            return
        }
        try {
            stopLockTask()
        } catch (_: Exception) {
        }
        val launch = packageManager.getLaunchIntentForPackage(pkg)
        if (launch != null) {
            launch.flags = Intent.FLAG_ACTIVITY_NEW_TASK
            startActivity(launch)
            finish()
        }
    }

    private fun goHome() {
        try {
            stopLockTask()
        } catch (_: Exception) {
            // Was not in lock task.
        }
        startActivity(
            Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
        )
        finish()
    }

    companion object {
        /** Session that already saw the pin prompt (accept/cancel). */
        private var lastPinAttemptKey: String? = null

        const val EXTRA_BLOCKED_PACKAGE = "blocked_package"
        const val EXTRA_REASON = "reason"
    }
}
