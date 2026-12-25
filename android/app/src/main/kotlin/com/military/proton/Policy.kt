package com.military.proton

import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.provider.Settings
import android.provider.Telephony
import org.json.JSONArray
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
 *   "serverTimeAnchor": {"serverEpochMs": 0, "monotonicMs": 0},
 *   "emergencyContacts": [{"name":"...","phone":"+880...","package":"..."}]
 * }
 *
 * lockedWindows are TODAY's anchor/deep-work windows; Dart recomputes
 * and re-syncs daily (and on every launch). Minutes are minutes-of-day
 * in the contract timezone. A signed projection without a valid
 * serverTimeAnchor fails closed (locked) until Dart syncs server time.
 */
data class EmergencyContact(val name: String, val phone: String, val pkg: String = "")

data class Policy(
    val signed: Boolean,
    val contractId: String,
    val contractDay: Int,
    val anchorName: String,
    val contractStartEpochMs: Long = 0L,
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
    val scrollPlan: String = "blockAll",
    val blockedWebsites: Set<String> = emptySet(),
    val unlockTask: String = "none",
    /** Delay-to-open seconds for blocked apps: 0 = hard block
     *  (every pre-delay contract), else 10/30/60. Only rises. */
    val delaySeconds: Int = 0,
    /** Max feed/reel scrolls per day; 0 = no cap. */
    val reelsDailyLimit: Int = 0,
    /** Shared daily minutes across blocked social apps; 0 = none. */
    val socialDailyLimitMinutes: Int = 0,
    val emergencyContacts: List<EmergencyContact>,
    val serverTimeAnchor: ServerTimeAnchor? = null,
    /** Custom lock end (epoch ms), 0 = none. Tighten-only. */
    val customLockEndEpochMs: Long = 0L,
    /** Study mode end (epoch ms), 0 = none. A permission, not a
     *  lock: may end early; native caps sessions at 90 minutes. */
    val studyModeEndEpochMs: Long = 0L,
    /** Emergency keys spent in this contract (Nur). Only ever
     *  increases; 3 for the whole 90 days, no refill. */
    val keysUsed: Int = 0,
    /** Epoch of every key spent (audit trail).
     *  Size must equal [keysUsed]. */
    val keyUseEpochsMs: List<Long> = emptyList(),
    /** Live key-unlock end (epoch ms), 0 = none: until the
     *  cancelled lock session would have ended. */
    val keyUnlockUntilEpochMs: Long = 0L,
    /** Night lock window (Nur), minutes of day in contract
     *  timezone: 12:30 AM–3:00 AM. Fixed by the contract; the
     *  native ratchet rejects any other values, and projections
     *  from before this rule parse to the same fixed window. */
    val nightLockStartMinute: Int = NightLock.START_MINUTE,
    val nightLockEndMinute: Int = NightLock.END_MINUTE,
    /**
     * True only for the native synthetic fail-closed placeholder
     * (P0-4). Never parsed from projection JSON, so a client cannot
     * label its own policy synthetic to dodge the ratchet.
     */
    val synthetic: Boolean = false,
) {
    /**
     * Authoritative now (OS-01): derived only from the server-time
     * anchor + monotonic clock. Null = time authority unavailable
     * (no anchor yet, or reboot since last sync) — enforcement then
     * FAILS CLOSED. The wall clock is never consulted.
     */
    fun effectiveNowMs(context: Context): Long? = effectiveNowMs(
        serverTimeAnchor,
        SystemClock.elapsedRealtime(),
        AuthoritativeTime.bootCount(context),
    )

    /** Signed but no trustworthy time: keep everything locked. The
     *  synthetic placeholder (P0-4) is always fail-closed, even though
     *  it may carry the surviving anchor record for expiry proof. */
    fun timeFailClosed(context: Context): Boolean =
        signed && (synthetic || effectiveNowMs(context) == null)

    fun isExpiredAt(nowMs: Long): Boolean =
        contractEndEpochMs > 0 && nowMs >= contractEndEpochMs

    /** Expiry is judged on authoritative time; unknown time never expires. */
    fun isExpired(context: Context): Boolean =
        effectiveNowMs(context)?.let { isExpiredAt(it) } ?: false

    private fun nowMinute(context: Context): Int? =
        effectiveNowMs(context)?.let { minuteOfDay(contractCalendar(timezoneId, it)) }

    fun inBlockWindow(context: Context): BlockWindow? {
        if (timeFailClosed(context)) {
            return BlockWindow(0, 0, "Time sync required")
        }
        val minute = nowMinute(context) ?: return null
        return blockWindows.firstOrNull { it.contains(minute) }
    }

    /** Custom lock active now: everything except emergency
     *  calls/contacts shielded, notifications silent (Nur). */
    fun customLockActive(context: Context): Boolean {
        if (!signed || customLockEndEpochMs <= 0L) return false
        if (timeFailClosed(context)) return true
        val now = effectiveNowMs(context) ?: return true
        return now < customLockEndEpochMs
    }

    fun customLockRemainingMs(context: Context): Long {
        val now = effectiveNowMs(context) ?: return 0L
        return (customLockEndEpochMs - now).coerceAtLeast(0L)
    }

    /** Study session live now. Fail-closed time = no permission:
     *  unknown time never grants YouTube. */
    fun studyModeActive(context: Context): Boolean {
        if (!signed || studyModeEndEpochMs <= 0L) return false
        if (customLockActive(context)) return false
        // Night lock overrides a study session running into it
        // (the short grace does not revive study either).
        if (nightLockActive(context)) return false
        val now = effectiveNowMs(context) ?: return false
        return now < studyModeEndEpochMs
    }

    /** Key unlock live now (Nur): this lock session only. The
     *  encrypted blob is merged in, so a key spent on the shield
     *  counts before Dart re-syncs. Unknown time grants nothing.
     *  Prayer/anchor lock always wins: a key spent before prayer
     *  never opens the prayer lock itself. */
    fun keyUnlockActive(context: Context): Boolean {
        if (!emergencyKeyAllowedForWindowKind(
                activeLockedWindow(context)?.kind,
            )
        ) {
            return false
        }
        if (!EmergencyKeys.unlockActive(context, this)) return false
        // A key spent before tonight cancels only that earlier
        // session: it never opens tonight's night lock. A key
        // spent during the night lock itself may cancel it.
        if (nightLockActive(context)) {
            val now = effectiveNowMs(context) ?: return false
            val lastUse = EmergencyKeys.mergedState(context, this)
                .useEpochsMs.maxOrNull() ?: return false
            if (lastUse <
                NightLock.sessionStartEpochMs(timezoneId, now)
            ) {
                return false
            }
        }
        return true
    }

    /** Night lock (Nur) active now: 12:30–3:00 AM contract
     *  time. Fail-closed time is already a locked window, so
     *  unknown time never claims night either way. */
    fun nightLockActive(context: Context): Boolean {
        if (!signed || synthetic) return false
        val minute = nowMinute(context) ?: return false
        return minute in nightLockStartMinute until nightLockEndMinute
    }

    /** The one short night grace is live (Nur). Opens only
     *  the night lock; prayer/custom/other rules still stand. */
    fun nightGraceActive(context: Context): Boolean =
        nightLockActive(context) &&
            NightLockState.graceActive(context, this)

    fun inNotificationBlockWindow(context: Context): Boolean {
        // Key unlock: notifications behave normally for the
        // unlocked session. Emergency path was never blocked.
        if (keyUnlockActive(context)) return false
        if (customLockActive(context)) return true
        // Night lock: silent until 3:00 AM. During the short
        // grace the normal notification windows still decide
        // (default Night 10 PM–6 AM stays silent, inbox keeps
        // them); emergency/bank/alarm always come through.
        if (nightLockActive(context) && !nightGraceActive(context)) {
            return true
        }
        // Study mode: notifications stay silent for the session.
        if (studyModeActive(context)) return true
        if (timeFailClosed(context)) return true
        val minute = nowMinute(context) ?: return false
        return notificationBlockWindows.any { it.contains(minute) }
    }

    /** Active anchor/deep-work locked window right now, if any.
     *  Fail-closed time counts as a locked window (OS-01). */
    fun activeLockedWindow(context: Context): LockedWindow? {
        if (timeFailClosed(context)) {
            return LockedWindow(
                0, 0, "Time sync required — open Military Proton", "anchor",
            )
        }
        val minute = nowMinute(context) ?: return null
        // OS-11: windows roll forward day after day when Dart is absent
        // (same minutes; anchor drift over days is the documented
        // limit) instead of expiring after the sync day.
        val nowMs = effectiveNowMs(context) ?: return null
        val today = contractDayAt(contractStartEpochMs, timezoneId, nowMs)
        val rolled = rolledLockedWindows(lockedWindows, contractDay, today)
        // Prayer/deep-work first: an anchor window overlapping
        // the night keeps prayer rules (no key, no grace).
        rolled.firstOrNull { it.contains(minute) }?.let { return it }
        // Night lock (Nur) 12:30–3:00 AM, unless the one
        // short grace is live. Grace opens only this window.
        if (nightLockActive(context) && !nightGraceActive(context)) {
            return LockedWindow(
                nightLockStartMinute, nightLockEndMinute,
                "Night", "night",
            )
        }
        return null
    }

    /**
     * The one definition behind Dart `blockingActive`: signed, unexpired,
     * and (locked window now, OR blocked apps in a block window, OR
     * notification window, OR gaming cap used up).
     */
    fun blockingActive(context: Context): Boolean {
        if (!signed || isExpired(context)) return false
        if (keyUnlockActive(context)) return false
        if (customLockActive(context)) return true
        if (activeLockedWindow(context) != null) return true
        if (blockedPackages.isNotEmpty() && inBlockWindow(context) != null) return true
        if (inNotificationBlockWindow(context)) return true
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
                    else EmergencyContact(o.optString("name"), phone, o.optString("package"))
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
                contractStartEpochMs = root.optLong("contractStartEpochMs", 0L),
                contractEndEpochMs = root.optLong("contractEndEpochMs", 0L),
                timezoneId = root.optString("timezoneId"),
                strictness = root.optInt("strictness", 0),
                blockedPackages = ProtectedPackages.strip(strings("blockedPackages")),
                gamingPackages = ProtectedPackages.strip(strings("gamingPackages")),
                whitelistPackages = ProtectedPackages.strip(strings("whitelistPackages")),
                blockWindows = block,
                notificationBlockWindows = if (notif.isEmpty()) block else notif,
                lockedWindows = locked("lockedWindows"),
                gamingDailyLimitMinutes = daily,
                // v1 projections have no weekly cap: default to 7x daily
                // so the weekly rule never loosens the daily one.
                gamingWeeklyLimitMinutes =
                    root.optInt("gamingWeeklyLimitMinutes", daily * 7)
                        .coerceIn(0, daily * 7),
                blockShortVideo = root.optBoolean("blockShortVideo", false),
                scrollPlan = root.optString("scrollPlan", "blockAll")
                    .takeIf { it in setOf("curious", "oneReel", "blockAll") }
                    ?: "blockAll",
                blockedWebsites = strings("blockedWebsites")
                    .mapNotNull { WebsiteBlock.normalize(it) }.toSet(),
                unlockTask = root.optString("unlockTask", "none")
                    .takeIf { it in setOf("none", "math", "sentence") }
                    ?: "none",
                // Unknown values parse to the hard block, never
                // to a delay the contract did not sign.
                delaySeconds = root.optInt("delaySeconds", 0)
                    .takeIf { it in setOf(0, 10, 30, 60) } ?: 0,
                reelsDailyLimit = root.optInt("reelsDailyLimit", 0)
                    .coerceAtLeast(0),
                socialDailyLimitMinutes =
                    root.optInt("socialDailyLimitMinutes", 0)
                        .coerceAtLeast(0),
                emergencyContacts = contacts("emergencyContacts"),
                customLockEndEpochMs = root.optLong("customLockEndEpochMs", 0L),
                studyModeEndEpochMs = root.optLong("studyModeEndEpochMs", 0L),
                keysUsed = root.optInt("keysUsed", 0),
                keyUseEpochsMs = root.optJSONArray("keyUseEpochsMs")
                    ?.let { arr ->
                        (0 until arr.length())
                            .map { arr.optLong(it, 0L) }
                            .filter { it > 0L }
                            .sorted()
                    } ?: emptyList(),
                keyUnlockUntilEpochMs =
                    root.optLong("keyUnlockUntilEpochMs", 0L),
                nightLockStartMinute = root.optInt(
                    "nightLockStartMinute", NightLock.START_MINUTE,
                ),
                nightLockEndMinute = root.optInt(
                    "nightLockEndMinute", NightLock.END_MINUTE,
                ),
                serverTimeAnchor = root.optJSONObject("serverTimeAnchor")?.let { a ->
                    ServerTimeAnchor(
                        serverEpochMs = a.optLong("serverEpochMs", 0L),
                        monotonicMs = a.optLong("monotonicMs", -1L),
                        bootCount = a.optInt("bootCount", -1),
                    )
                },
            )
        } catch (_: Exception) {
            null
        }
    }
}

