package com.military.proton

import android.content.Context
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

/**
 * Scroll plan sessions + stats (Nur): Curious = 5 minutes of
 * reels, then 5 minutes blocked; One Reel = one reel/scroll,
 * then blocked 5 minutes; Block All = immediate shield.
 * Stats today: sessions, blocked count, scroll seconds.
 * Encrypted blob, contract-date bucketed.
 */
object ScrollPlanState {
    private const val BLOB = "scroll_plan"
    const val ALLOW_MS = 5 * 60_000L
    const val BLOCK_MS = 5 * 60_000L

    enum class Decision { ALLOW, SHIELD }

    private fun dateKey(policy: Policy, nowMs: Long): String {
        val cal = contractCalendar(policy.timezoneId, nowMs)
        return String.format(
            Locale.US, "%04d-%02d-%02d",
            cal.get(Calendar.YEAR), cal.get(Calendar.MONTH) + 1,
            cal.get(Calendar.DAY_OF_MONTH),
        )
    }

    private fun load(ctx: Context): JSONObject = try {
        JSONObject(PolicyStore.loadBlob(ctx, BLOB).orEmpty())
    } catch (_: Exception) { JSONObject() }

    private fun save(ctx: Context, root: JSONObject) =
        PolicyStore.saveBlob(ctx, BLOB, root.toString())

    private fun day(root: JSONObject, key: String): JSONObject {
        val d = root.optJSONObject(key) ?: JSONObject()
        root.put(key, d)
        // keep today + yesterday only
        root.keys().asSequence().filter { it < key }.toList()
            .forEach { root.remove(it) }
        return d
    }

    /**
     * A short-video/feed event happened. Returns ALLOW while the
     * plan's allowance runs, SHIELD when it must block now.
     * [isScroll] distinguishes a scroll from a surface/tap entry.
     */
    @Synchronized
    fun onEvent(
        ctx: Context, policy: Policy, pkg: String, isScroll: Boolean,
    ): Decision {
        val now = policy.effectiveNowMs(ctx) ?: return Decision.SHIELD
        if (policy.scrollPlan == "blockAll") {
            recordBlocked(ctx, policy, now)
            return Decision.SHIELD
        }
        val root = load(ctx)
        val d = day(root, dateKey(policy, now))
        val blockedUntil = d.optLong("blockedUntil", 0L)
        if (now < blockedUntil) {
            d.put("blocked", d.optInt("blocked", 0) + 1)
            save(ctx, root)
            return Decision.SHIELD
        }
        val sessionStart = d.optLong("sessionStart", 0L)
        val lastEvent = d.optLong("lastEvent", 0L)
        // scroll time: gap since last event, capped 30s
        if (lastEvent > 0 && sessionStart > 0) {
            val gap = ((now - lastEvent) / 1000).coerceIn(0, 30)
            d.put("scrollSeconds", d.optLong("scrollSeconds", 0L) + gap)
        }
        d.put("lastEvent", now)
        when (policy.scrollPlan) {
            "curious" -> {
                if (sessionStart == 0L || now - sessionStart > ALLOW_MS + BLOCK_MS) {
                    d.put("sessionStart", now)
                    d.put("sessions", d.optInt("sessions", 0) + 1)
                    save(ctx, root)
                    return Decision.ALLOW
                }
                if (now - sessionStart <= ALLOW_MS) {
                    save(ctx, root)
                    return Decision.ALLOW
                }
                // allowance over: block 5 minutes
                d.put("blockedUntil", now + BLOCK_MS)
                d.put("sessionStart", 0L)
                d.put("blocked", d.optInt("blocked", 0) + 1)
                save(ctx, root)
                return Decision.SHIELD
            }
            else -> { // oneReel
                val used = d.optInt("oneReelUsed", 0)
                if (sessionStart == 0L) {
                    d.put("sessionStart", now)
                    d.put("sessions", d.optInt("sessions", 0) + 1)
                    d.put("oneReelUsed", if (isScroll) 1 else 0)
                    save(ctx, root)
                    return Decision.ALLOW
                }
                if (used >= 1 && isScroll) {
                    d.put("blockedUntil", now + BLOCK_MS)
                    d.put("sessionStart", 0L)
                    d.put("oneReelUsed", 0)
                    d.put("blocked", d.optInt("blocked", 0) + 1)
                    save(ctx, root)
                    return Decision.SHIELD
                }
                if (isScroll) d.put("oneReelUsed", 1)
                save(ctx, root)
                return Decision.ALLOW
            }
        }
    }

    /** In-session expiry check (Curious allowance end). */
    @Synchronized
    fun allowanceExpired(ctx: Context, policy: Policy): Boolean {
        if (policy.scrollPlan != "curious") return false
        val now = policy.effectiveNowMs(ctx) ?: return false
        val root = load(ctx)
        val d = root.optJSONObject(dateKey(policy, now)) ?: return false
        val start = d.optLong("sessionStart", 0L)
        if (start == 0L || now - start <= ALLOW_MS) return false
        if (now < d.optLong("blockedUntil", 0L)) return true
        d.put("blockedUntil", now + BLOCK_MS)
        d.put("sessionStart", 0L)
        d.put("blocked", d.optInt("blocked", 0) + 1)
        save(ctx, root)
        return true
    }

    @Synchronized
    fun recordBlocked(ctx: Context, policy: Policy, nowMs: Long? = null) {
        val now = nowMs ?: policy.effectiveNowMs(ctx) ?: return
        val root = load(ctx)
        val d = day(root, dateKey(policy, now))
        // debounce shield bursts
        if (now - d.optLong("lastBlocked", 0L) < 5_000L) return
        d.put("lastBlocked", now)
        d.put("blocked", d.optInt("blocked", 0) + 1)
        save(ctx, root)
    }

    fun stats(ctx: Context, policy: Policy?): Map<String, Any> {
        val now = policy?.effectiveNowMs(ctx) ?: System.currentTimeMillis()
        val root = load(ctx)
        val key = if (policy != null) dateKey(policy, now) else ""
        val d = root.optJSONObject(key)
        return mapOf(
            "sessions" to (d?.optInt("sessions", 0) ?: 0),
            "blocked" to (d?.optInt("blocked", 0) ?: 0),
            "scrollSeconds" to (d?.optLong("scrollSeconds", 0L) ?: 0L),
            "plan" to (policy?.scrollPlan ?: "blockAll"),
        )
    }
}
