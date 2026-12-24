package com.military.proton

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Emergency key system (Nur): a strictly limited way out of a
 * lock session, never a general unlock.
 *
 *  - 3 keys for the whole 90-day contract (Nur). No refill.
 *  - One key cancels only the current lock session: it stays
 *    open until that lock would have ended. No timer. The
 *    next lock is normal.
 *  - At most one key per week (Nur): 7 days between uses, so
 *    all 3 can never be spent in one day or week.
 *  - Prayer/anchor lock can never be opened with a key (Nur):
 *    "It's prayer time. You cannot open this lock." Keys work
 *    only on custom, deep-work and blocked-app locks.
 *  - Emergency calls/contacts are always free, never a key.
 *  - Spending requires the strict double confirm in the UI
 *    (type KEY, then press and hold) — an accidental tap can
 *    never spend a key.
 *  - Display (Nur): "You have X keys left" for the 90 days.
 *
 * State lives in the encrypted `emergency_keys` blob so the
 * shield can spend a key with no Flutter engine running. Dart
 * refreshes from this blob before every policy sync, and the
 * native ratchet rejects any projection whose keysUsed moves
 * backwards — a spent key can never refill early.
 */
object EmergencyKeys {
    const val MAX_TOTAL: Int = 3
    const val COOLDOWN_MS: Long = 7L * 86_400_000L
    private const val BLOB: String = "emergency_keys"

    data class State(
        val contractId: String,
        val useEpochsMs: List<Long>,
        val keyUnlockUntilEpochMs: Long,
    ) {
        val keysUsed: Int get() = useEpochsMs.size
        val keysLeft: Int get() = (MAX_TOTAL - keysUsed).coerceAtLeast(0)

        /** When the next key may be spent; 0 = available now. */
        val nextKeyAvailableEpochMs: Long
            get() = useEpochsMs.lastOrNull()?.plus(COOLDOWN_MS) ?: 0L

        fun toJson(): String {
            val epochs = JSONArray()
            useEpochsMs.forEach { epochs.put(it) }
            return JSONObject()
                .put("contractId", contractId)
                .put("keysUsed", keysUsed)
                .put("useEpochsMs", epochs)
                .put("keyUnlockUntilEpochMs", keyUnlockUntilEpochMs)
                .toString()
        }
    }

    /** Unlock end for a key spent at [nowMs] in a lock ending at
     *  [lockEndEpochMs]: the whole session is cancelled, so the
     *  unlock runs until that lock would have ended. Unknown
     *  session end (0, blocked app / gaming cap) falls back to
     *  [fallbackEndEpochMs], the end of the contract day. */
    fun unlockUntil(
        nowMs: Long,
        lockEndEpochMs: Long,
        fallbackEndEpochMs: Long,
    ): Long = if (lockEndEpochMs > nowMs) {
        lockEndEpochMs
    } else {
        fallbackEndEpochMs
    }

    // Blob cache (hot path): the accessibility service checks
    // key-unlock on every event; only re-read/decrypt when the
    // blob file changed.
    @Volatile private var cachedState: State? = null
    @Volatile private var cachedMtime: Long = -1L

    /** Stored state for [contractId], or a fresh empty state. A
     *  state belonging to another contract never carries over. */
    fun load(context: Context, contractId: String): State {
        val mtime = PolicyStore.blobLastModified(context, BLOB)
        val hit = cachedState
        if (hit != null && mtime == cachedMtime &&
            hit.contractId == contractId
        ) {
            return hit
        }
        val raw = PolicyStore.loadBlob(context, BLOB)
        val parsed = parse(raw)
        if (parsed != null) {
            cachedState = parsed
            cachedMtime = mtime
        }
        return if (parsed != null && parsed.contractId == contractId) {
            parsed
        } else {
            State(contractId, emptyList(), 0L)
        }
    }

    fun parse(raw: String?): State? {
        if (raw.isNullOrBlank()) return null
        return try {
            val root = JSONObject(raw)
            val arr = root.optJSONArray("useEpochsMs") ?: JSONArray()
            val epochs = (0 until arr.length())
                .map { arr.optLong(it, 0L) }
                .filter { it > 0L }
                .sorted()
            State(
                contractId = root.optString("contractId"),
                useEpochsMs = epochs,
                keyUnlockUntilEpochMs =
                    root.optLong("keyUnlockUntilEpochMs", 0L),
            )
        } catch (_: Exception) {
            null
        }
    }

    /**
     * Spend one key for the current lock session. Returns the new
     * state, or null when refused: unsigned/expired contract, no
     * trustworthy time (fail closed — unknown time never grants
     * an unlock), prayer/anchor lock (never key-openable), the
     * one-key-per-week cooldown still running, or no key left.
     *
     * [lockEndEpochMs] is when the current lock would end anyway
     * (0 = unknown, e.g. blocked app / gaming cap).
     */
    fun consume(
        context: Context,
        policy: Policy,
        lockEndEpochMs: Long,
    ): State? {
        if (!policy.signed || policy.synthetic) return null
        val now = policy.effectiveNowMs(context) ?: return null
        if (policy.isExpiredAt(now)) return null
        // Prayer time: no key opens this lock, whoever asks —
        // shield, overlay, or a forged projection path.
        if (!emergencyKeyAllowedForWindowKind(
                policy.activeLockedWindow(context)?.kind,
            )
        ) {
            return null
        }
        val current = mergedState(context, policy)
        if (current.keysUsed >= MAX_TOTAL) return null
        // One key per week: 7 days between uses, always.
        if (current.nextKeyAvailableEpochMs > now) return null
        val next = State(
            contractId = policy.contractId,
            useEpochsMs = current.useEpochsMs + now,
            keyUnlockUntilEpochMs = unlockUntil(
                now,
                lockEndEpochMs,
                contractDayEndEpochMs(policy.timezoneId, now),
            ),
        )
        if (!PolicyStore.saveBlob(context, BLOB, next.toJson())) return null
        cachedState = next
        cachedMtime = PolicyStore.blobLastModified(context, BLOB)
        return next
    }

    /**
     * Blob state merged with the projection's copy (whichever has
     * seen more keys / a later unlock wins), so enforcement is
     * correct even before Dart re-syncs after a shield spend.
     */
    fun mergedState(context: Context, policy: Policy): State {
        val blob = load(context, policy.contractId)
        val epochs = (blob.useEpochsMs + policy.keyUseEpochsMs)
            .distinct()
            .sorted()
        return State(
            contractId = policy.contractId,
            useEpochsMs = epochs,
            keyUnlockUntilEpochMs = maxOf(
                blob.keyUnlockUntilEpochMs,
                policy.keyUnlockUntilEpochMs,
            ),
        )
    }

    /** Whether a key unlock is live right now. Unknown time
     *  grants nothing. */
    fun unlockActive(context: Context, policy: Policy): Boolean {
        if (!policy.signed) return false
        val now = policy.effectiveNowMs(context) ?: return false
        return mergedState(context, policy).keyUnlockUntilEpochMs > now
    }
}
