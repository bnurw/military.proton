package com.military.proton

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest

/**
 * Notification inbox (Nur): notifications the blocker suppressed
 * are kept here so free time can review them, grouped by app.
 *
 * Privacy/security invariants:
 *  - Only notifications that were actually suppressed reach this
 *    store. Whitelisted notifications (bank/OTP/alarm/emergency/
 *    dialer/SMS) are never suppressed and therefore NEVER stored
 *    here — the listener returns before cancel/store for them.
 *  - Stored only in the Keystore-encrypted blob store
 *    (PolicyStore.saveBlob, AES-GCM) on this phone. Nothing
 *    leaves the device.
 *  - Unkept entries auto-delete after 24 hours (pruned on every
 *    read and write) so the inbox never becomes a growing cache.
 *    Kept (starred) entries never expire.
 *  - Capped at [MAX_ENTRIES] unkept entries; oldest unkept are
 *    pruned first. Kept entries do not count against the cap.
 *  - Updates of one notification (same key + post time) replace
 *    the stored copy instead of duplicating it, keeping the
 *    kept flag.
 */
object NotificationInboxStore {

    private const val BLOB_NAME = "notification_inbox"
    private const val MAX_ENTRIES = 200
    private const val MAX_TEXT = 500
    private const val MAX_AGE_MS = 24L * 60 * 60 * 1000

    data class Entry(
        val id: String,
        val packageName: String,
        val title: String,
        val text: String,
        val postTimeMs: Long,
        var kept: Boolean,
    )

    private var cached: MutableList<Entry>? = null

    private fun hash(raw: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(raw.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    @Synchronized
    private fun load(context: Context): MutableList<Entry> {
        cached?.let { return it }
        val entries = mutableListOf<Entry>()
        try {
            val raw = PolicyStore.loadBlob(context, BLOB_NAME)
            val array = JSONArray(raw.orEmpty())
            for (i in 0 until array.length()) {
                val o = array.optJSONObject(i) ?: continue
                val id = o.optString("id")
                val pkg = o.optString("packageName")
                if (id.isBlank() || pkg.isBlank()) continue
                entries.add(
                    Entry(
                        id = id,
                        packageName = pkg,
                        title = o.optString("title"),
                        text = o.optString("text"),
                        postTimeMs = o.optLong("postTimeMs", 0L),
                        kept = o.optBoolean("kept", false),
                    ),
                )
            }
        } catch (_: Exception) {
            // Corrupt blob: start empty rather than crash the
            // listener. The inbox is a review aid, never an
            // enforcement input.
            entries.clear()
        }
        cached = entries
        return entries
    }

    private fun persist(context: Context, entries: List<Entry>) {
        val array = JSONArray()
        for (e in entries) {
            array.put(
                JSONObject()
                    .put("id", e.id)
                    .put("packageName", e.packageName)
                    .put("title", e.title)
                    .put("text", e.text)
                    .put("postTimeMs", e.postTimeMs)
                    .put("kept", e.kept),
            )
        }
        PolicyStore.saveBlob(context, BLOB_NAME, array.toString())
    }

    /**
     * Daily expiry (Nur): unkept entries older than 24 hours go
     * away on their own. Starred entries stay. Entries with no
     * usable post time are left to the count cap instead of
     * being guessed at. Returns true when something was removed.
     */
    private fun pruneExpired(entries: MutableList<Entry>): Boolean {
        val cutoff = System.currentTimeMillis() - MAX_AGE_MS
        return entries.removeAll {
            !it.kept && it.postTimeMs in 1 until cutoff
        }
    }

    private fun prune(entries: MutableList<Entry>) {
        // Newest first ordering is maintained by callers; drop
        // oldest unkept beyond the cap. Kept never auto-deleted.
        var unkept = entries.count { !it.kept }
        if (unkept <= MAX_ENTRIES) return
        val iterator = entries.listIterator(entries.size)
        while (iterator.hasPrevious() && unkept > MAX_ENTRIES) {
            val e = iterator.previous()
            if (!e.kept) {
                iterator.remove()
                unkept--
            }
        }
    }

    /**
     * Stores one suppressed notification. [dedupeKey] is the
     * notification key + original post time, same identity the
     * counter uses, so updates replace rather than duplicate.
     */
    @Synchronized
    fun record(
        context: Context,
        dedupeKey: String,
        packageName: String,
        title: String,
        text: String,
        postTimeMs: Long,
    ) {
        val entries = load(context)
        val id = hash(dedupeKey)
        val existing = entries.firstOrNull { it.id == id }
        val entry = Entry(
            id = id,
            packageName = packageName,
            title = title.take(MAX_TEXT),
            text = text.take(MAX_TEXT),
            postTimeMs = postTimeMs,
            kept = existing?.kept ?: false,
        )
        entries.removeAll { it.id == id }
        entries.add(0, entry)
        pruneExpired(entries)
        prune(entries)
        persist(context, entries)
    }

    /** All entries, newest first. Expired unkept are pruned. */
    @Synchronized
    fun list(context: Context): List<Map<String, Any>> {
        val entries = load(context)
        if (pruneExpired(entries)) persist(context, entries)
        return entries.map { e ->
            mapOf(
                "id" to e.id,
                "packageName" to e.packageName,
                "title" to e.title,
                "text" to e.text,
                "postTimeMs" to e.postTimeMs,
                "kept" to e.kept,
            )
        }
    }

    /** Stars/unstars one entry. Kept entries never auto-delete. */
    @Synchronized
    fun setKept(context: Context, id: String, kept: Boolean): Boolean {
        val entries = load(context)
        val entry = entries.firstOrNull { it.id == id } ?: return false
        entry.kept = kept
        // Unstarring an old entry makes it expirable from the
        // next read; do not vanish it under the user's finger.
        prune(entries)
        persist(context, entries)
        return true
    }

    /** Deletes one entry (kept or not — explicit user action). */
    @Synchronized
    fun delete(context: Context, id: String): Boolean {
        val entries = load(context)
        val removed = entries.removeAll { it.id == id }
        if (removed) persist(context, entries)
        return removed
    }

    /** Clears every unkept entry; kept entries stay. */
    @Synchronized
    fun clearUnkept(context: Context) {
        val entries = load(context)
        entries.removeAll { !it.kept }
        persist(context, entries)
    }
}
