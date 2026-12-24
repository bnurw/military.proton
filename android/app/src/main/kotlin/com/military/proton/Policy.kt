package com.military.proton

import android.content.Context
import android.content.Intent
import android.provider.Telephony
import org.json.JSONObject
import java.io.File
import java.util.Calendar

/**
 * Native enforcement projection of the signed contract.
 *
 * This shape is DERIVED in exactly one place — `nativePolicyProjection`
 * in Dart `lib/data/policy_adapter.dart` — and parsed here. The native
 * layer never authors policy; it only enforces the projection it is
 * given. Field mapping: docs/architecture.md.
 *
 * {
 *   "version": 3, "signed": true, "contractId": "...", "contractDay": 12,
 *   "anchorName": "Fajr", "contractStartEpochMs": 0, "contractEndEpochMs": 0,
 *   "strictness": 2,
 *   "blockedPackages": ["com.example.social"],
 *   "gamingPackages": [],
 *   "gamingDailyLimitMinutes": 30,
 *   "whitelistPackages": [],
 *   "blockWindows": [{"startMinute": 0, "endMinute": 0, "label": "All day"}],
 *   "notificationBlockWindows": [{"startMinute": 1320, "endMinute": 360}]
 * }
 *
 * Minutes are local minutes-of-day (0..1439), end exclusive. A window
 * whose start == end covers the full day (same convention as Dart
 * BlockWindow); end < start wraps past midnight. Blocked apps are
 * blocked all day, matching the backend APP_BLOCK rules, so blockWindows
 * is the single full-day window whenever any app is blocked.
 * notificationBlockWindows falls back to blockWindows when absent.
 */
data class BlockWindow(val startMinute: Int, val endMinute: Int, val label: String) {
    fun contains(minuteOfDay: Int): Boolean =
        if (startMinute == endMinute) true // full-day window
        else if (startMinute < endMinute) minuteOfDay in startMinute until endMinute
        else minuteOfDay >= startMinute || minuteOfDay < endMinute
}

data class Policy(
    val version: Int,
    val signed: Boolean,
    val contractId: String,
    val contractDay: Int,
    val anchorName: String,
    val contractEndEpochMs: Long,
    val strictness: Int,
    val blockedPackages: Set<String>,
    val gamingPackages: Set<String>,
    val gamingDailyLimitMinutes: Int,
    val whitelistPackages: Set<String>,
    val blockWindows: List<BlockWindow>,
    val notificationBlockWindows: List<BlockWindow>,
) {
    /** True once day 90 has ended; enforcement stops even if the app is
     *  never opened again. A missing end (0) never expires (fail closed
     *  for legacy projections). */
    fun isExpired(nowMs: Long = System.currentTimeMillis()): Boolean =
        contractEndEpochMs > 0 && nowMs >= contractEndEpochMs

    fun inBlockWindow(now: Calendar = Calendar.getInstance()): BlockWindow? =
        blockWindows.firstOrNull { it.contains(minuteOfDay(now)) }

    fun inNotificationBlockWindow(now: Calendar = Calendar.getInstance()): Boolean =
        notificationBlockWindows.any { it.contains(minuteOfDay(now)) }

    /**
     * Whether blocking is actively enforced right now: a signed, unexpired
     * policy AND (inside an app block window with apps to block, OR inside
     * a notification block window, OR today's gaming cap is used up).
     * This is the one definition behind the Dart `blockingActive` status.
     */
    fun blockingActive(context: Context): Boolean {
        if (!signed || isExpired()) return false
        if (blockedPackages.isNotEmpty() && inBlockWindow() != null) return true
        if (inNotificationBlockWindow()) return true
        return UsageStatsHelper.gamingLimitExceeded(context, this)
    }

    companion object {
        fun minuteOfDay(now: Calendar): Int =
            now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)

        fun parse(json: String): Policy? = try {
            val root = JSONObject(json)
            fun strings(key: String): Set<String> {
                val arr = root.optJSONArray(key) ?: return emptySet()
                return (0 until arr.length()).mapNotNull { arr.optString(it).takeIf(String::isNotBlank) }.toSet()
            }
            fun windows(key: String): List<BlockWindow> {
                val arr = root.optJSONArray(key) ?: return emptyList()
                return (0 until arr.length()).mapNotNull { i ->
                    val o = arr.optJSONObject(i) ?: return@mapNotNull null
                    val start = o.optInt("startMinute", -1)
                    val end = o.optInt("endMinute", -1)
                    if (start !in 0..1439 || end !in 0..1439) null
                    else BlockWindow(start, end, o.optString("label"))
                }
            }
            val block = windows("blockWindows")
            val notif = windows("notificationBlockWindows")
            Policy(
                version = root.optInt("version", 0),
                signed = root.optBoolean("signed", false),
                contractId = root.optString("contractId"),
                contractDay = root.optInt("contractDay", 0),
                anchorName = root.optString("anchorName"),
                contractEndEpochMs = root.optLong("contractEndEpochMs", 0L),
                strictness = root.optInt("strictness", 0),
                blockedPackages = strings("blockedPackages"),
                gamingPackages = strings("gamingPackages"),
                gamingDailyLimitMinutes = root.optInt("gamingDailyLimitMinutes", 0),
                whitelistPackages = strings("whitelistPackages"),
                blockWindows = block,
                notificationBlockWindows = if (notif.isEmpty()) block else notif,
            )
        } catch (_: Exception) {
            null
        }
    }
}

