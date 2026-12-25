package com.military.proton

import java.util.Calendar
import java.util.TimeZone

/**
 * Pure enforcement logic: no Android framework types, so every rule here
 * is unit-testable on the JVM (android/app/src/test). The Android services
 * are thin adapters over these functions — one definition of each rule.
 *
 * Minutes are minutes-of-day (0..1439) in the contract timezone, end
 * exclusive. start == end is the full day; end < start wraps midnight.
 */
data class BlockWindow(val startMinute: Int, val endMinute: Int, val label: String) {
    fun contains(minuteOfDay: Int): Boolean = windowContains(startMinute, endMinute, minuteOfDay)
}

fun windowContains(startMinute: Int, endMinute: Int, minuteOfDay: Int): Boolean =
    if (startMinute == endMinute) true // full-day window
    else if (startMinute < endMinute) minuteOfDay in startMinute until endMinute
    else minuteOfDay >= startMinute || minuteOfDay < endMinute

/** A locked anchor / deep-work / gaming-cap window for today (Dart recomputes daily). */
data class LockedWindow(
    val startMinute: Int,
    val endMinute: Int,
    val label: String,
    val kind: String, // anchor | deep_work | gaming_cap
) {
    fun contains(minuteOfDay: Int): Boolean = windowContains(startMinute, endMinute, minuteOfDay)
}

/** Prayer/anchor lock can never be opened with a key (Nur).
 *  Keys work only on custom, deep-work and blocked-app locks
 *  (no active locked window, or a deep-work window). */
fun emergencyKeyAllowedForWindowKind(kind: String?): Boolean =
    kind != "anchor"

/**
 * Delay-to-open (idea adapted from Nudge's delay-to-open;
 * original code): 0 = hard block, 10/30/60 = breathing/hold
 * countdown on the shield, then one short session.
 * Ratchet: a hard block can never become a delay, and a signed
 * delay can only rise.
 */
object DelayPlan {
    val OPTIONS: Set<Int> = setOf(0, 10, 30, 60)
    const val SESSION_MINUTES: Int = 5

    fun weakened(oldSeconds: Int, newSeconds: Int): Boolean =
        (oldSeconds == 0 && newSeconds != 0) ||
            (oldSeconds > 0 && newSeconds < oldSeconds)

    /**
     * Delay-open is ONLY for plain blocked-app entry. Locked
     * windows of every kind (prayer/anchor, deep work, my lock
     * time, night), the custom-lock session, a used-up social
     * cap and a used-up gaming cap never delay-open.
     */
    fun eligible(
        delaySeconds: Int,
        packageBlocked: Boolean,
        customLockActive: Boolean,
        lockedWindowKind: String?,
        socialCapExceeded: Boolean,
        gamingCapExceeded: Boolean,
    ): Boolean =
        delaySeconds > 0 && packageBlocked && !customLockActive &&
            lockedWindowKind == null && !socialCapExceeded &&
            !gamingCapExceeded
}

/**
 * Night lock (Nur): phone locked 12:30 AM–3:00 AM contract time
 * every night. Not a total trap: after repeated tries in one
 * night the user may take ONE short grace, shown with a small
 * round clock on screen, then the lock returns by itself. No
 * emergency key is needed or spent; emergency calls are always
 * free; prayer/Fajr after 3:00 AM is unaffected.
 *
 * The grace is a secret, adaptive allowance (Nur): mentioned
 * nowhere in UI copy, docs, About or onboarding, and never a
 * fixed time. Rare use earns more; regular use shrinks it:
 *  - no use in the last 7 days: 7 minutes
 *  - last use 3+ days ago: 5 minutes
 *  - used within the last 3 days: 3 minutes
 *  - 3+ uses in the last 7 days: 1 minute
 */
object NightLock {
    const val START_MINUTE: Int = 30 // 12:30 AM
    const val END_MINUTE: Int = 180 // 3:00 AM
    const val ATTEMPTS_FOR_GRACE: Int = 3
    /** Tries closer together than this count as one try, so one
     *  burst of accessibility events cannot farm the grace. */
    const val ATTEMPT_DEBOUNCE_MS: Long = 10_000L
    private const val DAY_MS: Long = 86_400_000L

    fun activeAtMinute(minuteOfDay: Int): Boolean =
        minuteOfDay in START_MINUTE until END_MINUTE

    /** Epoch of tonight's 12:30 AM start: the session identity.
     *  Attempts/grace reset when this changes (next night). */
    fun sessionStartEpochMs(timezoneId: String, nowMs: Long): Long =
        dayStartEpochMs(timezoneId, nowMs) + START_MINUTE * 60_000L

    fun sessionEndEpochMs(timezoneId: String, nowMs: Long): Long =
        dayStartEpochMs(timezoneId, nowMs) + END_MINUTE * 60_000L

    /** Adaptive grace length from past use epochs (Nur). */
    fun graceDurationMs(useEpochsMs: List<Long>, nowMs: Long): Long {
        val recent = useEpochsMs.filter { it in (nowMs - 7 * DAY_MS) until nowMs }
        val lastUse = useEpochsMs.maxOrNull()
        val minutes = when {
            recent.size >= 3 -> 1L
            lastUse == null || lastUse <= nowMs - 7 * DAY_MS -> 7L
            lastUse <= nowMs - 3 * DAY_MS -> 5L
            else -> 3L
        }
        return minutes * 60_000L
    }

    /** Grace end: adaptive length, never past the 3:00 AM end. */
    fun graceUntilEpochMs(
        timezoneId: String,
        nowMs: Long,
        useEpochsMs: List<Long>,
    ): Long = minOf(
        nowMs + graceDurationMs(useEpochsMs, nowMs),
        sessionEndEpochMs(timezoneId, nowMs),
    )

    fun graceOffered(
        attempts: Int,
        graceUsedThisSession: Boolean,
    ): Boolean = attempts >= ATTEMPTS_FOR_GRACE && !graceUsedThisSession
}

fun minuteOfDay(now: Calendar): Int =
    now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)

/** Calendar in the contract timezone (falls back to device zone if unknown). */
fun contractCalendar(timezoneId: String, epochMs: Long): Calendar {
    val zone = try {
        if (timezoneId.isBlank()) TimeZone.getDefault() else TimeZone.getTimeZone(timezoneId)
    } catch (_: Exception) {
        TimeZone.getDefault()
    }
    return Calendar.getInstance(zone).apply { timeInMillis = epochMs }
}

/** Epoch ms of local midnight (contract timezone) for the day containing [epochMs]. */
fun dayStartEpochMs(timezoneId: String, epochMs: Long): Long {
    val cal = contractCalendar(timezoneId, epochMs)
    cal.set(Calendar.HOUR_OF_DAY, 0)
    cal.set(Calendar.MINUTE, 0)
    cal.set(Calendar.SECOND, 0)
    cal.set(Calendar.MILLISECOND, 0)
    return cal.timeInMillis
}

/** Epoch ms of the next local midnight (contract timezone):
 *  the end of the contract day containing [epochMs]. */