/**
 * Authoritative-time helpers (OS-01): monotonic clock + boot count.
 * Wall-clock time is never an enforcement input.
 */
object AuthoritativeTime {
    fun monotonicNowMs(): Long = SystemClock.elapsedRealtime()

    fun bootCount(context: Context): Int = try {
        Settings.Global.getInt(
            context.contentResolver, Settings.Global.BOOT_COUNT, -1,
        )
    } catch (_: Exception) {
        -1
    }
}

/** Native policy state exposed to Dart (OS-05/UI-04). */
data class PolicyState(
    val signedPolicyPresent: Boolean,
    val policyCorrupt: Boolean,
    val restoreRequired: Boolean,
)

/**
 * Policy persistence: app-private files, AES-256-GCM encrypted with an
 * Android Keystore key (see PolicyCrypto), atomic writes.
 *  - `contract.json` — full Dart contract JSON (restart restore).
 *  - `policy.json` — native enforcement projection services read with
 *    no Flutter engine running.
 *  - `signed_marker.json` — separate signed marker (contractId + end)
 *    written on every signed save. If the policy file is corrupted or
 *    undecryptable but the marker survives, the state is
 *    restoreRequired (fail closed, tamper recorded) — never silently
 *    "no contract" (OS-05). Clear-storage deletes the marker too; that
 *    is an honest platform limit, covered by the Dart restore gate +
 *    server contract on next login.
 *  - `time_anchor.json` — server-time anchor stamped natively at save
 *    (monotonic reading + boot count), so reboot invalidates it.
 *
 * Ratchet (OS-02): an unsigned document can never overwrite a signed
 * one, a signed contract can never be cleared, and a signed->signed
 * update must be tightening-or-equal per [policyWeakeningViolations]
 * or it is rejected outright.
 */