/**
 * Policy persistence: two app-private files, one writer (the platform
 * channel in MainActivity), shapes owned by the Dart adapter.
 *
 *  - `contract.json` — the full Dart contract JSON, returned by
 *    loadPolicy so the app restores the exact signed contract.
 *  - `policy.json` — the native enforcement projection the blocker
 *    services read directly, with no Flutter engine running.
 *
 * Plain files in filesDir (MODE_PRIVATE equivalent; no extra dependency
 * for EncryptedSharedPreferences). The native layer treats both as
 * read-only enforcement input: an unsigned document can never overwrite
 * a signed one, and a signed contract can never be cleared here.
 */
object PolicyStore {
    private fun contractFile(context: Context) = File(context.filesDir, "contract.json")
    private fun policyFile(context: Context) = File(context.filesDir, "policy.json")

    private fun writeAtomically(target: File, content: String): Boolean {
        val tmp = File(target.parentFile, target.name + ".tmp")
        tmp.writeText(content)
        if (tmp.renameTo(target)) return true
        // Some filesystems refuse rename-over; fall back to copy+delete.
        return try {
            target.writeText(content)
            tmp.delete()
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Stores the full contract + its native projection together.
     * Refuses an unparseable projection (fail closed, keep the old one)
     * and refuses to replace a signed policy with an unsigned draft.
     */
    fun save(context: Context, contractJson: String, nativeJson: String, signed: Boolean): Boolean {
        val parsed = Policy.parse(nativeJson) ?: return false
        if (parsed.signed != signed) return false
        val current = load(context)
        if (current != null && current.signed && !signed) return false
        if (!writeAtomically(policyFile(context), nativeJson)) return false
        return writeAtomically(contractFile(context), contractJson)
    }

    /** Stores only the native projection (blocker re-sync). Same guards. */
    fun saveNative(context: Context, nativeJson: String): Boolean {
        val parsed = Policy.parse(nativeJson) ?: return false
        val current = load(context)
        if (current != null && current.signed && !parsed.signed) return false
        return writeAtomically(policyFile(context), nativeJson)
    }

    /** Full Dart contract JSON for app restart restore, or null. */
    fun loadJson(context: Context): String? =
        contractFile(context).takeIf { it.exists() }?.readText()

    /** Native enforcement projection, or null when none is stored. */
    fun load(context: Context): Policy? =
        policyFile(context).takeIf { it.exists() }?.readText()
            ?.let { Policy.parse(it) }

    /** True when a signed policy is stored (Dart `policySynced`). */
    fun isSignedPolicyStored(context: Context): Boolean =
        load(context)?.signed == true

    /** Only an unsigned draft may be cleared. A signed contract is never cleared here. */
    fun clearDraftOnly(context: Context): Boolean {
        val current = load(context)
        if (current != null && current.signed) return false
        val contractDeleted = contractFile(context).delete() || !contractFile(context).exists()
        val policyDeleted = policyFile(context).delete() || !policyFile(context).exists()
        return contractDeleted && policyDeleted
    }
}

/**
 * Safety whitelist. Always wins over every block rule:
 * own app, the system dialer, emergency, system alarms/clock, default SMS app
 * (bank OTPs arrive there), plus any user whitelistPackages.
 * Emergency contacts are phone numbers, not packages, so they need no
 * package entry: calls to them go through the always-allowed dialer.
 */
object Whitelist {
    private val ALWAYS = setOf(
        "com.android.emergency",
        "com.android.dialer",
        "com.google.android.dialer",
        "com.android.deskclock",
        "com.google.android.deskclock",
        "com.android.systemui",
    )

    fun isWhitelisted(context: Context, policy: Policy, pkg: String): Boolean {
        if (pkg == context.packageName) return true
        if (pkg in ALWAYS || pkg in policy.whitelistPackages) return true
        if (pkg == Telephony.Sms.getDefaultSmsPackage(context)) return true
        val dialer = context.packageManager
            .resolveActivity(Intent(Intent.ACTION_DIAL), 0)?.activityInfo?.packageName
        return pkg == dialer
    }
}
