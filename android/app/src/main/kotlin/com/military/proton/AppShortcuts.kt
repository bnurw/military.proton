package com.military.proton

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build
import java.util.Calendar
import java.util.TimeZone

/**
 * Long-press app-icon shortcuts (Nur): Today, Next lock, and the
 * motivational lines. Static shortcuts.xml covers a fresh install;
 * these dynamic ones (same ids, max 4) refresh the Next lock label
 * with the real next lock time from the signed policy. Display
 * only: enforcement time authority is untouched.
 */
object AppShortcuts {
    const val ACTION = "com.military.proton.action.SHORTCUT"
    const val EXTRA_ID = "shortcut_id"

    /** Shortcut tapped before Dart was ready; consumed once. */
    @Volatile
    var pendingId: String? = null

    fun capture(intent: Intent?) {
        val id = intent?.getStringExtra(EXTRA_ID) ?: return
        if (id in setOf("today", "next_lock", "motivation")) {
            pendingId = id
        }
    }

    fun consumePending(): String? {
        val id = pendingId
        pendingId = null
        return id
    }

    private fun intent(context: Context, id: String): Intent =
        Intent(ACTION).apply {
            setClass(context, MainActivity::class.java)
            putExtra(EXTRA_ID, id)
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }

    private fun nextLockLabel(context: Context): String {
        val policy = runCatching { PolicyStore.load(context) }
            .getOrNull() ?: return "Next lock"
        if (!policy.signed) return "Next lock"
        val tz = runCatching { TimeZone.getTimeZone(policy.timezoneId) }
            .getOrDefault(TimeZone.getDefault())
        val cal = Calendar.getInstance(tz)
        val nowMinute = cal.get(Calendar.HOUR_OF_DAY) * 60 +
            cal.get(Calendar.MINUTE)
        val starts = policy.lockedWindows.map { it.startMinute } +
            listOf(policy.nightLockStartMinute)
        val next = starts.filter { it > nowMinute }.minOrNull()
            ?: starts.minOrNull() ?: return "Next lock"
        val hour24 = next / 60
        val minute = next % 60
        val suffix = if (hour24 < 12) "AM" else "PM"
        val hour12 = when {
            hour24 == 0 -> 12
            hour24 > 12 -> hour24 - 12
            else -> hour24
        }
        return "Next lock %d:%02d %s".format(hour12, minute, suffix)
    }

    fun publish(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N_MR1) return
        val manager = context.getSystemService(ShortcutManager::class.java)
            ?: return
        val nextLock = nextLockLabel(context)
        val shortcuts = listOf(
            ShortcutInfo.Builder(context, "today")
                .setShortLabel("Today")
                .setLongLabel("Today, your next lock first")
                .setIcon(Icon.createWithResource(
                    context, R.drawable.ic_shortcut_today))
                .setIntent(intent(context, "today"))
                .setRank(0)
                .build(),
            ShortcutInfo.Builder(context, "next_lock")
                .setShortLabel(nextLock)
                .setLongLabel("$nextLock. See when it comes.")
                .setIcon(Icon.createWithResource(
                    context, R.drawable.ic_shortcut_lock))
                .setIntent(intent(context, "next_lock"))
                .setRank(1)
                .build(),
            ShortcutInfo.Builder(context, "do_not_uninstall")
                .setShortLabel("Do not uninstall")
                .setLongLabel(
                    "Do not uninstall. This pain is temporary.")
                .setIcon(Icon.createWithResource(
                    context, R.drawable.ic_shortcut_shield))
                .setIntent(intent(context, "motivation"))
                .setRank(2)
                .build(),
            ShortcutInfo.Builder(context, "this_may_help")
                .setShortLabel("This may help you")
                .setLongLabel(
                    "This app may help you. The result will be good.")
                .setIcon(Icon.createWithResource(
                    context, R.drawable.ic_shortcut_help))
                .setIntent(intent(context, "motivation"))
                .setRank(3)
                .build(),
        )
        runCatching { manager.dynamicShortcuts = shortcuts }
    }
}
