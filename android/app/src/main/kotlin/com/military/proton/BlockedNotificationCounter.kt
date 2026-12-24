package com.military.proton

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.Calendar
import java.util.Locale

/**
 * Blocked-notification counter for TODAY (contract timezone).
 *
 * The previous counter was a lifetime total in plain
 * SharedPreferences, written with apply() (losable on process
 * death), never reset, never exposed to Dart, and incremented on
 * every notification UPDATE as well as every new notification.
 * This one:
 *  - persists in the same Keystore-encrypted blob store as the
 *    policy/day records (PolicyStore.saveBlob, AES-GCM);
 *  - is bucketed by contract-local date and resets when the date
 *    changes (a stale bucket reads as 0, never as today's count);
 *  - dedupes by notification key + original post time, so an app
 *    updating one notification ten times counts once, while a new
 *    notification reusing the same id (new post time) counts again;
 *  - is synchronized: the listener service and MainActivity run in
 *    the same process, so increments and reads cannot race.
 *
 * The old lifetime total is deliberately NOT migrated: it cannot
 * be attributed to today, and inventing a today count from it
 * would be a false number.
 *
 * Date authority: the policy's authoritative time when available.
 * When time authority is unavailable (fail-closed), the wall clock
 * only picks the counter's date bucket — enforcement never reads
 * this counter, so a manipulated clock can at worst mis-bucket a
 * display count, never unlock anything.
 */
object BlockedNotificationCounter {

    private const val BLOB_NAME = "blocked_notifications"

    // Bound the dedupe set. Past this many distinct blocked
    // notifications in one day the count still increments; only
    // update-dedupe for new keys is given up.
    private const val MAX_DEDUPE_KEYS = 5000

    private data class State(
        val date: String,
        var count: Int,
        val keyHashes: MutableSet<String>,
    )

    // In-memory copy: avoids a decrypt per notification and keeps
    // the count readable for this process even if an encrypted
    // write fails (the next increment retries the write).
    private var cached: State? = null

    private fun dateKey(context: Context, policy: Policy?): String {
        val timezoneId = policy?.timezoneId.orEmpty()
        val nowMs = policy?.effectiveNowMs(context)
            ?: System.currentTimeMillis()
        val cal = contractCalendar(timezoneId, nowMs)
        return String.format(
            Locale.US, "%04d-%02d-%02d",
            cal.get(Calendar.YEAR),
            cal.get(Calendar.MONTH) + 1,
            cal.get(Calendar.DAY_OF_MONTH),
        )
    }

    private fun load(context: Context, today: String): State {
        cached?.let { if (it.date == today) return it }
        val raw = PolicyStore.loadBlob(context, BLOB_NAME)
        val state = try {
            val o = JSONObject(raw.orEmpty())
            if (o.optString("date") != today) {
                State(today, 0, mutableSetOf())
            } else {
                val keys = o.optJSONArray("keys") ?: JSONArray()
                State(
                    date = today,
                    count = o.optInt("count", 0).coerceAtLeast(0),
                    keyHashes = (0 until keys.length())
                        .mapNotNull { keys.optString(it).takeIf(String::isNotBlank) }
                        .toMutableSet(),
                )
            }
        } catch (_: Exception) {
            // Unreadable/corrupt blob: start today's count at 0
            // rather than crashing the listener service. This is a
            // display counter, never an enforcement input.
            State(today, 0, mutableSetOf())
        }
        cached = state
        return state
    }

    private fun persist(context: Context, state: State) {
        PolicyStore.saveBlob(
            context,
            BLOB_NAME,
            JSONObject()
                .put("date", state.date)
                .put("count", state.count)
                .put("keys", JSONArray(state.keyHashes.toList()))
                .toString(),
        )
    }

    private fun hash(dedupeKey: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(dedupeKey.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    /**
     * Records one suppressed notification and returns today's
     * count after it. An update of an already-counted notification
     * (same [dedupeKey]) returns the count unchanged.
     */
    @Synchronized
    fun recordBlocked(context: Context, policy: Policy, dedupeKey: String): Int {
        val state = load(context, dateKey(context, policy))
        val hashed = hash(dedupeKey)
        if (hashed in state.keyHashes) return state.count
        state.count += 1
        if (state.keyHashes.size < MAX_DEDUPE_KEYS) {
            state.keyHashes.add(hashed)
        }
        persist(context, state)
        return state.count
    }

    /** Distinct notifications blocked today (contract timezone). */
    @Synchronized
    fun todayCount(context: Context, policy: Policy?): Int =
        load(context, dateKey(context, policy)).count
}