fun contractDayEndEpochMs(timezoneId: String, epochMs: Long): Long {
    val cal = contractCalendar(timezoneId, epochMs)
    cal.set(Calendar.HOUR_OF_DAY, 0)
    cal.set(Calendar.MINUTE, 0)
    cal.set(Calendar.SECOND, 0)
    cal.set(Calendar.MILLISECOND, 0)
    cal.add(Calendar.DAY_OF_YEAR, 1)
    return cal.timeInMillis
}

/** Epoch ms of Monday 00:00 (ISO week start, contract timezone). */
fun weekStartEpochMs(timezoneId: String, epochMs: Long): Long {
    val cal = contractCalendar(timezoneId, epochMs)
    cal.set(Calendar.HOUR_OF_DAY, 0)
    cal.set(Calendar.MINUTE, 0)
    cal.set(Calendar.SECOND, 0)
    cal.set(Calendar.MILLISECOND, 0)
    // Calendar.DAY_OF_WEEK: Sunday=1 .. Saturday=7. Days since Monday:
    val sinceMonday = (cal.get(Calendar.DAY_OF_WEEK) + 5) % 7
    cal.add(Calendar.DAY_OF_YEAR, -sinceMonday)
    return cal.timeInMillis
}

/**
 * Gaming cap evaluation. A cap of 0 means fully blocked, not unlimited.
 * At 100% of either cap, gaming is locked for the remainder of the
 * day (daily) or week (weekly) — usage only grows, so this never
 * un-locks inside the period.
 */
data class CapState(val dailyExceeded: Boolean, val weeklyExceeded: Boolean) {
    val exceeded: Boolean get() = dailyExceeded || weeklyExceeded
}

fun evaluateGamingCaps(
    minutesToday: Int,
    minutesWeek: Int,
    dailyLimitMinutes: Int,
    weeklyLimitMinutes: Int,
): CapState = CapState(
    dailyExceeded = minutesToday >= dailyLimitMinutes,
    weeklyExceeded = minutesWeek >= weeklyLimitMinutes,
)

/**
 * Short-video surface registry: ONE table for Reels/Shorts interception
 * inside hybrid apps. Heuristic by design — surfaces are matched on the
 * accessibility event's class name / content description, never on screen
 * text content. App updates can rename surfaces; a miss means the surface
 * is not shielded (the app itself can still be fully blocked), a false
 * positive shields one screen of an otherwise allowed app. Documented in
 * docs for store review.
 */
data class ShortVideoSurface(
    val packageName: String,
    val label: String,
    val classNameHints: List<String>,
    val descriptionHints: List<String>,
)

object ShortVideoRegistry {
    // Browser packages: only strong multi-word / URL description hints
    // below, never a bare "Shorts"/"Reels" word, to limit false
    // positives from page titles. Limit: browsers expose only the
    // window class + content description to us (never page text/URL
    // reliably), so a Shorts/Reels page whose description carries no
    // such hint will be missed; blocking the browser app itself, or a
    // locked/custom window (which shields browsers too), is the only
    // complete cover.
    private val browserPackages: List<String> = listOf(
        "com.android.chrome",
        "com.chrome.beta",
        "com.brave.browser",
        "org.mozilla.firefox",
        "com.sec.android.app.sbrowser", // Samsung Internet
        "com.opera.browser",
        "com.opera.mini.native",
        "com.microsoft.emmx", // Edge
    )
    private val browserDescriptionHints: List<String> = listOf(
        "youtube.com/shorts",
        "youtube shorts",
        "#shorts",
        "facebook.com/reel",
        "facebook reels",
        "instagram.com/reels",
        "instagram reels",
        "tiktok.com",
        "tiktok - make your day",
    )

    val surfaces: List<ShortVideoSurface> = listOf(
        ShortVideoSurface(
            "com.google.android.youtube", "YouTube Shorts",
            // Class-name only: a bare "Shorts" content description is
            // also the bottom-tab / home-shelf label, so description-
            // only matching shielded YouTube home (false positive).
            // Tradeoff: a Shorts player whose class name carries no
            // Shorts/ReelWatch hint is now missed.
            listOf("ReelWatch", "ShortsPlayer", "ReelPlayer", "ShortsActivity"),
            listOf("youtube shorts", "#shorts", "shorts player"),
        ),
        ShortVideoSurface(
            // YouTube Go.
            "com.google.android.apps.youtube.mango", "YouTube Shorts",
            listOf("ReelWatch", "ShortsPlayer", "ReelPlayer", "ShortsActivity"),
            listOf("youtube shorts", "#shorts", "shorts player"),
        ),
        ShortVideoSurface(
            "com.instagram.android", "Instagram Reels",
            listOf("Reels", "Clips"),
            listOf("Reels"),
        ),
        ShortVideoSurface(
            "com.instagram.lite", "Instagram Reels",
            listOf("Reels", "Clips"),
            listOf("Reels"),
        ),
        ShortVideoSurface(
            "com.facebook.katana", "Facebook Reels",
            listOf("Reels", "VideoHome"),
            listOf("Reels"),
        ),
        ShortVideoSurface(
            "com.facebook.lite", "Facebook Reels",
            listOf("Reels", "VideoHome"),
            listOf("Reels"),
        ),
        ShortVideoSurface(
            "com.zhiliaoapp.musically", "TikTok",
            listOf(""), // the whole app is a short-video surface
            listOf(""),
        ),
        ShortVideoSurface(
            "com.ss.android.ugc.trill", "TikTok",
            listOf(""),
            listOf(""),
        ),
        ShortVideoSurface(
            // TikTok Lite.
            "com.zhiliaoapp.musically.go", "TikTok",
            listOf(""),
            listOf(""),
        ),
        ShortVideoSurface(
            // X / Twitter: long video watching stays allowed;
            // only a Reels-labelled surface shields. Class/desc
            // hints are narrow on purpose — media-viewer classes
            // would also catch the long videos Nur wants allowed.
            "com.twitter.android", "X Reels",
            listOf("Reels"),
            listOf("Reels"),
        ),
        ShortVideoSurface(
            "com.snapchat.android", "Snapchat Spotlight",
            listOf("Spotlight"),
            listOf("Spotlight"),
        ),
    ) + browserPackages.map { pkg ->
        ShortVideoSurface(
            pkg, "Short video in browser",
            emptyList(),
            browserDescriptionHints,
        )
    }

    /**
     * Returns the matched surface label, or null. Empty hint lists in the
     * registry mean "every surface of this package" only when BOTH lists
     * are the single empty-string marker (whole-app surfaces); a truly
     * empty list means that signal never matches (browser class names,
     * YouTube descriptions).
     */
    fun match(packageName: String, className: String?, contentDescription: String?): String? {
        val surface = surfaces.firstOrNull { it.packageName == packageName } ?: return null
        if (surface.classNameHints.all { it.isEmpty() } &&
            surface.descriptionHints.all { it.isEmpty() }
        ) return surface.label
        val cls = className.orEmpty()
        val desc = contentDescription.orEmpty()
        val classHit = surface.classNameHints.any { it.isNotEmpty() && cls.contains(it, true) }
        val descHit = surface.descriptionHints.any {
            it.isNotEmpty() && desc.contains(it, true)
        }
        return if (classHit || descHit) surface.label else null
    }
}

