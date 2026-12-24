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
import android.widget.Button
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
        root.addView(Button(this).apply {
            text = "Return"
            textSize = 16f
            setOnClickListener { goHome() }
        })
        setContentView(root)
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