object PolicyStore {
    @Volatile
    private var lastGood: Policy? = null

    // OS-16: decrypted-policy cache. load() stats the files (cheap)
    // and only re-reads/decrypts/parses when mtime/length changed, so
    // the accessibility hot path never decrypts per event.
    @Volatile private var cachedPolicy: Policy? = null
    @Volatile private var cachedPolicyMtime: Long = -1L
    @Volatile private var cachedPolicyLength: Long = -1L
    @Volatile private var cachedAnchorMtime: Long = -1L

    private fun invalidateCache() {
        cachedPolicy = null
        cachedPolicyMtime = -1L
        cachedPolicyLength = -1L
        cachedAnchorMtime = -1L
    }

    private fun contractFile(context: Context) = File(context.filesDir, "contract.json")
    private fun policyFile(context: Context) = File(context.filesDir, "policy.json")
    private fun markerFile(context: Context) =
        File(context.filesDir, "signed_marker.json")
    private fun anchorFile(context: Context) =
        File(context.filesDir, "time_anchor.json")
    private fun guardFile(context: Context) =
        File(context.filesDir, "time_guard.json")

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

    /**
     * Stamp the candidate's server-time anchor with the native monotonic
     * reading + boot count at save time, guaranteeing the pair is in one
     * clock domain even if Dart's monotonic value came from elsewhere.
     * Server epoch is Dart's verified fetch; the stamp delay is seconds.
     */
    private fun stampAnchor(context: Context, policy: Policy): Policy {
        val anchor = policy.serverTimeAnchor?.takeIf { it.isValid } ?: return policy
        return policy.copy(
            serverTimeAnchor = anchor.copy(
                monotonicMs = AuthoritativeTime.monotonicNowMs(),
                bootCount = AuthoritativeTime.bootCount(context),
            ),
        )
    }