/**
 * View-id short-video detection (idea adapted from Curbox's
 * accessibility approach; original registry/code): hybrid apps
 * name their Reels/Shorts player views with internal ids (e.g.
 * Instagram's clips viewer pager). Event class/description alone
 * misses players whose class is generic, so the service also
 * scans node view-ids (ids only, never text) in feed apps.
 * Ids are narrow player fragments, never tab/shelf ids, so a
 * passive Reels tab on home cannot shield. App updates can
 * rename ids; class/description + feed-scroll guards remain.
 */
object ShortVideoViewIds {
    private val fragments: Map<String, List<String>> = mapOf(
        "com.instagram.android" to listOf(
            "clips_viewer", "reels_viewer", "reel_viewer",
        ),
        "com.instagram.lite" to listOf(
            "clips_viewer", "reels_viewer", "reel_viewer",
        ),
        "com.facebook.katana" to listOf(
            "reels_viewer", "reel_viewer", "video_reels_player",
        ),
        "com.facebook.lite" to listOf(
            "reels_viewer", "reel_viewer", "video_reels_player",
        ),
        "com.google.android.youtube" to listOf(
            "reel_player", "shorts_player", "reel_watch_player",
        ),
        "com.google.android.apps.youtube.mango" to listOf(
            "reel_player", "shorts_player", "reel_watch_player",
        ),
        "com.twitter.android" to listOf("immersive_reels_player"),
        "com.snapchat.android" to listOf("spotlight_player"),
    )
    private val labels: Map<String, String> = mapOf(
        "com.instagram.android" to "Instagram Reels",
        "com.instagram.lite" to "Instagram Reels",
        "com.facebook.katana" to "Facebook Reels",
        "com.facebook.lite" to "Facebook Reels",
        "com.google.android.youtube" to "YouTube Shorts",
        "com.google.android.apps.youtube.mango" to "YouTube Shorts",
        "com.twitter.android" to "X Reels",
        "com.snapchat.android" to "Snapchat Spotlight",
    )

    /** Surface label when [viewId] names a short-video player. */
    fun match(packageName: String, viewId: String?): String? {
        val id = viewId?.lowercase().orEmpty()
        if (id.isBlank()) return null
        val hits = fragments[packageName] ?: return null
        return if (hits.any { id.contains(it) }) {
            labels[packageName]
        } else {
            null
        }
    }
}

/**
 * Feed-scroll guard (Nur): Facebook must stay enterable so the user
 * can reach Messenger (which has no Reels), but feed scrolling is
 * the addiction loop. Entry and taps are allowed; repeated scroll
 * events in a feed app shield with "open Messenger directly".
 * Messenger packages are never feed-blocked (only shielded if the
 * user put them in the blocked list themselves).
 * Limit: TYPE_VIEW_SCROLLED is OEM/app dependent — some builds
 * throttle or never emit it (notificationTimeout also coalesces),
 * and a slow single-scroll read can stay under the threshold.
 */
object FeedScrollGuard {
    val feedPackages: Set<String> = setOf(
        "com.facebook.katana",
        "com.facebook.lite",
        "com.instagram.android",
        "com.instagram.lite",
        // YouTube home-feed scrolling is the same loop (Nur);
        // entry grace, scroll-kick, Shorts surface still shields.
        "com.google.android.youtube",
        "com.google.android.apps.youtube.mango",
        // X / Twitter (Nur): enter and watch long video, but
        // feed/reels scrolling is the same loop — scroll-kick.
        "com.twitter.android",
    )
    val messengerPackages: Set<String> = setOf(
        "com.facebook.orca",
        "com.facebook.mlite",
    )
    const val SCROLL_LIMIT: Int = 3
    const val WINDOW_MS: Long = 30_000L
    // YouTube home feed (Nur device): staying/scrolling home
    // kicked out at once. One fling emits several scroll
    // events, so 3-in-30s fired on a single swipe. YouTube
    // home now needs many separate scrolls over a longer
    // window; Shorts surface/view-id/tap still shield at
    // once, and Study mode keeps the strict 3-in-30s rule.
    const val YOUTUBE_SCROLL_LIMIT: Int = 10
    const val YOUTUBE_WINDOW_MS: Long = 120_000L
    // One swipe = one counted guard scroll (event bursts from
    // a single fling must not trip the limit alone).
    const val MIN_SCROLL_GAP_MS: Long = 800L
    fun reasonFor(packageName: String): String =
        if (packageName.startsWith("com.facebook.")) {
            "Feed scrolling is blocked. Go back and open Messenger directly."
        } else {
            "Feed scrolling is blocked by your contract."
        }

    private val scrollTimes = mutableMapOf<String, MutableList<Long>>()

    /** True when this scroll crosses the limit and must shield.
     *  [strict] (Study mode) keeps 3-in-30s even on YouTube. */
    fun recordScroll(
        packageName: String,
        nowMs: Long,
        strict: Boolean = false,
    ): Boolean {
        if (packageName !in feedPackages) return false
        val youtube = packageName in StudyMode.youtubePackages
        val limit = if (youtube && !strict) {
            YOUTUBE_SCROLL_LIMIT
        } else {
            SCROLL_LIMIT
        }
        val window = if (youtube && !strict) {
            YOUTUBE_WINDOW_MS
        } else {
            WINDOW_MS
        }
        val times = scrollTimes.getOrPut(packageName) { mutableListOf() }
        times.removeAll { nowMs - it > window }
        // Burst from one fling: ignore events too close to the
        // last counted scroll.
        if (times.isNotEmpty() &&
            nowMs - times.last() < MIN_SCROLL_GAP_MS
        ) {
            return false
        }
        times.add(nowMs)
        if (times.size >= limit) {
            times.clear()
            return true
        }
        return false
    }

    fun reset(packageName: String) {
        scrollTimes.remove(packageName)
    }
}

/**
 * Study mode (Nur): people study on YouTube, not only scroll.
 * One timed session where YouTube entry and video watching are
 * allowed even when YouTube is in the blocked list. Shorts and
 * feed scrolling stay blocked (enforced in the service), other
 * blocked apps stay blocked, and locked / custom-lock windows
 * override the session. It is a permission, not a lock: ending
 * early is always allowed.
 */
object StudyMode {
    val youtubePackages: Set<String> = setOf(
        "com.google.android.youtube",
        "com.google.android.apps.youtube.mango", // YouTube Go
    )
    const val MAX_MINUTES: Long = 90L

    fun isYouTube(packageName: String): Boolean =
        packageName in youtubePackages
}

/**
 * Reels/Shorts tab tap (Nur): tapping the Reels/Shorts section
 * must bring the block screen at once, like opening a blocked
 * app — no scroll needed. Only CLICK events count, and only an
 * exact Reels/Shorts content description (or a class name that
 * is exactly the tab surface), so a passive bottom-tab label or
 * home shelf merely being visible never shields (the earlier
 * false positive). Window-content changes still go through
 * [ShortVideoRegistry] class hints as before.
 */
object ShortVideoTapGuard {
    private val tapLabels: Map<String, String> = mapOf(
        "com.google.android.youtube" to "YouTube Shorts",
        "com.google.android.apps.youtube.mango" to "YouTube Shorts",
        "com.instagram.android" to "Instagram Reels",
        "com.instagram.lite" to "Instagram Reels",
        "com.facebook.katana" to "Facebook Reels",
        "com.facebook.lite" to "Facebook Reels",
        "com.twitter.android" to "X Reels",
    )

