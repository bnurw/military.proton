package com.military.proton

import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.WindowManager
import android.widget.TextView

/**
 * Mindful message pill (idea adapted from Curbox's mindful
 * messages; original code): a small pill at the top side for
 * plain nudges (e.g. the 20-minute break reminder). The reel
 * count itself lives in [ReelEyeOverlay]. Auto-hides after 4 s,
 * never blocks touches (FLAG_NOT_TOUCHABLE). Needs overlay
 * permission; without it, silently absent.
 */
object MindfulOverlay {
    private var view: TextView? = null
    private val handler = Handler(Looper.getMainLooper())
    private val hideRunnable = Runnable { hide() }

    fun showMessage(context: Context, message: String) {
        val app = context.applicationContext
        if (!Settings.canDrawOverlays(app)) return
        handler.removeCallbacks(hideRunnable)
        val density = app.resources.displayMetrics.density
        fun dp(v: Int) = (v * density).toInt()
        val wm = app.getSystemService(Context.WINDOW_SERVICE)
            as WindowManager
        val pill = view ?: TextView(app).also { tv ->
            tv.setTextColor(Color.WHITE)
            tv.textSize = 13f
            tv.setPadding(dp(14), dp(8), dp(14), dp(8))
            tv.background = GradientDrawable().apply {
                cornerRadius = dp(999).toFloat()
                setColor(Color.BLACK)
            }
            val params = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.TOP or Gravity.END
                x = dp(12)
                y = dp(48)
            }
            try {
                wm.addView(tv, params)
                view = tv
            } catch (_: Exception) {
                return
            }
        }
        pill.text = message
        handler.postDelayed(hideRunnable, 4_000L)
    }


    fun hide() {
        val v = view ?: return
        view = null
        try {
            val wm = v.context.getSystemService(Context.WINDOW_SERVICE)
                as WindowManager
            wm.removeView(v)
        } catch (_: Exception) {
        }
    }
}
