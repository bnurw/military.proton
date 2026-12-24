package com.military.proton

import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.InputType
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject

/**
 * In-game cap grace (Nur): when the gaming cap is hit while the
 * user is INSIDE a game, do not kick at once in the early phase.
 * A small box asks how many more minutes to end the game
 * (typed, capped by phase). Hard days 1-30: up to 15 min.
 * Medium 31-60: up to 5 min. Normal 61-90: no extra, direct
 * block. Once per contract day. Entering a game after the cap
 * is already used up never gets the offer.
 */
object GamingGrace {
    private const val BLOB = "gaming_grace"

    fun maxExtraMinutes(contractDay: Int): Int = when {
        contractDay in 1..30 -> 15
        contractDay in 31..60 -> 5
        else -> 0
    }

    data class State(
        val contractId: String,
        val usedDay: Int,
        val graceUntilEpochMs: Long,
        val offeredDay: Int,
    )

    private fun load(context: Context, contractId: String): State {
        val raw = PolicyStore.loadBlob(context, BLOB)
        if (!raw.isNullOrBlank()) {
            try {
                val r = JSONObject(raw)
                if (r.optString("contractId") == contractId) {
                    return State(
                        contractId,
                        r.optInt("usedDay", -1),
                        r.optLong("graceUntilEpochMs", 0L),
                        r.optInt("offeredDay", -1),
                    )
                }
            } catch (_: Exception) {
            }
        }
        return State(contractId, -1, 0L, -1)
    }

    private fun save(context: Context, s: State) {
        PolicyStore.saveBlob(
            context, BLOB,
            JSONObject()
                .put("contractId", s.contractId)
                .put("usedDay", s.usedDay)
                .put("graceUntilEpochMs", s.graceUntilEpochMs)
                .put("offeredDay", s.offeredDay)
                .toString(),
        )
    }

    fun contractDay(context: Context, policy: Policy): Int {
        val now = policy.effectiveNowMs(context) ?: return 0
        return contractDayAt(
            policy.contractStartEpochMs, policy.timezoneId, now,
        )
    }

    fun active(context: Context, policy: Policy): Boolean {
        val now = policy.effectiveNowMs(context) ?: return false
        return load(context, policy.contractId).graceUntilEpochMs > now
    }

    /** Offer allowed: phase allows extra, not used/offered today. */
    fun canOffer(context: Context, policy: Policy): Boolean {
        val day = contractDay(context, policy)
        if (maxExtraMinutes(day) <= 0) return false
        val s = load(context, policy.contractId)
        return s.usedDay != day && s.offeredDay != day
    }

    private var showing = false

    /**
     * Show the small ask box over the game. [onDecline] shields.
     * Without overlay permission there is no box: decline path.
     */
    fun showAsk(
        context: Context,
        policy: Policy,
        pkg: String,
        onDecline: () -> Unit,
    ) {
        val app = context.applicationContext
        if (showing || !Settings.canDrawOverlays(app)) {
            onDecline()
            return
        }
        val day = contractDay(app, policy)
        val max = maxExtraMinutes(day)
        if (max <= 0) {
            onDecline()
            return
        }
        val s = load(app, policy.contractId)
        save(app, s.copy(offeredDay = day))
        showing = true
        val density = app.resources.displayMetrics.density
        fun dp(v: Int) = (v * density).toInt()
        val box = LinearLayout(app).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(14), dp(16), dp(14))
            background = GradientDrawable().apply {
                cornerRadius = dp(16).toFloat()
                setColor(Color.WHITE)
                setStroke(dp(1), Color.BLACK)
            }
        }
        box.addView(TextView(app).apply {
            text = "Gaming time is up. How many more minutes " +
                "to end your game? (max $max)"
            setTextColor(Color.BLACK)
            textSize = 15f
        })
        val input = EditText(app).apply {
            hint = if (max >= 10) "10" else "5"
            inputType = InputType.TYPE_CLASS_NUMBER
            setTextColor(Color.BLACK)
        }
        box.addView(input)
        val row = LinearLayout(app).apply {
            orientation = LinearLayout.HORIZONTAL
        }
        val wm = app.getSystemService(Context.WINDOW_SERVICE)
            as WindowManager
        fun close() {
            showing = false
            try {
                wm.removeView(box)
            } catch (_: Exception) {
            }
        }
        fun grant(minutes: Int) {
            val mins = minutes.coerceIn(1, max)
            val now = policy.effectiveNowMs(app)
            if (now == null) {
                close()
                onDecline()
                return
            }
            val cur = load(app, policy.contractId)
            save(
                app,
                cur.copy(
                    usedDay = day,
                    graceUntilEpochMs = now + mins * 60_000L,
                ),
            )
            close()
            // Re-lock at grace end even if no event fires.
            Handler(Looper.getMainLooper()).postDelayed({
                val p = PolicyStore.load(app) ?: return@postDelayed
                if (p.signed && !p.isExpired(app) &&
                    !active(app, p) && !p.keyUnlockActive(app)
                ) {
                    ShieldLauncher.launch(
                        app, pkg,
                        "Gaming limit is used up. " +
                            "Gaming unlocks tomorrow.",
                    )
                }
            }, mins * 60_000L)
        }
        if (max >= 5) {
            row.addView(Button(app).apply {
                text = "5 min"
                setOnClickListener { grant(5) }
            })
        }
        if (max >= 10) {
            row.addView(Button(app).apply {
                text = "10 min"
                setOnClickListener { grant(10) }
            })
        }
        row.addView(Button(app).apply {
            text = "Use typed"
            setOnClickListener {
                val typed = input.text.toString().toIntOrNull()
                if (typed == null || typed <= 0) {
                    input.error = "Type minutes, max $max"
                } else {
                    grant(typed)
                }
            }
        })
        row.addView(Button(app).apply {
            text = "No"
            setOnClickListener {
                close()
                onDecline()
            }
        })
        box.addView(row)
        val params = WindowManager.LayoutParams(
            dp(300),
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            y = dp(48)
        }
        try {
            wm.addView(box, params)
        } catch (_: Exception) {
            showing = false
            onDecline()
        }
    }
}