    /** Label to shield with, or null when this click is not a
     *  Reels/Shorts tab tap. */
    fun matchTap(
        packageName: String,
        className: String?,
        contentDescription: String?,
    ): String? {
        val label = tapLabels[packageName] ?: return null
        val desc = contentDescription.orEmpty().trim()
        if (desc.equals("Reels", true) || desc.equals("Shorts", true)) {
            return label
        }
        // Some builds put the tab name in the class name of the
        // clicked view instead of a description. Exact segment
        // match only — a substring would catch passive containers.
        val cls = className.orEmpty()
        val lastSegment = cls.substringAfterLast('.')
        if (lastSegment.equals("Reels", true) ||
            lastSegment.equals("Shorts", true) ||
            lastSegment.equals("Clips", true)
        ) {
            return label
        }
        return null
    }
}

/** Tamper event kinds synced to daily_logs.bypass_attempts via Dart. */
object TamperKind {
    const val CLOCK_TAMPER = "clock_tamper"
    const val TIMEZONE_CHANGE = "timezone_change"
    const val PERMISSION_REVOKED = "permission_revoked"
    const val FORCE_STOP_SUSPECTED = "force_stop_suspected"
}

data class TamperEvent(
    val kind: String,
    val detectedAtEpochMs: Long,
    val detail: String,
) {
    /** One JSON object per line; manual escaping keeps this JVM-pure. */
    fun toJsonLine(): String =
        "{\"kind\":\"${escape(kind)}\",\"detectedAtEpochMs\":$detectedAtEpochMs," +
            "\"detail\":\"${escape(detail)}\"}"

    companion object {
        fun parseLine(line: String): TamperEvent? {
            val kind = stringField(line, "kind") ?: return null
            val at = longField(line, "detectedAtEpochMs") ?: return null
            val detail = stringField(line, "detail") ?: ""
            return TamperEvent(kind, at, detail)
        }

        private fun escape(value: String): String = buildString {
            for (ch in value) {
                when (ch) {
                    '"' -> append("\\\"")
                    '\\' -> append("\\\\")
                    '\n' -> append("\\n")
                    '\r' -> append("\\r")
                    '\t' -> append("\\t")
                    else -> if (ch < ' ') append("\\u%04x".format(ch.code)) else append(ch)
                }
            }
        }

        private fun stringField(json: String, key: String): String? {
            val marker = "\"$key\":\""
            val start = json.indexOf(marker)
            if (start < 0) return null
            val out = StringBuilder()
            var i = start + marker.length
            while (i < json.length) {
                val ch = json[i]
                if (ch == '\\' && i + 1 < json.length) {
                    when (val next = json[i + 1]) {
                        'n' -> out.append('\n')
                        'r' -> out.append('\r')
                        't' -> out.append('\t')
                        'u' -> {
                            if (i + 5 < json.length) {
                                json.substring(i + 2, i + 6).toIntOrNull(16)
                                    ?.let { out.append(it.toChar()) }
                                i += 4
                            }
                        }
                        else -> out.append(next)
                    }
                    i += 2
                } else if (ch == '"') {
                    return out.toString()
                } else {
                    out.append(ch)
                    i++
                }
            }
            return null
        }

        private fun longField(json: String, key: String): Long? {
            val marker = "\"$key\":"
            val start = json.indexOf(marker)
            if (start < 0) return null
            var i = start + marker.length
            val out = StringBuilder()
            while (i < json.length && (json[i].isDigit() || json[i] == '-')) {
                out.append(json[i])
                i++
            }
            return out.toString().toLongOrNull()
        }
    }
}

/**
 * Authoritative time anchor (OS-01): a verified server timestamp paired
 * with the device monotonic clock at sync time. Effective now is derived
 * ONLY from this pair — the wall clock is never consulted for
 * enforcement, so changing the device clock cannot unlock anything.
 *
 * [bootCount] is captured natively at save time (Settings.Global
 * BOOT_COUNT; -1 = unknown). After a reboot the monotonic clock resets,
 * so a stored anchor from a previous boot is invalid: effective time is
 * unknown and enforcement FAILS CLOSED (locked) until Dart re-syncs
 * server time. The app itself is always whitelisted, so the user can
 * always open it to re-sync; emergency/dialer/alarm whitelist also wins.
 */
data class ServerTimeAnchor(
    val serverEpochMs: Long,
    val monotonicMs: Long,
    val bootCount: Int = -1,
) {
    val isValid: Boolean get() = serverEpochMs > 0 && monotonicMs >= 0
}

/**
 * Effective epoch ms from [anchor] at monotonic reading [monotonicNowMs]
 * in boot [bootCountNow], or null when time authority is unavailable
 * (no anchor, boot changed, or monotonic clock went backwards = reboot).
 * Null means FAIL CLOSED for a signed contract — never fall back to the
 * wall clock.
 */
fun effectiveNowMs(
    anchor: ServerTimeAnchor?,
    monotonicNowMs: Long,
    bootCountNow: Int,
): Long? {
    if (anchor == null || !anchor.isValid) return null
    if (anchor.bootCount >= 0 && bootCountNow >= 0 &&
        anchor.bootCount != bootCountNow
    ) return null
    if (monotonicNowMs < anchor.monotonicMs) return null
    return anchor.serverEpochMs + (monotonicNowMs - anchor.monotonicMs)
}

/** Maximum total server-time acceleration ever accepted (P0-2). */
const val TIME_ANCHOR_TOLERANCE_MS: Long = 300_000L

/**
 * Persisted anti-forgery state for server-time anchors (P0-2).
 *
 * [lastEffectiveEpochMs] is the greatest authoritative time ever
 * observed; [cumulativeAccelerationMs] is the total amount by which
 * accepted anchors have ever run ahead of monotonic elapsed time.
 * Both survive saves and reboots (encrypted store), so the 300s slack
 * cannot be re-spent on every save or after every reboot to walk the
 * contract clock forwards in small steps.
 */
data class TimeAnchorGuardState(
    val lastEffectiveEpochMs: Long = 0L,
    val cumulativeAccelerationMs: Long = 0L,
    val lastServerEpochMs: Long = 0L,
    val lastMonotonicMs: Long = -1L,
    val lastBootCount: Int = -1,
) {
    val hasAnchor: Boolean get() = lastServerEpochMs > 0L
}

data class TimeAnchorDecision(
    val accepted: Boolean,
    val state: TimeAnchorGuardState,
    val violations: List<String>,
)

/** Record an authoritative-time observation (never moves backwards). */
fun observeEffectiveTime(
    state: TimeAnchorGuardState,
    effectiveEpochMs: Long,
): TimeAnchorGuardState =
    if (effectiveEpochMs > state.lastEffectiveEpochMs) {
        state.copy(lastEffectiveEpochMs = effectiveEpochMs)
    } else {
        state
    }