    private fun writeMarkerAndAnchor(
        context: Context,
        policy: Policy,
        guardState: TimeAnchorGuardState?,
    ) {
        if (policy.signed && !policy.synthetic) {
            val contacts = JSONArray()
            for (contact in policy.emergencyContacts) {
                contacts.put(
                    JSONObject()
                        .put("phone", contact.phone)
                        .put("package", contact.pkg),
                )
            }
            writeEncrypted(
                markerFile(context),
                JSONObject()
                    .put("contractId", policy.contractId)
                    .put("contractStartEpochMs", policy.contractStartEpochMs)
                    .put("contractEndEpochMs", policy.contractEndEpochMs)
                    .put("emergencyContacts", contacts)
                    .toString(),
            )
        }
        policy.serverTimeAnchor?.takeIf { it.isValid }?.let { anchor ->
            writeEncrypted(
                anchorFile(context),
                JSONObject()
                    .put("serverEpochMs", anchor.serverEpochMs)
                    .put("monotonicMs", anchor.monotonicMs)
                    .put("bootCount", anchor.bootCount)
                    .toString(),
            )
        }
        if (guardState != null) writeGuardState(context, guardState)
    }

    /** P0-2 persisted guard state (encrypted, survives reboot). */
    private fun readGuardState(context: Context): TimeAnchorGuardState {
        val raw = readDecrypted(guardFile(context)) ?: return TimeAnchorGuardState()
        return try {
            val o = JSONObject(raw)
            TimeAnchorGuardState(
                lastEffectiveEpochMs = o.optLong("lastEffectiveEpochMs", 0L),
                cumulativeAccelerationMs =
                    o.optLong("cumulativeAccelerationMs", 0L),
                lastServerEpochMs = o.optLong("lastServerEpochMs", 0L),
                lastMonotonicMs = o.optLong("lastMonotonicMs", -1L),
                lastBootCount = o.optInt("lastBootCount", -1),
            )
        } catch (_: Exception) {
            TimeAnchorGuardState()
        }
    }

