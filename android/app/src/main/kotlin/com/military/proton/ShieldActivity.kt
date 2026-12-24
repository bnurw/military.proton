package com.military.proton

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Calm, low-dopamine block screen. Plain Android views, no Compose.
 * Actions: return home, or emergency call (dialer always whitelisted).
 * No countdown games, no "unlock early".
 */
class ShieldActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val policy = PolicyStore.load(this)
        val blockedPkg = intent.getStringExtra(EXTRA_BLOCKED_PACKAGE).orEmpty()
        val reason = intent.getStringExtra(EXTRA_REASON).orEmpty()

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#0B0F0C"))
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
        root.addView(text("MILITARY PROTON", 13f, "#7FB069", bold = true))
        root.addView(
            text(
                if (day in 1..90) "Day $day of 90" else "Your contract is active",
                30f, "#E8EDE9", bold = true,
            )
        )
        val anchor = policy?.anchorName.orEmpty()
        if (anchor.isNotBlank()) root.addView(text("Next anchor: $anchor", 16f, "#A9B4AB"))
        root.addView(
            text(
                when {
                    reason.isNotBlank() -> reason
                    blockedPkg.isNotBlank() -> "This app is inside a locked block window."
                    else -> "This is inside a locked block window."
                },
                16f, "#A9B4AB",
            )
        )
        root.addView(Button(this).apply {
            text = "Return"
            textSize = 16f
            setOnClickListener { goHome() }
        })
        // Emergency shortcut: dialer is always whitelisted.
        root.addView(Button(this).apply {
            text = "Emergency call"
            textSize = 16f
            setOnClickListener {
                startActivity(
                    Intent(Intent.ACTION_DIAL).apply {
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK
                    }
                )
                finish()
            }
        })
        setContentView(root)
    }

    override fun onBackPressed() {
        // Back must not reveal the blocked app underneath.
        goHome()
    }

    private fun goHome() {
        startActivity(
            Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
        )
        finish()
    }

    companion object {
        const val EXTRA_BLOCKED_PACKAGE = "blocked_package"
        const val EXTRA_REASON = "reason"
    }
}