/**
 * Validate a candidate server-time anchor (already stamped with the
 * native monotonic reading + boot count) against persisted guard
 * [state] and the device [wallClockMs] (P0-2):
 *  - server time more than 300s ahead of the wall clock is a future
 *    forgery and is rejected;
 *  - server time more than 300s behind the greatest authoritative
 *    time ever observed is a rewind and is rejected;
 *  - forward acceleration beyond monotonic elapsed time is charged
 *    against a single cumulative 300s budget persisted across saves
 *    AND reboots. Across a reboot the only provable elapsed time is
 *    the current boot's uptime, so a jump larger than uptime plus the
 *    remaining budget is rejected (fail closed; a long powered-off
 *    period therefore needs the restore path, never a silent unlock);
 *  - the FIRST anchor is additionally bounded by the contract
 *    start/end and must agree with the wall clock within 300s, so a
 *    forged first sync cannot start the contract clock at expiry.
 */
fun evaluateTimeAnchor(
    candidate: ServerTimeAnchor,
    state: TimeAnchorGuardState,
    wallClockMs: Long,
    contractStartEpochMs: Long,
    contractEndEpochMs: Long,
): TimeAnchorDecision {
    val violations = mutableListOf<String>()
    if (!candidate.isValid) {
        return TimeAnchorDecision(
            false, state, listOf("server time anchor invalid"),
        )
    }
    if (candidate.serverEpochMs > wallClockMs + TIME_ANCHOR_TOLERANCE_MS) {
        violations += "server time anchor ahead of wall clock"
    }
    if (state.lastEffectiveEpochMs > 0L &&
        candidate.serverEpochMs <
        state.lastEffectiveEpochMs - TIME_ANCHOR_TOLERANCE_MS
    ) {
        violations += "server time anchor rewinds authoritative time"
    }
    var accelerationMs = 0L
    if (!state.hasAnchor) {
        // First anchor: bounded by contract start/end + wall clock.
        if (kotlin.math.abs(candidate.serverEpochMs - wallClockMs) >
            TIME_ANCHOR_TOLERANCE_MS
        ) {
            violations += "first server time anchor disagrees with wall clock"
        }
        if (contractStartEpochMs > 0L &&
            candidate.serverEpochMs <
            contractStartEpochMs - TIME_ANCHOR_TOLERANCE_MS
        ) {
            violations += "first server time anchor before contract start"
        }
        if (contractEndEpochMs > 0L &&
            candidate.serverEpochMs >
            contractEndEpochMs + TIME_ANCHOR_TOLERANCE_MS
        ) {
            violations += "first server time anchor after contract end"
        }
    } else {
        val sameBoot = candidate.monotonicMs >= state.lastMonotonicMs &&
            (candidate.bootCount < 0 || state.lastBootCount < 0 ||
                candidate.bootCount == state.lastBootCount)
        val expectedEpochMs = if (sameBoot) {
            state.lastServerEpochMs +
                (candidate.monotonicMs - state.lastMonotonicMs)
        } else {
            // Reboot: provable elapsed time is this boot's uptime only.
            maxOf(state.lastEffectiveEpochMs, state.lastServerEpochMs) +
                candidate.monotonicMs
        }
        accelerationMs =
            maxOf(0L, candidate.serverEpochMs - expectedEpochMs)
        if (state.cumulativeAccelerationMs + accelerationMs >
            TIME_ANCHOR_TOLERANCE_MS
        ) {
            violations += "server time anchor acceleration budget exceeded"
        }
    }
    if (violations.isNotEmpty()) {
        return TimeAnchorDecision(false, state, violations)
    }
    return TimeAnchorDecision(
        accepted = true,
        state = TimeAnchorGuardState(
            lastEffectiveEpochMs = maxOf(
                state.lastEffectiveEpochMs, candidate.serverEpochMs,
            ),
            cumulativeAccelerationMs =
                state.cumulativeAccelerationMs + accelerationMs,
            lastServerEpochMs = candidate.serverEpochMs,
            lastMonotonicMs = candidate.monotonicMs,
            lastBootCount = candidate.bootCount,
        ),
        violations = emptyList(),
    )
}

/** Minute coverage of [windows] over the 1440-minute circle. */
fun windowCoverage(windows: List<BlockWindow>): BooleanArray {
    val covered = BooleanArray(1440)
    for (window in windows) {
        for (minute in 0 until 1440) {
            if (window.contains(minute)) covered[minute] = true
        }
    }
    return covered
}

/** True when every minute covered by [old] is also covered by [new]. */
fun windowsCover(old: List<BlockWindow>, new: List<BlockWindow>): Boolean {
    val oldCoverage = windowCoverage(old)
    val newCoverage = windowCoverage(new)
    return (0 until 1440).all { !oldCoverage[it] || newCoverage[it] }
}

fun lockedWindowsCover(
    old: List<LockedWindow>,
    new: List<LockedWindow>,
): Boolean = windowsCover(
    old.map { BlockWindow(it.startMinute, it.endMinute, it.label) },
    new.map { BlockWindow(it.startMinute, it.endMinute, it.label) },
)

/**
 * Native one-way ratchet (OS-02): violations if replacing signed [old]
 * with [new] would weaken enforcement in any way. Empty = tightening or
 * equal, accepted. This is the OS-layer mirror of the server ratchet —
 * a modified/buggy client cannot talk the native layer into weaker
 * rules even if it bypasses Dart and the API.
 *
 * lockedWindows are recomputed daily by Dart (anchor drift), so their
 * coverage is only enforced within the same contract day; a contract
 * day going backwards is itself a violation. The server-time anchor
 * may not be removed, moved backwards, or jumped forwards faster than
 * monotonic time actually elapsed (same boot) — that would skip lock
 * windows or fake expiry.
 */
