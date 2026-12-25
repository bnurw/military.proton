package com.military.proton

import android.content.Context
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

/**
 * Delay-to-open session + walked-away counter (ideas adapted
 * from Nudge's delay / walked-away; original code).
 *
 * Both live in the same Keystore-encrypted blob store as the
 * policy (PolicyStore.saveBlob, AES-GCM) — offline, on-device.
 *
 * Session: after the shield countdown, ONE blocked package may
 * open for [DelayPlan.SESSION_MINUTES] minutes. The grant is
 * judged on authoritative time only; unknown time grants
 * nothing. It never opens a locked/prayer/custom/night window:
 * the accessibility service checks those before the session.
 * When the session ends inside the app, the shield returns by
 * itself (auto-kick in BlockerAccessibilityService).
 *
 * Walked away: every deliberate "Walk away" tap on the shield,
 * bucketed by contract-local date, kept for the contract.
 * Display/statistic only — enforcement never reads it, so a
 * manipulated clock can at worst mis-bucket a count.
 */
object DelayState {

    private const val SESSION_BLOB = "delay_session"
    private const val WALKED_BLOB = "walked_away"

    data class Session(
        val contractId: String,
        val pkg: String,
        val untilEpochMs: Long,
    )

    @Synchronized
    fun grantSession(context: Context, policy: Policy, pkg: String): Long {
        val now = policy.effectiveNowMs(context) ?: return 0L
        if (pkg.isBlank() || pkg !in policy.blockedPackages) return 0L
        val until = now + DelayPlan.SESSION_MINUTES * 60_000L
        val saved = PolicyStore.saveBlob(
            context, SESSION_BLOB,
            JSONObject()
                .put("contractId", policy.contractId)
                .put("package", pkg)
                .put("untilEpochMs", until)
                .toString(),
        )
        return if (saved) until else 0L
    }

    private fun loadSession(context: Context): Session? {
        val raw = PolicyStore.loadBlob(context, SESSION_BLOB)
        if (raw.isNullOrBlank()) return null
        return try {
            val root = JSONObject(raw)
            Session(
                contractId = root.optString("contractId"),
                pkg = root.optString("package"),
                untilEpochMs = root.optLong("untilEpochMs", 0L),
            )
        } catch (_: Exception) {
            null
        }
    }

    /** Session live for [pkg] right now (authoritative time). */
    fun sessionActive(context: Context, policy: Policy, pkg: String): Boolean {
        if (policy.delaySeconds <= 0) return false
        val session = loadSession(context) ?: return false
        if (session.contractId != policy.contractId || session.pkg != pkg) {
            return false
        }
        val now = policy.effectiveNowMs(context) ?: return false
        return now < session.untilEpochMs
    }

    /** Session end for [pkg], or 0 when none was granted. */
    fun sessionUntilEpochMs(
        context: Context,
        policy: Policy,
        pkg: String,
    ): Long {
        val session = loadSession(context) ?: return 0L
        return if (
            session.contractId == policy.contractId && session.pkg == pkg
        ) {
            session.untilEpochMs
        } else {
            0L
        }
    }

    private fun dateKey(context: Context, policy: Policy?): String {
        val nowMs = policy?.effectiveNowMs(context)
            ?: System.currentTimeMillis()
        val cal = contractCalendar(policy?.timezoneId.orEmpty(), nowMs)
        return String.format(
            Locale.US, "%04d-%02d-%02d",
            cal.get(Calendar.YEAR),
            cal.get(Calendar.MONTH) + 1,
            cal.get(Calendar.DAY_OF_MONTH),
        )
    }

    private fun loadWalked(context: Context): MutableMap<String, Int> {
        val raw = PolicyStore.loadBlob(context, WALKED_BLOB)
        val days = mutableMapOf<String, Int>()
        if (raw.isNullOrBlank()) return days
        try {
            val root = JSONObject(raw)
            val stored = root.optJSONObject("days") ?: return days
            val keys = stored.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                val count = stored.optInt(key, 0)
                if (count > 0) days[key] = count
            }
        } catch (_: Exception) {
            // Corrupt display counter: start clean, never crash
            // the shield. Enforcement never reads this.
        }
        return days
    }

    /** Record one walked-away tap; returns today's count. */
    @Synchronized
    fun recordWalkedAway(context: Context, policy: Policy?): Int {
        val days = loadWalked(context)
        val today = dateKey(context, policy)
        val count = (days[today] ?: 0) + 1
        days[today] = count
        // Bound the record to the contract: keep the newest
        // 120 days, far past the 90-day period.
        val kept = days.entries.sortedBy { it.key }.takeLast(120)
        val stored = JSONObject()
        for ((day, dayCount) in kept) stored.put(day, dayCount)
        PolicyStore.saveBlob(
            context, WALKED_BLOB,
            JSONObject().put("days", stored).toString(),
        )
        return count
    }

    /** `{today, total}` walked-away counts for Dart. */
    @Synchronized
    fun walkedAwayStats(
        context: Context,
        policy: Policy?,
    ): Map<String, Int> {
        val days = loadWalked(context)
        return mapOf(
            "today" to (days[dateKey(context, policy)] ?: 0),
            "total" to days.values.sum(),
        )
    }
}