    private fun writeGuardState(context: Context, state: TimeAnchorGuardState) {
        writeEncrypted(
            guardFile(context),
            JSONObject()
                .put("lastEffectiveEpochMs", state.lastEffectiveEpochMs)
                .put("cumulativeAccelerationMs", state.cumulativeAccelerationMs)
                .put("lastServerEpochMs", state.lastServerEpochMs)
                .put("lastMonotonicMs", state.lastMonotonicMs)
                .put("lastBootCount", state.lastBootCount)
                .toString(),
        )
    }

    /**
     * Persist the greatest authoritative time observed (P0-2), called
     * by the periodic worker — not on the accessibility hot path.
     */
    fun touchTimeGuard(context: Context) {
        val policy = load(context) ?: return
        val effective = policy.effectiveNowMs(context) ?: return
        val state = readGuardState(context)
        val observed = observeEffectiveTime(state, effective)
        if (observed != state) writeGuardState(context, observed)
    }

    private fun readAnchorRecord(context: Context): ServerTimeAnchor? {
        val raw = readDecrypted(anchorFile(context)) ?: return null
        return try {
            val o = JSONObject(raw)
            ServerTimeAnchor(
                serverEpochMs = o.optLong("serverEpochMs", 0L),
                monotonicMs = o.optLong("monotonicMs", -1L),
                bootCount = o.optInt("bootCount", -1),
            ).takeIf { it.isValid }
        } catch (_: Exception) {
            null
        }
    }

    private fun markerContractId(context: Context): String? {
        val raw = readDecrypted(markerFile(context)) ?: return null
        return try {
            JSONObject(raw).optString("contractId").takeIf { it.isNotBlank() }
        } catch (_: Exception) {
            null
        }
    }

    private fun markerContractEndEpochMs(context: Context): Long {
        val raw = readDecrypted(markerFile(context)) ?: return 0L
        return try {
            JSONObject(raw).optLong("contractEndEpochMs", 0L)
        } catch (_: Exception) {
            0L
        }
    }

    private fun markerContractStartEpochMs(context: Context): Long {
        val raw = readDecrypted(markerFile(context)) ?: return 0L
        return try {
            JSONObject(raw).optLong("contractStartEpochMs", 0L)
        } catch (_: Exception) {
            0L
        }
    }

    /** Emergency-contact (phone, package) pairs locked in the marker
     *  at signing (P0-3); null for pre-Wave-2.1 markers without them. */
    private fun markerEmergencyContacts(
        context: Context,
    ): List<EmergencyContact>? {
        val raw = readDecrypted(markerFile(context)) ?: return null
        return try {
            val arr = JSONObject(raw).optJSONArray("emergencyContacts")
                ?: return null
            (0 until arr.length()).mapNotNull { i ->
                val o = arr.optJSONObject(i) ?: return@mapNotNull null
                val phone = o.optString("phone")
                if (phone.isBlank()) null
                else EmergencyContact("", phone, o.optString("package"))
            }
        } catch (_: Exception) {
            null
        }
    }

    /** Authoritative proof the marked contract has ended (P0-4). */
    private fun provenExpired(context: Context): Boolean {
        val markerEnd = markerContractEndEpochMs(context)
        if (markerEnd <= 0L) return false
        val provenNow = effectiveNowMs(
            readAnchorRecord(context),
            AuthoritativeTime.monotonicNowMs(),
            AuthoritativeTime.bootCount(context),
        ) ?: return false
        return provenNow >= markerEnd
    }

    /**
     * Synthetic fail-closed policy for cold start with a signed marker
     * but unreadable policy (OS-05): signed, no time anchor (so
     * timeFailClosed shields every non-whitelisted app), identity from
     * the marker so the ratchet gate only accepts restoring the same
     * contract. Whitelist (dialer/emergency/alarm/SMS/own app) still
     * wins, so the user can always open the app and restore.
     */
    private fun failClosedPolicy(context: Context): Policy = Policy(
        signed = true,
        contractId = markerContractId(context).orEmpty(),
        contractDay = 0,
        anchorName = "",
        contractStartEpochMs = markerContractStartEpochMs(context),
        contractEndEpochMs = markerContractEndEpochMs(context),
        timezoneId = "",
        strictness = 0,
        blockedPackages = emptySet(),
        gamingPackages = emptySet(),
        whitelistPackages = emptySet(),
        blockWindows = emptyList(),
        notificationBlockWindows = emptyList(),
        lockedWindows = emptyList(),
        gamingDailyLimitMinutes = 0,
        gamingWeeklyLimitMinutes = 0,
        blockShortVideo = false,
        emergencyContacts = markerEmergencyContacts(context).orEmpty(),
        serverTimeAnchor = readAnchorRecord(context),
        synthetic = true,
    )