fun policyWeakeningViolations(old: Policy, new: Policy): List<String> {
    if (!old.signed) return emptyList()
    val violations = mutableListOf<String>()
    if (!new.signed) violations += "signed contract replaced by unsigned"
    if (new.synthetic) violations += "synthetic policy cannot replace a policy"
    if (old.contractId.isNotBlank() && new.contractId != old.contractId) {
        violations += "contractId changed"
    }
    if (old.synthetic) {
        // P0-4: the synthetic fail-closed policy is a lock placeholder,
        // never a ratchet baseline. Restoring the genuine signed policy
        // for the SAME contract is always accepted (its caps/windows
        // are not compared against the synthetic zeros); identity and
        // signedness above are the only checks. Time-anchor forgery is
        // still gated separately by evaluateTimeAnchor.
        return violations
    }
    if (!new.blockedPackages.containsAll(old.blockedPackages)) {
        violations += "blocked package removed"
    }
    if (!new.gamingPackages.containsAll(old.gamingPackages)) {
        violations += "gaming package removed"
    }
    if (!old.whitelistPackages.containsAll(new.whitelistPackages)) {
        violations += "whitelist package added"
    }
    // Emergency contacts are safety, not lock (owner decision):
    // numbers may change after signing, still max 2, two different
    // people, valid phones. The P0-3 injection guard stays: a
    // contact may not name a NEW package (a named package is
    // whitelisted), so editing numbers can never whitelist an app.
    val oldContactPkgs = old.emergencyContacts.map { it.pkg }.toSet()
    val newContactDigits = new.emergencyContacts.map {
        it.phone.filter { ch -> ch.isDigit() }
    }
    val contactsValid = new.emergencyContacts.size <= 2 &&
        newContactDigits.toSet().size == newContactDigits.size &&
        new.emergencyContacts.all { contact ->
            contact.pkg in oldContactPkgs &&
                contact.phone.trim().matches(Regex("""\+?[0-9][0-9 \-]{5,18}""")) &&
                contact.phone.count { it.isDigit() } in 7..15
        }
    if (!contactsValid) {
        violations += "emergency contacts invalid or package injection"
    }
    if (!windowsCover(old.blockWindows, new.blockWindows)) {
        violations += "block window shortened or removed"
    }
    if (!windowsCover(old.notificationBlockWindows, new.notificationBlockWindows)) {
        violations += "notification block window shortened or removed"
    }
    // OS-02 residuals: a contract-day increment is only believable up
    // to the authoritative date derived from the candidate anchor, and
    // locked windows may only be erased/recomputed when that
    // authoritative day is exactly the claimed new day.
    val authoritativeDay = new.serverTimeAnchor
        ?.takeIf { it.isValid }
        ?.let {
            contractDayAt(
                new.contractStartEpochMs, new.timezoneId, it.serverEpochMs,
            )
        }
    if (new.contractDay < old.contractDay) {
        violations += "contract day moved backwards"
    }
    if (new.contractDay > old.contractDay &&
        (authoritativeDay == null || new.contractDay > authoritativeDay)
    ) {
        violations += "contract day ahead of authoritative date"
    }
    val dayIncrementProven = new.contractDay > old.contractDay &&
        authoritativeDay == new.contractDay
    if (!dayIncrementProven &&
        !lockedWindowsCover(old.lockedWindows, new.lockedWindows)
    ) {
        violations += "locked window shortened or removed"
    }
    if (new.gamingDailyLimitMinutes > old.gamingDailyLimitMinutes) {
        violations += "daily gaming cap raised"
    }
    if (new.gamingWeeklyLimitMinutes > old.gamingWeeklyLimitMinutes) {
        violations += "weekly gaming cap raised"
    }
    if (old.blockShortVideo && !new.blockShortVideo) {
        violations += "short-video block disabled"
    }
    fun planRank(p: String) = when (p) {
        "curious" -> 0; "oneReel" -> 1; else -> 2
    }
    if (planRank(new.scrollPlan) < planRank(old.scrollPlan)) {
        violations += "scroll plan weakened"
    }
    if (!new.blockedWebsites.containsAll(old.blockedWebsites)) {
        violations += "blocked website removed"
    }
    fun taskRank(t: String) = when (t) {
        "math" -> 1; "sentence" -> 2; else -> 0
    }
    if (taskRank(new.unlockTask) < taskRank(old.unlockTask)) {
        violations += "unlock task weakened"
    }
    if (DelayPlan.weakened(old.delaySeconds, new.delaySeconds)) {
        violations += "delay-to-open weakened"
    }
    // Daily reels cap: 0 = no cap; raising/removing weakens.
    if (old.reelsDailyLimit > 0 &&
        (new.reelsDailyLimit == 0 ||
            new.reelsDailyLimit > old.reelsDailyLimit)
    ) {
        violations += "daily reels limit raised"
    }
    if (old.socialDailyLimitMinutes > 0 &&
        (new.socialDailyLimitMinutes == 0 ||
            new.socialDailyLimitMinutes > old.socialDailyLimitMinutes)
    ) {
        violations += "social daily limit raised"
    }
    if (old.contractStartEpochMs > 0 &&
        new.contractStartEpochMs != old.contractStartEpochMs
    ) {
        violations += "contract start changed"
    }
    if (old.contractEndEpochMs > 0 && new.contractEndEpochMs < old.contractEndEpochMs) {
        violations += "contract end moved earlier"
    }
    // OS-02 residual: end may not be pushed later than start + 90 days
    // (+1 day boundary slack) — a later end would silently extend the
    // lock, an earlier-than-start end would fake expiry.
    val startForEnd = when {
        new.contractStartEpochMs > 0 -> new.contractStartEpochMs
        else -> old.contractStartEpochMs
    }
    if (startForEnd > 0 &&
        new.contractEndEpochMs > startForEnd + 91L * 86_400_000L
    ) {
        violations += "contract end beyond start plus 90 days"
    }
    // Custom lock tighten-only: while the old lock is still running
    // (judged on the candidate anchor time), its end may only move
    // later — never shorten or cancel.
    val anchorNow = new.serverTimeAnchor
        ?.takeIf { it.isValid }?.serverEpochMs ?: 0L
    if (old.customLockEndEpochMs > anchorNow &&
        new.customLockEndEpochMs < old.customLockEndEpochMs
    ) {
        violations += "custom lock shortened or cancelled"
    }
    // Safety cap: a newly authored custom lock runs at most
    // 24 hours, so no typo or forged projection bricks the phone.
    if (anchorNow > 0 &&
        new.customLockEndEpochMs > old.customLockEndEpochMs &&
        new.customLockEndEpochMs > anchorNow + 86_400_000L
    ) {
        violations += "custom lock longer than 24 hours"
    }
    // Study mode is a permission, so ending/shortening is allowed,
    // but a session may never be authored longer than 90 minutes
    // past the candidate anchor time — no permanent YouTube pass.
    if (anchorNow > 0 &&
        new.studyModeEndEpochMs > anchorNow + StudyMode.MAX_MINUTES * 60_000L
    ) {
        violations += "study mode session longer than 90 minutes"
    }
    // Emergency keys (Nur): keysUsed only ever increases, by at
    // most one per save, never past 3 for the 90 days; the audit
    // epochs only grow; a live unlock may only appear
    // or extend together with a newly spent key, and it cancels
    // only the current lock session — never past that session's
    // end (custom-lock end, or the end of the contract day for
    // deep-work/blocked-app sessions, both within a day).
    if (new.keysUsed < old.keysUsed) {
        violations += "emergency keys refilled"
    }
    if (new.keysUsed > old.keysUsed + 1) {
        violations += "emergency keys spent more than one at a time"
    }
    if (new.keysUsed > EmergencyKeys.MAX_TOTAL) {
        violations += "emergency keys beyond contract bound"
    }
    if (new.keyUseEpochsMs.size != new.keysUsed ||
        !new.keyUseEpochsMs.containsAll(old.keyUseEpochsMs)
    ) {
        violations += "emergency key audit trail shrank"
    }
    // One key per week: a newly spent key must sit at least
    // 7 days after the previous use.
    val previousUse = old.keyUseEpochsMs.maxOrNull()
    val newestUse = new.keyUseEpochsMs.maxOrNull()
    if (new.keysUsed > old.keysUsed && previousUse != null &&
        newestUse != null &&
        newestUse < previousUse + EmergencyKeys.COOLDOWN_MS
    ) {
        violations += "emergency keys spent within one week"
    }
    if (anchorNow > 0 &&
        new.keyUnlockUntilEpochMs >
        maxOf(new.customLockEndEpochMs, anchorNow + 86_400_000L)
    ) {
        violations += "key unlock past this lock session"
    }
    if (new.keyUnlockUntilEpochMs > old.keyUnlockUntilEpochMs &&
        new.keysUsed == old.keysUsed &&
        anchorNow > 0 && new.keyUnlockUntilEpochMs > anchorNow
    ) {
        violations += "key unlock extended without spending a key"
    }
    // Night lock (Nur) is fixed 12:30 AM–3:00 AM for the whole
    // contract: a projection may not move or shrink it.
    if (new.nightLockStartMinute != NightLock.START_MINUTE ||
        new.nightLockEndMinute != NightLock.END_MINUTE
    ) {
        violations += "night lock window changed"
    }
    if (new.strictness < old.strictness) {
        violations += "strictness lowered"
    }
    if (old.timezoneId.isNotBlank() && new.timezoneId != old.timezoneId) {
        violations += "contract timezone changed"
    }
    val oldAnchor = old.serverTimeAnchor
    val newAnchor = new.serverTimeAnchor
    if (oldAnchor != null && oldAnchor.isValid) {
        if (newAnchor == null || !newAnchor.isValid) {
            violations += "server time anchor removed"
        } else {
            if (newAnchor.serverEpochMs < oldAnchor.serverEpochMs - TIME_ANCHOR_TOLERANCE_MS) {
                violations += "server time anchor moved backwards"
            }
            // Same boot (monotonic still advancing): server time may not
            // advance faster than real elapsed time (+3 min fetch slack).
            if (newAnchor.monotonicMs >= oldAnchor.monotonicMs) {
                val elapsed = newAnchor.monotonicMs - oldAnchor.monotonicMs
                if (newAnchor.serverEpochMs >
                    oldAnchor.serverEpochMs + elapsed + TIME_ANCHOR_TOLERANCE_MS
                ) {
                    violations += "server time anchor jumped forwards"
                }
            }
        }
    }
    return violations
}

