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
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Calm, low-dopamine block screen. Plain Android views, no Compose.
 * Actions: return home, or emergency call (dialer always whitelisted).
 * No countdown games, no "unlock early".
 *
 * OS-09: attempts lock-task (screen pinning) while shown — without
 * device-owner provisioning Android may show the pinning prompt or
 * refuse, so failure is graceful and the shield still stands.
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

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#F7F7F5"))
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
        root.addView(Button(this).apply {
            text = "Return"
            textSize = 16f
            setOnClickListener { goHome() }
        })
        setContentView(root)
        watchForLockEnd(policy?.customLockActive(this) == true)
    }

    /** The shield never outlives its lock (Nur audit): every
     *  2 seconds re-check, and leave by itself when the contract
     *  expired, a key cancelled this session, or the custom lock
     *  ended with no locked window behind it. Emergency and
     *  Return stay available the whole time regardless. */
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