    fun signedMarkerPresent(context: Context): Boolean =
        markerFile(context).exists()

    private data class GateResult(
        val policy: Policy,
        val guardState: TimeAnchorGuardState?,
    )

    /**
     * Gate every save through the native ratchet + time-anchor guard.
     * Returns the stamped candidate and guard state to persist, or
     * null to reject.
     */
    private fun ratchetGate(context: Context, parsed: Policy): GateResult? {
        var candidate = stampAnchor(context, parsed)
        val current = load(context)
        var guardState = readGuardState(context)
        if (!guardState.hasAnchor) {
            // Seed from the surviving stamped anchor record so deleting
            // or corrupting the guard file cannot reset the budget.
            val seed = current?.serverTimeAnchor?.takeIf { it.isValid }
                ?: readAnchorRecord(context)
            if (seed != null) {
                guardState = TimeAnchorGuardState(
                    lastEffectiveEpochMs = seed.serverEpochMs,
                    cumulativeAccelerationMs = 0L,
                    lastServerEpochMs = seed.serverEpochMs,
                    lastMonotonicMs = seed.monotonicMs,
                    lastBootCount = seed.bootCount,
                )
            }
        }
        // Observe authoritative time from the current policy so a
        // rewind below what enforcement already saw is caught (P0-2).
        if (current != null && !current.synthetic) {
            current.effectiveNowMs(context)?.let { effective ->
                guardState = observeEffectiveTime(guardState, effective)
            }
        }
        val candidateAnchor = candidate.serverTimeAnchor
        val anchorIsNew = candidateAnchor != null && candidateAnchor.isValid &&
            candidateAnchor.serverEpochMs > guardState.lastServerEpochMs
        if (candidateAnchor != null && candidateAnchor.isValid && anchorIsNew) {
            val decision = evaluateTimeAnchor(
                candidate = candidateAnchor,
                state = guardState,
                wallClockMs = System.currentTimeMillis(),
                contractStartEpochMs = candidate.contractStartEpochMs,
                contractEndEpochMs = candidate.contractEndEpochMs,
            )
            if (!decision.accepted) return null
            guardState = decision.state
        } else {
            val currentAnchor = current?.serverTimeAnchor
            if (currentAnchor != null && currentAnchor.isValid &&
                (candidateAnchor == null || !candidateAnchor.isValid ||
                    candidateAnchor.serverEpochMs <=
                    currentAnchor.serverEpochMs)
            ) {
                // Stale/re-sent anchor must not rewind effective time:
                // keep the existing stamped anchor (no new acceleration).
                candidate = candidate.copy(
                    serverTimeAnchor = currentAnchor,
                )
            }
        }
        if (current != null && current.signed) {
            // Includes synthetic current (P0-4): policyWeakeningViolations
            // treats synthetic as a non-baseline and always accepts the
            // genuine same-contract restore.
            if (policyWeakeningViolations(current, candidate).isNotEmpty()) {
                return null
            }
            return GateResult(candidate, guardState)
        }
        if (signedMarkerPresent(context) && !provenExpired(context)) {
            // Policy unreadable but a signed contract existed (OS-05):
            // only a signed restore of the SAME contract may proceed,
            // with the marker-locked emergency contacts (P0-3).
            if (!candidate.signed) return null
            val markerId = markerContractId(context)
            if (markerId != null && candidate.contractId != markerId) {
                return null
            }
            val markerContacts = markerEmergencyContacts(context)
            if (markerContacts != null &&
                markerContacts.map { it.phone to it.pkg }.toSet() !=
                candidate.emergencyContacts.map { it.phone to it.pkg }.toSet()
            ) {
                return null
            }
        }
        return GateResult(candidate, guardState)
    }

    fun save(
        context: Context, contractJson: String, nativeJson: String, signed: Boolean,
    ): Boolean {
        val parsed = Policy.parse(nativeJson) ?: return false
        if (parsed.signed != signed) return false
        val gate = ratchetGate(context, parsed) ?: return false
        val candidate = gate.policy
        if (!writeEncrypted(policyFile(context), nativeJson)) return false
        if (!writeEncrypted(contractFile(context), contractJson)) return false
        writeMarkerAndAnchor(context, candidate, gate.guardState)
        invalidateCache()
        lastGood = candidate
        return true
    }

