package com.military.proton

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs

/**
 * Reel counter eye (Nur): a small pastel capsule pinned to the
 * side of feed apps (Facebook, Instagram, YouTube, X) — an eye
 * with today's scroll count ticking up underneath it on every
 * counted scroll, so the loop is visible while it happens.
 *
 * - Overlay-permission gated: without "draw over other apps" it
 *   is silently absent and Analytics still counts.
 * - Small side strip only (44 dp wide). Drag it up/down or to
 *   the other side; on release it snaps back to the nearest
 *   edge and remembers side + height. It never sits mid-screen.
 * - The count is today's counted scrolls in THIS app (the same
 *   debounced count Analytics shows), updated by the
 *   accessibility service on each counted scroll.
 * - Hides when a non-feed app comes forward (service calls
 *   [hide]); a 45 s no-scroll fallback hides it too, in case an
 *   exit event is missed. The next scroll brings it back.
 */
object ReelEyeOverlay {

    private const val PREFS = "reel_eye_overlay"
    private const val KEY_ON_LEFT = "on_left"
    private const val KEY_Y_FRACTION = "y_fraction"
    private const val IDLE_HIDE_MS = 45_000L
    private const val EDGE_MARGIN_DP = 6
    private const val WIDTH_DP = 44

    private val handler = Handler(Looper.getMainLooper())
    private val idleHide = Runnable { hide() }

    private var root: LinearLayout? = null
    private var countView: TextView? = null
    private var params: WindowManager.LayoutParams? = null
    private var lastCount: Int = -1

    /** Shows / updates the eye with [countToday] for this app. */
    fun show(context: Context, countToday: Int) {
        val app = context.applicationContext
        if (!Settings.canDrawOverlays(app)) return
        handler.post {
            // Permission may have been revoked since the post.
            if (!Settings.canDrawOverlays(app)) {
                hide()
                return@post
            }
            val density = app.resources.displayMetrics.density
            fun dp(v: Int) = (v * density).toInt()
            val wm = app.getSystemService(Context.WINDOW_SERVICE)
                as WindowManager
            if (root == null) {
                val prefs = app.getSharedPreferences(
                    PREFS, Context.MODE_PRIVATE,
                )
                val onLeft = prefs.getBoolean(KEY_ON_LEFT, false)
                val yFraction = prefs.getFloat(KEY_Y_FRACTION, 0.32f)
                    .coerceIn(0.05f, 0.85f)
                val screenH = app.resources.displayMetrics.heightPixels
                val screenW = app.resources.displayMetrics.widthPixels

                val count = TextView(app).apply {
                    setTextColor(Color.rgb(0x23, 0x23, 0x2B))
                    textSize = 15f
                    typeface = Typeface.create(
                        Typeface.DEFAULT, Typeface.BOLD,
                    )
                    // Tabular figures: the ticking count must not
                    // make the capsule jitter sideways.
                    fontFeatureSettings = "tnum"
                    gravity = Gravity.CENTER
                    includeFontPadding = false
                    maxLines = 1
                }
                val capsule = LinearLayout(app).apply {
                    orientation = LinearLayout.VERTICAL
                    gravity = Gravity.CENTER_HORIZONTAL
                    setPadding(dp(4), dp(7), dp(4), dp(7))
                    background = GradientDrawable().apply {
                        cornerRadius = dp(22).toFloat()
                        // Pastel lavender, dark ink on top.
                        setColor(Color.rgb(0xE9, 0xE4, 0xFF))
                        setStroke(dp(1), Color.WHITE)
                    }
                    elevation = dp(3).toFloat()
                    contentDescription =
                        "Reels scrolled today in this app. " +
                            "Drag to move."
                    addView(
                        EyeView(app),
                        LinearLayout.LayoutParams(dp(26), dp(17)),
                    )
                    addView(
                        count,
                        LinearLayout.LayoutParams(
                            LinearLayout.LayoutParams.MATCH_PARENT,
                            LinearLayout.LayoutParams.WRAP_CONTENT,
                        ).apply { topMargin = dp(2) },
                    )
                }
                val lp = WindowManager.LayoutParams(
                    dp(WIDTH_DP),
                    WindowManager.LayoutParams.WRAP_CONTENT,
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                        WindowManager.LayoutParams
                            .FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT,
                ).apply {
                    gravity = Gravity.TOP or Gravity.START
                    x = if (onLeft) {
                        dp(EDGE_MARGIN_DP)
                    } else {
                        screenW - dp(WIDTH_DP + EDGE_MARGIN_DP)
                    }
                    y = (screenH * yFraction).toInt()
                }
                capsule.setOnTouchListener(
                    DragListener(app, wm, capsule, lp),
                )
                try {
                    wm.addView(capsule, lp)
                } catch (_: Exception) {
                    return@post
                }
                root = capsule
                countView = count
                params = lp
                lastCount = -1
            }
            if (countToday != lastCount) {
                val ticked = lastCount >= 0 && countToday > lastCount
                lastCount = countToday
                countView?.text = countToday.toString()
                root?.contentDescription =
                    "$countToday reels scrolled today in this app. " +
                        "Drag to move."
                if (ticked) {
                    // Small pulse so the tick is felt, not just seen.
                    countView?.animate()?.cancel()
                    countView?.scaleX = 1.25f
                    countView?.scaleY = 1.25f
                    countView?.animate()
                        ?.scaleX(1f)?.scaleY(1f)
                        ?.setDuration(180L)?.start()
                }
            }
            handler.removeCallbacks(idleHide)
            handler.postDelayed(idleHide, IDLE_HIDE_MS)
        }
    }