fun isPolicyTighteningOrEqual(old: Policy, new: Policy): Boolean =
    policyWeakeningViolations(old, new).isEmpty()

/**
 * Gaming caps with usage-access state (OS-04): if usage access was
 * revoked mid-contract, usage cannot be proven under the cap, so the
 * cap is treated as EXCEEDED (fail closed) — revoking the permission
 * locks gaming instead of unlocking it.
 */
fun evaluateGamingCapsWithAccess(
    hasUsageAccess: Boolean,
    minutesToday: Int,
    minutesWeek: Int,
    dailyLimitMinutes: Int,
    weeklyLimitMinutes: Int,
): CapState = if (!hasUsageAccess) {
    CapState(dailyExceeded = true, weeklyExceeded = true)
} else {
    evaluateGamingCaps(
        minutesToday, minutesWeek, dailyLimitMinutes, weeklyLimitMinutes,
    )
}

/**
 * Signed-marker / corrupt-policy resolution (OS-05): a signed marker
 * with an unreadable policy means restore is required — never treat it
 * as "no contract" and never drop into fresh onboarding.
 */
fun isRestoreRequired(signedMarkerPresent: Boolean, policyReadable: Boolean): Boolean =
    signedMarkerPresent && !policyReadable

/**
 * Permission-revocation tamper dedupe (OS-04): record once per
 * revocation episode, not on every worker sweep. [previouslyRevoked]
 * is the persisted set from the last sweep; returns the permissions
 * that newly entered the revoked state.
 */
fun newlyRevokedPermissions(
    previouslyRevoked: Set<String>,
    currentlyRevoked: Set<String>,
): Set<String> = currentlyRevoked - previouslyRevoked

/**
 * Policy cache validity (OS-16): the decrypted policy is cached in
 * memory and only re-read/re-decrypted when the policy or anchor file
 * actually changed (mtime or length). The accessibility hot path then
 * costs two stat calls, not a file read + AES-GCM decrypt + JSON parse
 * per event.
 */
fun policyCacheValid(
    cachedPolicyMtime: Long,
    cachedPolicyLength: Long,
    cachedAnchorMtime: Long,
    policyMtime: Long,
    policyLength: Long,
    anchorMtime: Long,
): Boolean = cachedPolicyMtime == policyMtime &&
    cachedPolicyLength == policyLength &&
    cachedAnchorMtime == anchorMtime

/**
 * Tamper episode dedupe for ALL kinds (OS-17): the same kind+detail
 * inside [windowMs] is one episode, recorded once. A different detail,
 * or the same detail after the window (or after Dart drained the queue
 * and cleared episode state), records again.
 */
fun shouldRecordTamper(
    lastKind: String?,
    lastDetail: String?,
    lastAtMs: Long,
    kind: String,
    detail: String,
    nowMs: Long,
    windowMs: Long = 6L * 60 * 60 * 1000,
): Boolean = !(lastKind == kind && lastDetail == detail &&
    nowMs - lastAtMs in 0 until windowMs)

/** Contract day (1-based) containing [nowMs], from the local-midnight
 *  start epoch in the contract timezone. 0 before start. */
fun contractDayAt(
    contractStartEpochMs: Long,
    timezoneId: String,
    nowMs: Long,
): Int {
    if (contractStartEpochMs <= 0 || nowMs < contractStartEpochMs) return 0
    val startDay = dayStartEpochMs(timezoneId, contractStartEpochMs)
    val thisDay = dayStartEpochMs(timezoneId, nowMs)
    // Calendar-day difference via noon anchors avoids DST 23/25h days.
    val days = ((thisDay + 12L * 3600_000) - (startDay + 12L * 3600_000)) /
        86_400_000L
    return (days + 1).toInt()
}

/**
 * Rolling locked windows (OS-11): Dart computes lockedWindows for the
 * contract day it last synced. If the app is not opened for days, the
 * same anchor/deep-work minutes keep applying on later contract days
 * instead of expiring — prayer times drift a few minutes over days, so
 * this is approximate (documented drift limit), but a stale window is
 * far safer than no window. Windows never roll past day 90.
 */
fun rolledLockedWindows(
    windows: List<LockedWindow>,
    storedContractDay: Int,
    currentContractDay: Int,
): List<LockedWindow> = when {
    windows.isEmpty() -> emptyList()
    currentContractDay < 1 -> emptyList()
    currentContractDay > 90 -> emptyList()
    storedContractDay in 1..90 && currentContractDay < storedContractDay ->
        emptyList() // time moved backwards: fail closed elsewhere
    else -> windows
}

/**
 * Notification suppression decision (OS-12). Category spoofing guard:
 * CATEGORY_CALL / CATEGORY_ALARM are honoured ONLY from whitelisted or
 * system packages — any app can set those categories, so a blocked app
 * claiming "alarm" is still suppressed. Ongoing notifications from
 * blocked/gaming packages are suppressed during locked/notification
 * windows (previously ongoing always survived). Heads-up leak limit:
 * Android may flash/sound a notification before the listener cancels
 * it; that platform behaviour cannot be fully prevented.
 */
fun shouldSuppressNotification(
    pkg: String,
    category: String?,
    isOngoing: Boolean,
    isWhitelisted: Boolean,
    isSystemPackage: Boolean,
    isBlockedOrGaming: Boolean,
    suppressAllWindow: Boolean,
    notificationWindow: Boolean,
): Boolean {
    if (isWhitelisted) return false
    val protectedCategory = category == "call" || category == "alarm"
    if (protectedCategory && (isWhitelisted || isSystemPackage)) return false
    if (suppressAllWindow) return true
    // Morning silence (Nur): inside a notification window (default
    // Night 10 PM - 6 AM) ALL non-whitelisted notifications are
    // cancelled, not only blocked/gaming - wake up to nothing
    // waiting. Emergency call/alarm/OTP whitelist still wins above.
    if (notificationWindow) return true
    // Ongoing from a listed package outside windows: leave it (media
    // controls etc.); inside windows the branches above suppress it.
    return false
}

