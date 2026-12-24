package com.military.proton

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.WindowManager
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject

/**
 * Night-lock state (Nur): attempts tonight, the one short grace,
 * and its use history for the adaptive length. Encrypted blob,
 * native-only: the shield can offer/start it with no Flutter
 * engine, and nothing about it is shown in app UI or docs.
 *
 * Time authority is the same as every other window: policy
 * effectiveNowMs (server/local anchor + monotonic) judged in the
 * contract timezone. Wall clock is only a display/debounce aid
 * inside the overlay countdown, never an enforcement input.
 */
object NightLockState {
    private const val BLOB: String = "night_lock"

    data class State(
        val contractId: String,
        val sessionStartEpochMs: Long,
        val attempts: Int,
        val lastAttemptEpochMs: Long,
        val graceUntilEpochMs: Long,
        val graceUseEpochsMs: List<Long>,
    ) {
        fun graceUsedThisSession(nowMs: Long, timezoneId: String): Boolean =
            graceUseEpochsMs.any {
                it >= NightLock.sessionStartEpochMs(timezoneId, nowMs)
            }

        fun toJson(): String {
            val epochs = JSONArray()
            graceUseEpochsMs.forEach { epochs.put(it) }
            return JSONObject()
                .put("contractId", contractId)
                .put("sessionStartEpochMs", sessionStartEpochMs)
                .put("attempts", attempts)
                .put("lastAttemptEpochMs", lastAttemptEpochMs)
                .put("graceUntilEpochMs", graceUntilEpochMs)
                .put("graceUseEpochsMs", epochs)
                .toString()
        }
    }

    @Volatile private var cached: State? = null
    @Volatile private var cachedMtime: Long = -1L

    fun load(context: Context, contractId: String): State {
        val mtime = PolicyStore.blobLastModified(context, BLOB)
        val hit = cached
        if (hit != null && mtime == cachedMtime &&
            hit.contractId == contractId
        ) {
            return hit
        }
        val parsed = parse(PolicyStore.loadBlob(context, BLOB))
        if (parsed != null) {
            cached = parsed
            cachedMtime = mtime
        }
        return if (parsed != null && parsed.contractId == contractId) {
            parsed
        } else {
            State(contractId, 0L, 0, 0L, 0L, emptyList())
        }
    }