    fun saveNative(context: Context, nativeJson: String): Boolean {
        val parsed = Policy.parse(nativeJson) ?: return false
        val gate = ratchetGate(context, parsed) ?: return false
        val candidate = gate.policy
        if (!writeEncrypted(policyFile(context), nativeJson)) return false
        writeMarkerAndAnchor(context, candidate, gate.guardState)
        invalidateCache()
        lastGood = candidate
        return true
    }

    fun loadJson(context: Context): String? = readDecrypted(contractFile(context))

    private fun loadFromDisk(context: Context): Policy? {
        val parsed = readDecrypted(policyFile(context))?.let { Policy.parse(it) }
            ?: return null
        // The natively stamped anchor record wins over the projection's
        // copy (it carries the boot count from save time).
        val record = readAnchorRecord(context)
        return if (record != null) parsed.copy(serverTimeAnchor = record)
        else parsed
    }

    fun load(context: Context): Policy? {
        val policyF = policyFile(context)
        val anchorF = anchorFile(context)
        val hit = cachedPolicy
        if (hit != null && policyCacheValid(
                cachedPolicyMtime, cachedPolicyLength, cachedAnchorMtime,
                policyF.lastModified(), policyF.length(),
                anchorF.lastModified(),
            )
        ) {
            return hit
        }
        val parsed = loadFromDisk(context)
        if (parsed != null) {
            cachedPolicy = parsed
            cachedPolicyMtime = policyF.lastModified()
            cachedPolicyLength = policyF.length()
            cachedAnchorMtime = anchorF.lastModified()
        }
        if (parsed != null) {
            lastGood = parsed
            return parsed
        }
        if (policyFile(context).exists() || signedMarkerPresent(context)) {
            // Corrupt/unreadable signed policy (OS-05): record tamper
            // once per corruption episode and keep enforcing the last
            // good policy in this process. On cold start lastGood is
            // null and services fail closed via policyState() +
            // restoreRequired instead of silently unlocking.
            // If the stamped time anchor still proves the contract has
            // ended, corruption after expiry must not re-lock the phone.
            if (provenExpired(context)) {
                return null
            }
            recordCorruptionTamperOnce(context)
            return lastGood ?: failClosedPolicy(context)
        }
        return null
    }

    private fun recordCorruptionTamperOnce(context: Context) {
        val prefs = context.getSharedPreferences(
            "military_proton_state", Context.MODE_PRIVATE,
        )
        val fingerprint = "${markerContractId(context)}:" +
            "${policyFile(context).lastModified()}:${policyFile(context).length()}"
        if (prefs.getString("corrupt_tamper_for", null) == fingerprint) return
        prefs.edit().putString("corrupt_tamper_for", fingerprint).apply()
        TamperQueue.recordForce(
            context, TamperKind.FORCE_STOP_SUSPECTED,
            "signed policy unreadable; restore required",
        )
    }

    /** OS-05 state for Dart: distinguish no-contract from corrupt-signed. */
    fun policyState(context: Context): PolicyState {
        val marker = signedMarkerPresent(context)
        val readable = loadFromDisk(context) != null
        val expired = provenExpired(context)
        val signedPresent = (marker && !expired) ||
            load(context)?.signed == true
        return PolicyState(
            signedPolicyPresent = signedPresent,
            policyCorrupt = marker && !readable && !expired,
            restoreRequired =
                isRestoreRequired(marker, readable) && !expired,
        )
    }

    fun isSignedPolicyStored(context: Context): Boolean =
        load(context)?.signed == true || signedMarkerPresent(context)

    fun clearDraftOnly(context: Context): Boolean {
        val current = load(context)
        val expired = provenExpired(context)
        if (!expired &&
            ((current != null && current.signed) ||
                signedMarkerPresent(context))
        ) {
            return false
        }
        lastGood = null
        invalidateCache()
        val contractDeleted = contractFile(context).delete() || !contractFile(context).exists()
        val policyDeleted = policyFile(context).delete() || !policyFile(context).exists()
        anchorFile(context).delete()
        if (expired) {
            // P0-4: a proven-expired contract must not brick signing
            // the next one; marker/guard reset only on expiry proof.
            markerFile(context).delete()
            guardFile(context).delete()
        }
        return contractDeleted && policyDeleted
    }

    /** Encrypted named blob (session, day records, sync queue, device
     *  id) — same Keystore AES-GCM store as the policy; one encryption
     *  path only. */
    fun saveBlob(context: Context, name: String, json: String): Boolean =
        writeEncrypted(File(context.filesDir, "$name.json"), json)

    fun loadBlob(context: Context, name: String): String? =
        readDecrypted(File(context.filesDir, "$name.json"))

