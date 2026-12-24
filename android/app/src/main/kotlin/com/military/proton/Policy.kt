package com.military.proton

import android.content.Context
import android.content.Intent
import android.provider.Telephony
import org.json.JSONObject
import java.io.File

/**
 * Native enforcement projection of the signed contract, v2.
 *
 * Derived in exactly one place — `nativePolicyProjection` in Dart
 * `lib/data/policy_adapter.dart` — and parsed here. The native layer
 * never authors policy; it only enforces the projection it is given.
 *
 * {
 *   "signed": true, "contractId": "...", "contractDay": 12,
 *   "anchorName": "Fajr", "contractEndEpochMs": 0,
 *   "timezoneId": "Asia/Dhaka", "strictness": 2,
 *   "blockedPackages": [], "gamingPackages": [], "whitelistPackages": [],
 *   "blockWindows": [{"startMinute":0,"endMinute":0,"label":"All day"}],
 *   "notificationBlockWindows": [{"startMinute":1320,"endMinute":360}],
 *   "lockedWindows": [{"startMinute":300,"endMinute":360,
 *                      "label":"Fajr","kind":"anchor"}],
 *   "gamingDailyLimitMinutes": 30, "gamingWeeklyLimitMinutes": 150,
 *   "blockShortVideo": true,
 *   "emergencyContacts": [{"name":"...","phone":"+880..."}]
 * }
 *
 * lockedWindows are TODAY's anchor/deep-work windows; Dart recomputes
 * and re-syncs daily (and on every launch). Minutes are minutes-of-day
 * in the contract timezone. Missing v2 fields default safely so a v1
 * projection still enforces its original rules.
 */
data class EmergencyContact(val name: String, val phone: String)