    fun hide() {
        handler.removeCallbacks(idleHide)
        val view = root ?: return
        root = null
        countView = null
        params = null
        lastCount = -1
        handler.post {
            try {
                val wm = view.context
                    .getSystemService(Context.WINDOW_SERVICE)
                    as WindowManager
                wm.removeView(view)
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Drag along the side; snaps to the nearest edge on release
     * and persists side + height. A plain tap does nothing.
     */
    private class DragListener(
        private val app: Context,
        private val wm: WindowManager,
        private val view: View,
        private val lp: WindowManager.LayoutParams,
    ) : View.OnTouchListener {
        private var downRawX = 0f
        private var downRawY = 0f
        private var startX = 0
        private var startY = 0
        private var dragging = false

        override fun onTouch(v: View, event: MotionEvent): Boolean {
            val metrics = app.resources.displayMetrics
            val density = metrics.density
            fun dp(value: Int) = (value * density).toInt()
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downRawX = event.rawX
                    downRawY = event.rawY
                    startX = lp.x
                    startY = lp.y
                    dragging = false
                    return true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downRawX
                    val dy = event.rawY - downRawY
                    if (!dragging &&
                        abs(dx) + abs(dy) < dp(6)
                    ) {
                        return true
                    }
                    dragging = true
                    val maxX = metrics.widthPixels - dp(WIDTH_DP)
                    val maxY = metrics.heightPixels - dp(90)
                    lp.x = (startX + dx.toInt()).coerceIn(0, maxX)
                    lp.y = (startY + dy.toInt())
                        .coerceIn(dp(24), maxY)
                    try {
                        wm.updateViewLayout(view, lp)
                    } catch (_: Exception) {
                    }
                    return true
                }
                MotionEvent.ACTION_UP,
                MotionEvent.ACTION_CANCEL -> {
                    if (dragging) {
                        val onLeft = lp.x + dp(WIDTH_DP) / 2 <
                            metrics.widthPixels / 2
                        lp.x = if (onLeft) {
                            dp(EDGE_MARGIN_DP)
                        } else {
                            metrics.widthPixels -
                                dp(WIDTH_DP + EDGE_MARGIN_DP)
                        }
                        try {
                            wm.updateViewLayout(view, lp)
                        } catch (_: Exception) {
                        }
                        app.getSharedPreferences(
                            PREFS, Context.MODE_PRIVATE,
                        ).edit()
                            .putBoolean(KEY_ON_LEFT, onLeft)
                            .putFloat(
                                KEY_Y_FRACTION,
                                lp.y.toFloat() /
                                    metrics.heightPixels.toFloat(),
                            )
                            .apply()
                    }
                    dragging = false
                    return true
                }
            }
            return false
        }
    }

    /** Drawn eye: almond outline, iris, pupil. No emoji, no font. */
    private class EyeView(context: Context) : View(context) {
        private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(0x23, 0x23, 0x2B)
            style = Paint.Style.STROKE
            strokeWidth = 2.2f * resources.displayMetrics.density
            strokeCap = Paint.Cap.ROUND
        }
        private val iris = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(0x15, 0x65, 0xC0)
            style = Paint.Style.FILL
        }
        private val pupil = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(0x23, 0x23, 0x2B)
            style = Paint.Style.FILL
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val w = width.toFloat()
            val h = height.toFloat()
            val midY = h / 2f
            val almond = Path().apply {
                moveTo(w * 0.04f, midY)
                quadTo(w * 0.5f, -h * 0.28f, w * 0.96f, midY)
                quadTo(w * 0.5f, h * 1.28f, w * 0.04f, midY)
                close()
            }
            canvas.drawPath(almond, ink)
            val irisR = h * 0.30f
            canvas.drawCircle(w / 2f, midY, irisR, iris)
            canvas.drawCircle(w / 2f, midY, irisR * 0.45f, pupil)
        }
    }
}