    /** Blob mtime for cache validity checks (hot path). */
    fun blobLastModified(context: Context, name: String): Long =
        File(context.filesDir, "$name.json").lastModified()

    fun deleteBlob(context: Context, name: String): Boolean {
        val f = File(context.filesDir, "$name.json")
        return f.delete() || !f.exists()
    }
}

/**
 * Safety whitelist — always wins over every block rule (OS-15):
 * own app, OEM clock/alarm + dialer + emergency packages
 * (OemSafetyPackages: Samsung/Xiaomi/Oppo/Vivo/OnePlus/Huawei/
 * Transsion/stock), system UI, default SMS/RCS handler (bank OTPs),
 * resolved dialer, user whitelistPackages, and any package an
 * emergency contact explicitly names. Bank-app push OTPs are NOT
 * distinguishable from marketing pushes by package alone; the bank
 * app must be in the sign-time whitelistPackages (ratchet-locked) —
 * documented, not silently claimed. Dialer/SMS resolution is cached
 * (OS-16) so the hot path does no PackageManager IPC per event.
 * System essentials (Settings, dialer, clock, SMS, launcher,
 * System UI, installer) are always whitelisted and can never be
 * in a user list (Nur): blocking them could trap the user.
 */
object Whitelist {
    @Volatile private var cachedDialer: String? = null
    @Volatile private var cachedSms: String? = null
    @Volatile private var cachedLauncher: String? = null
    @Volatile private var resolvedAtMs: Long = 0L

    private fun refreshResolves(context: Context) {
        val now = System.currentTimeMillis()
        if (now - resolvedAtMs < 60_000L && resolvedAtMs != 0L) return
        resolvedAtMs = now
        cachedSms = try {
            Telephony.Sms.getDefaultSmsPackage(context)
        } catch (_: Exception) {
            null
        }
        cachedDialer = try {
            context.packageManager
                .resolveActivity(Intent(Intent.ACTION_DIAL), 0)
                ?.activityInfo?.packageName
        } catch (_: Exception) {
            null
        }
        cachedLauncher = try {
            context.packageManager.resolveActivity(
                Intent(Intent.ACTION_MAIN)
                    .addCategory(Intent.CATEGORY_HOME),
                0,
            )?.activityInfo?.packageName
        } catch (_: Exception) {
            null
        }
    }

    fun isWhitelisted(context: Context, policy: Policy, pkg: String): Boolean {
        if (pkg == context.packageName) return true
        if (ProtectedPackages.isProtected(pkg)) return true
        // Recovery valve (Nur audit): when the signed policy is
        // unreadable (synthetic fail-closed), Settings, the
        // launcher and the package installer stay open so the
        // user can always reach App info and uninstall. A
        // readable signed lock still shields Settings.
        if (policy.synthetic && isRecoveryPackage(context, pkg)) {
            return true
        }
        if (pkg == "com.android.systemui") return true
        if (OemSafetyPackages.isSafetyPackage(pkg)) return true
        if (pkg in policy.whitelistPackages) return true
        if (policy.emergencyContacts.any { it.pkg.isNotBlank() && it.pkg == pkg }) {
            return true
        }
        refreshResolves(context)
        if (pkg == cachedSms || pkg == cachedDialer || pkg == cachedLauncher) return true
        // RCS/SMS handler that is not the default SMS app still carries
        // OTPs on some OEMs; honour known messaging packages only when
        // they are the resolved default (above) — blanket-whitelisting
        // every messaging app would open a chat bypass.
        return false
    }

    /** Custom-lock whitelist: emergency path ONLY — dialer, default
     *  SMS (OTP), OEM safety (call/alarm UI). User whitelist apps and
     *  emergency-contact apps do NOT open during a custom lock. */
    fun isCustomLockWhitelisted(context: Context, pkg: String): Boolean {
        if (pkg == context.packageName) return true
        if (ProtectedPackages.isProtected(pkg)) return true
        if (pkg == "com.android.systemui") return true
        if (OemSafetyPackages.isSafetyPackage(pkg)) return true
        refreshResolves(context)
        return pkg == cachedSms || pkg == cachedDialer
    }

    private fun isRecoveryPackage(context: Context, pkg: String): Boolean {
        if (pkg == "com.android.settings" ||
            pkg == "com.android.packageinstaller" ||
            pkg == "com.google.android.packageinstaller"
        ) {
            return true
        }
        refreshResolves(context)
        return pkg == cachedLauncher
    }

    /** System packages whose call/alarm category is trusted (OS-12). */
    fun isTrustedCategoryPackage(context: Context, pkg: String): Boolean =
        pkg == "android" || pkg == "com.android.systemui" ||
            OemSafetyPackages.isSafetyPackage(pkg) ||
            pkg == context.packageName
}
