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
        // Emergency key (Nur): 3 keys for the 90 days.
        // Emergency calls above are always free, never a key.
        if (policy != null && policy.signed && !policy.synthetic) {
            val left = EmergencyKeys.mergedState(this, policy).keysLeft
            root.addView(
                text(
                    if (left > 0) {
                        "You have $left " +
                            if (left == 1) "key left." else "keys left."
                    } else {
                        "No keys left."
                    },
                    15f, "#5C5C58",
                )
            )
            if (left > 0) {
                root.addView(Button(this).apply {
                    text = "Use a key ($left left)"
                    textSize = 16f
                    setOnClickListener { showKeyConfirmType() }
                })
            }
        }
        root.addView(Button(this).apply {
            text = "Return"
            textSize = 16f
            setOnClickListener { goHome() }
        })
        setContentView(root)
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
                "This unlocks only this lock, for up to " +
                    "${EmergencyKeys.UNLOCK_MINUTES} minutes. " +
                    "The next lock is normal. Emergency calls " +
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
        val input = EditText(this).apply {
            hint = "Type KEY"
            textSize = 20f
            gravity = Gravity.CENTER
            inputType = InputType.TYPE_CLASS_TEXT or
                InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS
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
                if (input.text.toString().trim().uppercase() == "KEY") {
                    showKeyConfirmHold()
                } else {
                    error.text = "Type KEY exactly to continue."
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
                    "No keys left, or time could not " +
                        "be trusted. The lock stays. Emergency " +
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
     *  blocked app / gaming cap, so the 30-minute cap applies). */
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