data class Policy(
    val signed: Boolean,
    val contractId: String,
    val contractDay: Int,
    val anchorName: String,
    val contractEndEpochMs: Long,
    val timezoneId: String,
    val strictness: Int,
    val blockedPackages: Set<String>,
    val gamingPackages: Set<String>,
    val whitelistPackages: Set<String>,
    val blockWindows: List<BlockWindow>,
    val notificationBlockWindows: List<BlockWindow>,
    val lockedWindows: List<LockedWindow>,
    val gamingDailyLimitMinutes: Int,
    val gamingWeeklyLimitMinutes: Int,
    val blockShortVideo: Boolean,
    val emergencyContacts: List<EmergencyContact>,
) {
    fun isExpired(nowMs: Long = System.currentTimeMillis()): Boolean =
        contractEndEpochMs > 0 && nowMs >= contractEndEpochMs

    private fun nowMinute(): Int = minuteOfDay(contractCalendar(timezoneId))

    fun inBlockWindow(): BlockWindow? =
        blockWindows.firstOrNull { it.contains(nowMinute()) }

    fun inNotificationBlockWindow(): Boolean =
        notificationBlockWindows.any { it.contains(nowMinute()) }

    /** Active anchor/deep-work locked window right now, if any. */
    fun activeLockedWindow(): LockedWindow? =
        lockedWindows.firstOrNull { it.contains(nowMinute()) }

    /**
     * The one definition behind Dart `blockingActive`: signed, unexpired,
     * and (locked window now, OR blocked apps in a block window, OR
     * notification window, OR gaming cap used up).
     */
    fun blockingActive(context: Context): Boolean {
        if (!signed || isExpired()) return false
        if (activeLockedWindow() != null) return true
        if (blockedPackages.isNotEmpty() && inBlockWindow() != null) return true
        if (inNotificationBlockWindow()) return true
        return UsageStatsHelper.gamingCaps(context, this).exceeded
    }

    companion object {
        fun parse(json: String): Policy? = try {
            val root = JSONObject(json)
            fun strings(key: String): Set<String> {
                val arr = root.optJSONArray(key) ?: return emptySet()
                return (0 until arr.length())
                    .mapNotNull { arr.optString(it).takeIf(String::isNotBlank) }
                    .toSet()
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
            fun locked(key: String): List<LockedWindow> {
                val arr = root.optJSONArray(key) ?: return emptyList()
                return (0 until arr.length()).mapNotNull { i ->
                    val o = arr.optJSONObject(i) ?: return@mapNotNull null
                    val start = o.optInt("startMinute", -1)
                    val end = o.optInt("endMinute", -1)
                    if (start !in 0..1439 || end !in 0..1439) null
                    else LockedWindow(
                        start, end, o.optString("label"),
                        o.optString("kind", "anchor"),
                    )
                }
            }
            fun contacts(key: String): List<EmergencyContact> {
                val arr = root.optJSONArray(key) ?: return emptyList()
                return (0 until arr.length()).mapNotNull { i ->
                    val o = arr.optJSONObject(i) ?: return@mapNotNull null
                    val phone = o.optString("phone")
                    if (phone.isBlank()) null
                    else EmergencyContact(o.optString("name"), phone)
                }.take(2)
            }
            val block = windows("blockWindows")
            val notif = windows("notificationBlockWindows")
            val daily = root.optInt("gamingDailyLimitMinutes", 0)
            Policy(
                signed = root.optBoolean("signed", false),
                contractId = root.optString("contractId"),
                contractDay = root.optInt("contractDay", 0),
                anchorName = root.optString("anchorName"),
                contractEndEpochMs = root.optLong("contractEndEpochMs", 0L),
                timezoneId = root.optString("timezoneId"),
                strictness = root.optInt("strictness", 0),
                blockedPackages = strings("blockedPackages"),
                gamingPackages = strings("gamingPackages"),
                whitelistPackages = strings("whitelistPackages"),
                blockWindows = block,
                notificationBlockWindows = if (notif.isEmpty()) block else notif,
                lockedWindows = locked("lockedWindows"),
                gamingDailyLimitMinutes = daily,
                // v1 projections have no weekly cap: default to 7x daily
                // so the weekly rule never loosens the daily one.
                gamingWeeklyLimitMinutes =
                    root.optInt("gamingWeeklyLimitMinutes", daily * 7),
                blockShortVideo = root.optBoolean("blockShortVideo", false),
                emergencyContacts = contacts("emergencyContacts"),
            )
        } catch (_: Exception) {
            null
        }
    }
}

/**
 * Policy persistence: two app-private files, AES-256-GCM encrypted with
 * an Android Keystore key (see PolicyCrypto), atomic writes.
 *  - `contract.json` — full Dart contract JSON (restart restore).
 *  - `policy.json` — native enforcement projection services read with
 *    no Flutter engine running.
 * Legacy plaintext files are read as-is and migrated on next save.
 * An unsigned document can never overwrite a signed one; a signed
 * contract can never be cleared here. On decrypt failure the last
 * good policy stays in memory for this process (fail closed).
 */
object PolicyStore {
    @Volatile
    private var lastGood: Policy? = null

    private fun contractFile(context: Context) = File(context.filesDir, "contract.json")
    private fun policyFile(context: Context) = File(context.filesDir, "policy.json")

    private fun writeAtomically(target: File, content: String): Boolean {
        val tmp = File(target.parentFile, target.name + ".tmp")
        return try {
            tmp.writeText(content)
            if (tmp.renameTo(target)) true
            else {
                target.writeText(content)
                tmp.delete()
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun writeEncrypted(target: File, plaintext: String): Boolean {
        val encrypted = PolicyCrypto.encrypt(plaintext) ?: return false
        return writeAtomically(target, encrypted)
    }

    private fun readDecrypted(file: File): String? {
        if (!file.exists()) return null
        val raw = try {
            file.readText()
        } catch (_: Exception) {
            return null
        }
        return PolicyCrypto.decrypt(raw)
    }

    fun save(
        context: Context, contractJson: String, nativeJson: String, signed: Boolean,
    ): Boolean {
        val parsed = Policy.parse(nativeJson) ?: return false
        if (parsed.signed != signed) return false
        val current = load(context)
        if (current != null && current.signed && !signed) return false
        if (!writeEncrypted(policyFile(context), nativeJson)) return false
        if (!writeEncrypted(contractFile(context), contractJson)) return false
        lastGood = parsed
        return true
    }

    fun saveNative(context: Context, nativeJson: String): Boolean {
        val parsed = Policy.parse(nativeJson) ?: return false
        val current = load(context)
        if (current != null && current.signed && !parsed.signed) return false
        if (!writeEncrypted(policyFile(context), nativeJson)) return false
        lastGood = parsed
        return true
    }

    fun loadJson(context: Context): String? = readDecrypted(contractFile(context))

    fun load(context: Context): Policy? {
        val parsed = readDecrypted(policyFile(context))?.let { Policy.parse(it) }
        if (parsed != null) {
            lastGood = parsed
            return parsed
        }
        // Decrypt/parse failure with a file present: keep enforcing the
        // last good policy in this process instead of dropping rules.
        if (policyFile(context).exists()) return lastGood
        return null
    }

    fun isSignedPolicyStored(context: Context): Boolean =
        load(context)?.signed == true

    fun clearDraftOnly(context: Context): Boolean {
        val current = load(context)
        if (current != null && current.signed) return false
        lastGood = null
        val contractDeleted = contractFile(context).delete() || !contractFile(context).exists()
        val policyDeleted = policyFile(context).delete() || !policyFile(context).exists()
        return contractDeleted && policyDeleted
    }
    /** Encrypted named blob (session, day records) — same Keystore
     *  AES-GCM store as the policy; one encryption path only. */
    fun saveBlob(context: Context, name: String, json: String): Boolean =
        writeEncrypted(File(context.filesDir, "$name.json"), json)

    fun loadBlob(context: Context, name: String): String? =
        readDecrypted(File(context.filesDir, "$name.json"))

    fun deleteBlob(context: Context, name: String): Boolean {
        val f = File(context.filesDir, "$name.json")
        return f.delete() || !f.exists()
    }
}

/**
 * Safety whitelist — always wins over every block rule:
 * own app, system dialer, emergency, system alarms/clock, default SMS
 * app (bank OTPs), system UI, user whitelistPackages. Emergency
 * contacts are reached through the always-allowed dialer/messaging;
 * there is no package to whitelist for a phone number.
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