/**
 * OEM safety packages (OS-15): clock/alarm, dialer and emergency apps
 * across Samsung, Xiaomi/Redmi, Oppo/Realme, Vivo/iQOO, OnePlus,
 * Huawei/Honor, Transsion (Tecno/Infinix) and stock Android. These are
 * ALWAYS whitelisted — an alarm or emergency call must never be
 * shielded because the OEM renamed the package.
 */
object OemSafetyPackages {
    val CLOCK = setOf(
        "com.android.deskclock", "com.google.android.deskclock",
        "com.sec.android.app.clockpackage", // Samsung
        "com.miui.clock", // Xiaomi
        "com.coloros.alarmclock", "com.oppo.alarmclock", // Oppo/Realme
        "com.vivo.alarmclock", "com.bbk.alarmclock", // Vivo
        "com.oneplus.deskclock", // OnePlus
        "com.huawei.deskclock", "com.hihonor.deskclock", // Huawei/Honor
        "com.transsion.deskclock", "com.itel.deskclock", // Transsion
        "com.motorola.deskclock", "com.sonyericsson.organizer",
        "com.asus.deskclock", "com.lge.clock",
    )
    val DIALER = setOf(
        "com.android.dialer", "com.google.android.dialer",
        "com.samsung.android.dialer", "com.sec.android.app.dialertab",
        "com.miui.dialer", "com.android.contacts", // Xiaomi dialer host
        "com.coloros.dialer", "com.oppo.dialer",
        "com.vivo.dialer", "com.bbk.dialer",
        "com.oneplus.dialer", "com.huawei.contacts",
        "com.transsion.dialer", "com.motorola.dialer",
    )
    val EMERGENCY = setOf(
        "com.android.emergency", "com.google.android.emergency",
        "com.samsung.android.emergency", "com.miui.emergency",
        "com.coloros.emergency", "com.vivo.emergency",
    )
    /**
     * Messaging packages that carry SMS/RCS OTPs. Only the DEFAULT SMS
     * app is blanket-whitelisted at runtime; these are honoured for
     * notifications when they are the default SMS/RCS handler or when
     * an emergency contact names the package. Bank-app push OTPs cannot
     * be distinguished from marketing pushes by package alone — see
     * Whitelist docs; the user can whitelist their bank app explicitly
     * at signing (whitelistPackages), which is then ratchet-locked.
     */
    val MESSAGING = setOf(
        "com.google.android.apps.messaging", // Google Messages (RCS)
        "com.samsung.android.messaging",
        "com.miui.mms", "com.android.mms",
        "com.coloros.mms", "com.vivo.mms",
        "com.oneplus.mms", "com.huawei.message",
    )

    fun isSafetyPackage(pkg: String): Boolean =
        pkg in CLOCK || pkg in DIALER || pkg in EMERGENCY

    fun isMessagingPackage(pkg: String): Boolean = pkg in MESSAGING
}

/**
 * System essentials that can never be in any user list (Nur):
 * own app, Settings, phone/dialer, clock/alarm, SMS, launcher,
 * System UI, installer. Pickers never show them; native ignores
 * them in blocked/gaming/whitelist even from an old contract.
 * Browsers are NOT here: Chrome etc. can show and be blocked.
 */
object ProtectedPackages {
    val PACKAGES: Set<String> = setOf(
        "com.military.proton", "com.android.settings",
        "com.android.systemui", "android",
        "com.android.packageinstaller",
        "com.google.android.packageinstaller",
        "com.android.launcher", "com.android.launcher3",
        "com.google.android.apps.nexuslauncher",
        "com.sec.android.app.launcher", "com.miui.home",
        "com.coloros.launcher", "com.oppo.launcher",
        "com.vivo.launcher", "com.bbk.launcher2",
        "com.oneplus.launcher", "com.huawei.android.launcher",
        "com.transsion.launcher",
        "com.android.phone", "com.android.server.telecom",
    ) + OemSafetyPackages.CLOCK + OemSafetyPackages.DIALER +
        OemSafetyPackages.EMERGENCY + OemSafetyPackages.MESSAGING

    fun isProtected(pkg: String): Boolean {
        val p = pkg.trim().lowercase()
        return p in PACKAGES || p.endsWith(".settings") ||
            p.endsWith(".packageinstaller")
    }

    fun strip(packages: Set<String>): Set<String> =
        packages.filterNot { isProtected(it) }.toSet()
}


/**
 * Website/domain blocking (idea adapted from Curbox; original
 * code). Entries are `domain` (whole site + subdomains) or
 * `domain/path` (only that path prefix, e.g. youtube.com/shorts
 * while youtube.com stays open). Matching runs on the browser
 * address-bar text / event description only — never page body.
 */
object WebsiteBlock {
    val browserPackages: Set<String> = setOf(
        "com.android.chrome", "com.chrome.beta", "com.brave.browser",
        "org.mozilla.firefox", "org.mozilla.firefox_beta",
        "com.sec.android.app.sbrowser", "com.opera.browser",
        "com.opera.mini.native", "com.microsoft.emmx",
        "com.duckduckgo.mobile.android", "com.vivaldi.browser",
        "org.torproject.torbrowser", "com.kiwibrowser.browser",
    )

    fun normalize(raw: String): String? {
        var v = raw.trim().lowercase()
        v = v.removePrefix("https://").removePrefix("http://")
        v = v.removePrefix("www.")
        v = v.substringBefore('?').substringBefore('#')
        while (v.endsWith("/")) v = v.dropLast(1)
        if (v.isEmpty() || v.contains(' ') || v.contains('@')) return null
        val domain = v.substringBefore('/')
        val domainOk = Regex(
            "^[a-z0-9]([a-z0-9-]*[a-z0-9])?" +
                "(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$",
        ).matches(domain)
        if (!domainOk || domain.substringAfterLast('.').length < 2) {
            return null
        }
        val path = if (v.length > domain.length) {
            v.substring(domain.length)
        } else {
            ""
        }
        if (path.isNotEmpty() &&
            !Regex("^/[a-z0-9/_\\-.~%]*$").matches(path)
        ) {
            return null
        }
        return domain + path
    }

    /** Extract a normalised host/path from address-bar text. */
    fun hostPathFromText(text: String?): String? {
        val raw = text?.trim()?.lowercase().orEmpty()
        if (raw.isEmpty() || raw.contains(' ')) return null
        return normalize(raw)
    }

    /** Entry that [hostPath] violates, or null. */
    fun match(blocked: Set<String>, hostPath: String?): String? {
        val hp = hostPath ?: return null
        val host = hp.substringBefore('/')
        val path = if (hp.length > host.length) {
            hp.substring(host.length)
        } else {
            ""
        }
        return blocked.firstOrNull { entry ->
            val domain = entry.substringBefore('/')
            val entryPath = if (entry.length > domain.length) {
                entry.substring(domain.length)
            } else {
                ""
            }
            val hostHit = host == domain || host.endsWith(".$domain")
            hostHit && (entryPath.isEmpty() ||
                path == entryPath || path.startsWith("$entryPath/"))
        }
    }
}