    fun parse(raw: String?): State? {
        if (raw.isNullOrBlank()) return null
        return try {
            val root = JSONObject(raw)
            val arr = root.optJSONArray("graceUseEpochsMs") ?: JSONArray()
            State(
                contractId = root.optString("contractId"),
                sessionStartEpochMs = root.optLong("sessionStartEpochMs", 0L),
                attempts = root.optInt("attempts", 0),
                lastAttemptEpochMs = root.optLong("lastAttemptEpochMs", 0L),
                graceUntilEpochMs = root.optLong("graceUntilEpochMs", 0L),
                graceUseEpochsMs = (0 until arr.length())
                    .map { arr.optLong(it, 0L) }
                    .filter { it > 0L }
                    .sorted()
                    .takeLast(30),
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun save(context: Context, state: State): Boolean {
        if (!PolicyStore.saveBlob(context, BLOB, state.toJson())) return false
        cached = state
        cachedMtime = PolicyStore.blobLastModified(context, BLOB)
        return true
    }

    /** Tonight's state, resetting attempts when the session
     *  (tonight's 12:30 AM) changes. History is kept. */
    fun tonight(context: Context, policy: Policy): State {
        val now = policy.effectiveNowMs(context)
            ?: return load(context, policy.contractId)
        val session = NightLock.sessionStartEpochMs(policy.timezoneId, now)
        val stored = load(context, policy.contractId)
        return if (stored.sessionStartEpochMs == session) {
            stored
        } else {
            stored.copy(
                sessionStartEpochMs = session,
                attempts = 0,
                lastAttemptEpochMs = 0L,
                graceUntilEpochMs = 0L,
            )
        }
    }

    /**
     * Count one try to enter during the night lock. Debounced so
     * one burst of events is one try; the user must genuinely
     * come back 3 times. Returns tonight's attempt count.
     */
    fun recordAttempt(context: Context, policy: Policy): Int {
        if (!policy.nightLockActive(context) ||
            policy.nightGraceActive(context) ||
            policy.keyUnlockActive(context) ||
            policy.customLockActive(context)
        ) {
            return tonight(context, policy).attempts
        }
        // Prayer/deep-work overlapping the night is not a night
        // try: those locks have their own rules, no grace.
        val locked = policy.activeLockedWindow(context)
        if (locked != null && locked.kind != "night") {
            return tonight(context, policy).attempts
        }
        val now = policy.effectiveNowMs(context)
            ?: return tonight(context, policy).attempts
        val state = tonight(context, policy)
        if (now - state.lastAttemptEpochMs <
            NightLock.ATTEMPT_DEBOUNCE_MS && state.attempts > 0
        ) {
            return state.attempts
        }
        val next = state.copy(
            attempts = state.attempts + 1,
            lastAttemptEpochMs = now,
        )
        save(context, next)
        return next.attempts
    }

    fun graceOffered(context: Context, policy: Policy): Boolean {
        if (!policy.nightLockActive(context) ||
            policy.customLockActive(context) ||
            policy.keyUnlockActive(context)
        ) {
            return false
        }
        val locked = policy.activeLockedWindow(context)
        if (locked != null && locked.kind != "night") return false
        val now = policy.effectiveNowMs(context) ?: return false
        val state = tonight(context, policy)
        return NightLock.graceOffered(
            state.attempts,
            state.graceUsedThisSession(now, policy.timezoneId),
        )
    }

    /**
     * Start tonight's one grace. Adaptive length from history;
     * never past 3:00 AM; refused during prayer/deep-work/custom
     * lock. Returns the grace end epoch, or 0 when refused.
     */
    fun startGrace(context: Context, policy: Policy, pkg: String): Long {
        if (!graceOffered(context, policy)) return 0L
        val now = policy.effectiveNowMs(context) ?: return 0L
        val state = tonight(context, policy)
        val until = NightLock.graceUntilEpochMs(
            policy.timezoneId, now, state.graceUseEpochsMs,
        )
        if (until <= now) return 0L
        val next = state.copy(
            graceUntilEpochMs = until,
            graceUseEpochsMs = (state.graceUseEpochsMs + now).takeLast(30),
        )
        if (!save(context, next)) return 0L
        NightGraceClock.show(context, policy, until, pkg)
        WindowAlarmScheduler.reschedule(context)
        return until
    }

    /** Grace live right now. Unknown time grants nothing, and a
     *  custom lock overrides a grace already running. */
    fun graceActive(context: Context, policy: Policy): Boolean {
        if (!policy.signed || policy.synthetic) return false
        if (policy.customLockActive(context)) return false
        val now = policy.effectiveNowMs(context) ?: return false
        return tonight(context, policy).graceUntilEpochMs > now
    }

    fun graceUntilEpochMs(context: Context, policy: Policy): Long =
        tonight(context, policy).graceUntilEpochMs
}

/**
 * The small round clock at the side of the screen while the
 * grace runs (Nur): black circle, white mm:ss, top side. Uses
 * the overlay permission the app already asks for; without it,
 * an ongoing countdown notification stands in. At zero it
 * removes itself and the night shield returns at once.
 */
object NightGraceClock {
    private const val CHANNEL_ID = "military_proton_grace"
    private const val NOTIF_ID = 9103
    private val handler = Handler(Looper.getMainLooper())
    private var view: TextView? = null
    private var tick: Runnable? = null

    fun show(context: Context, policy: Policy, untilEpochMs: Long, pkg: String) {
        val app = context.applicationContext
        dismiss(app)
        val now = policy.effectiveNowMs(app) ?: return
        val remainingMs = untilEpochMs - now
        if (remainingMs <= 0L) return
        // Display countdown runs on elapsed time from here; the
        // enforcement end stays the authoritative epoch above.
        val deadlineElapsed = android.os.SystemClock.elapsedRealtime() +
            remainingMs
        if (Settings.canDrawOverlays(app)) {
            showOverlay(app, deadlineElapsed, pkg)
        } else {
            showNotification(app, untilEpochMs)
            scheduleRelock(app, deadlineElapsed, pkg)
        }
    }

    private fun showOverlay(
        context: Context,
        deadlineElapsed: Long,
        pkg: String,
    ) {
        val density = context.resources.displayMetrics.density
        val size = (64 * density).toInt()
        val clock = TextView(context).apply {
            setTextColor(Color.WHITE)
            textSize = 15f
            gravity = Gravity.CENTER
            typeface = android.graphics.Typeface.MONOSPACE
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.BLACK)
                setStroke((2 * density).toInt(), Color.WHITE)
            }
        }
        val params = WindowManager.LayoutParams(
            size, size,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            x = (12 * density).toInt()
            y = (72 * density).toInt()
        }
        val wm = context.getSystemService(Context.WINDOW_SERVICE)
            as WindowManager
        try {
            wm.addView(clock, params)
            view = clock
        } catch (_: Exception) {
            showNotification(context, 0L)
            scheduleRelock(context, deadlineElapsed, pkg)
            return
        }
        val runnable = object : Runnable {
            override fun run() {
                val left = deadlineElapsed -
                    android.os.SystemClock.elapsedRealtime()
                if (left <= 0L) {
                    relock(context, pkg)
                    return
                }
                val seconds = (left + 999L) / 1000L
                clock.text = String.format(
                    "%d:%02d", seconds / 60, seconds % 60,
                )
                handler.postDelayed(this, 250L)
            }
        }
        tick = runnable
        handler.post(runnable)
    }

    private fun scheduleRelock(
        context: Context,
        deadlineElapsed: Long,
        pkg: String,
    ) {
        val runnable = object : Runnable {
            override fun run() {
                val left = deadlineElapsed -
                    android.os.SystemClock.elapsedRealtime()
                if (left <= 0L) {
                    relock(context, pkg)
                    return
                }
                handler.postDelayed(this, minOf(left, 1_000L))
            }
        }
        tick = runnable
        handler.post(runnable)
    }

    /** Grace over: clock away, night shield back at once (the
     *  exact alarm at grace end is the process-death backstop). */
    private fun relock(context: Context, pkg: String) {
        dismiss(context)
        val policy = PolicyStore.load(context) ?: return
        if (!policy.signed || policy.isExpired(context)) return
        if (!policy.nightLockActive(context) ||
            policy.nightGraceActive(context) ||
            policy.keyUnlockActive(context)
        ) {
            return
        }
        if (pkg.isNotBlank() && pkg != context.packageName &&
            !Whitelist.isWhitelisted(context, policy, pkg)
        ) {
            ShieldLauncher.launch(
                context, pkg, "Night lock until 3:00 AM.",
            )
        }
    }

    private fun showNotification(context: Context, untilEpochMs: Long) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            manager.getNotificationChannel(CHANNEL_ID) == null
        ) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID, "Contract lock",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    setSound(null, null)
                    enableVibration(false)
                },
            )
        }
        val open = PendingIntent.getActivity(
            context, NOTIF_ID,
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or
                PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentTitle("Military Proton")
            .setOngoing(true)
            .setContentIntent(open)
        if (untilEpochMs > 0L) {
            // System countdown chronometer: exact to the second,
            // no polling. Wall-clock based display only.
            val wallUntil = System.currentTimeMillis() +
                (untilEpochMs - (PolicyStore.load(context)
                    ?.effectiveNowMs(context) ?: untilEpochMs))
            builder.setWhen(wallUntil)
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
                .setShowWhen(true)
        }
        try {
            manager.notify(NOTIF_ID, builder.build())
        } catch (_: Exception) {
            // Notifications off too: exact alarm still re-locks.
        }
    }

    fun dismiss(context: Context) {
        tick?.let { handler.removeCallbacks(it) }
        tick = null
        view?.let { clock ->
            try {
                (context.getSystemService(Context.WINDOW_SERVICE)
                    as WindowManager).removeView(clock)
            } catch (_: Exception) {
            }
        }
        view = null
        try {
            (context.getSystemService(Context.NOTIFICATION_SERVICE)
                as NotificationManager).cancel(NOTIF_ID)
        } catch (_: Exception) {
        }
    }
}
