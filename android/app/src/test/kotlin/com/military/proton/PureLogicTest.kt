package com.military.proton

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

/** Pure-JVM tests for the enforcement rules in PureLogic.kt. */
class PureLogicTest {

    @Test
    fun feedScrollGuardLimitsAndMessengerExempt() {
        FeedScrollGuard.reset("com.facebook.lite")
        assertFalse(FeedScrollGuard.recordScroll("com.facebook.lite", 0))
        assertFalse(FeedScrollGuard.recordScroll("com.facebook.lite", 1000))
        assertTrue(FeedScrollGuard.recordScroll("com.facebook.lite", 2000))
        // Messenger never feed-blocked.
        repeat(5) {
            assertFalse(FeedScrollGuard.recordScroll("com.facebook.orca", it * 100L))
        }
        // Old scrolls fall out of the window.
        FeedScrollGuard.reset("com.instagram.android")
        assertFalse(FeedScrollGuard.recordScroll("com.instagram.android", 0))
        assertFalse(FeedScrollGuard.recordScroll("com.instagram.android", 31000))
        assertFalse(FeedScrollGuard.recordScroll("com.instagram.android", 32000))
    }

    @Test
    fun youtubeHomeFeedNotKickedAtOnceStudyStrict() {
        val yt = "com.google.android.youtube"
        FeedScrollGuard.reset(yt)
        // One fling burst (events <800ms apart) counts once.
        repeat(10) {
            assertFalse(FeedScrollGuard.recordScroll(yt, it * 50L))
        }
        // Separate home scrolls: 8 more still allowed (9 total)...
        for (i in 1..8) {
            assertFalse(
                FeedScrollGuard.recordScroll(yt, i * 5_000L),
            )
        }
        // ...the 10th separate scroll in 2 min shields.
        assertTrue(FeedScrollGuard.recordScroll(yt, 45_000L))
        // Study mode: strict 3-in-30s remains.
        FeedScrollGuard.reset(yt)
        assertFalse(FeedScrollGuard.recordScroll(yt, 0, strict = true))
        assertFalse(
            FeedScrollGuard.recordScroll(yt, 1000, strict = true),
        )
        assertTrue(
            FeedScrollGuard.recordScroll(yt, 2000, strict = true),
        )
    }

    @Test
    fun shortVideoTapGuardExactLabelOnly() {
        // Tab tap: exact description shields at once.
        assertEquals(
            "Facebook Reels",
            ShortVideoTapGuard.matchTap("com.facebook.lite", "Button", "Reels"),
        )
        assertEquals(
            "YouTube Shorts",
            ShortVideoTapGuard.matchTap(
                "com.google.android.youtube", "Button", "Shorts",
            ),
        )
        assertEquals(
            "X Reels",
            ShortVideoTapGuard.matchTap("com.twitter.android", "Button", "Reels"),
        )
        // Passive/partial labels never shield.
        assertNull(
            ShortVideoTapGuard.matchTap(
                "com.google.android.youtube", "WatchWhileActivity", "Shorts shelf",
            ),
        )
        assertNull(
            ShortVideoTapGuard.matchTap("com.facebook.katana", "Feed", "Home"),
        )
        assertNull(
            ShortVideoTapGuard.matchTap("com.example.other", "Button", "Reels"),
        )
    }

    @Test
    fun studyModeYouTubeOnlyAndXFeedGuarded() {
        assertTrue(StudyMode.isYouTube("com.google.android.youtube"))
        assertTrue(StudyMode.isYouTube("com.google.android.apps.youtube.mango"))
        assertFalse(StudyMode.isYouTube("com.twitter.android"))
        // X: entry/long video allowed, feed scrolling kicks.
        FeedScrollGuard.reset("com.twitter.android")
        assertFalse(FeedScrollGuard.recordScroll("com.twitter.android", 0))
        assertFalse(FeedScrollGuard.recordScroll("com.twitter.android", 1000))
        assertTrue(FeedScrollGuard.recordScroll("com.twitter.android", 2000))
        assertEquals(
            "X Reels",
            ShortVideoRegistry.match("com.twitter.android", "ReelsActivity", null),
        )
        assertNull(
            ShortVideoRegistry.match(
                "com.twitter.android", "MediaViewerActivity", "Video",
            ),
        )
    }

    @Test
    fun windowContainmentNormalOvernightFullDay() {
        assertTrue(windowContains(600, 660, 600))
        assertTrue(windowContains(600, 660, 659))
        assertFalse(windowContains(600, 660, 660)) // end exclusive
        assertFalse(windowContains(600, 660, 599))
        // Overnight 22:00 -> 06:00
        assertTrue(windowContains(1320, 360, 1400))
        assertTrue(windowContains(1320, 360, 100))
        assertFalse(windowContains(1320, 360, 700))
        // Full day
        assertTrue(windowContains(0, 0, 0))
        assertTrue(windowContains(0, 0, 1439))
    }

    @Test
    fun gamingCapsDailyWeeklyZero() {
        assertFalse(evaluateGamingCaps(29, 100, 30, 150).exceeded)
        assertTrue(evaluateGamingCaps(30, 100, 30, 150).dailyExceeded)
        val weekly = evaluateGamingCaps(10, 150, 30, 150)
        assertTrue(weekly.weeklyExceeded)
        assertFalse(weekly.dailyExceeded)
        // Zero cap = fully blocked.
        assertTrue(evaluateGamingCaps(0, 0, 0, 0).exceeded)
    }

    @Test
    fun shortVideoRegistryMatch() {
        assertEquals(
            "YouTube Shorts",
            ShortVideoRegistry.match(
                "com.google.android.youtube",
                "com.google.android.apps.youtube.app.shorts.ShortsActivity",
                null,
            ),
        )
        assertNull(
            ShortVideoRegistry.match(
                "com.google.android.youtube",
                "com.google.android.apps.youtube.app.WatchWhileActivity",
                "Home",
            ),
        )
        assertEquals(
            "Instagram Reels",
            ShortVideoRegistry.match("com.instagram.android", "ClipsViewerFragment", null),
        )
        // TikTok: whole app is the surface.
        assertEquals(
            "TikTok",
            ShortVideoRegistry.match("com.zhiliaoapp.musically", "MainActivity", null),
        )
        assertNull(ShortVideoRegistry.match("com.example.other", "Reels", "Reels"))
        // YouTube description-only "Shorts" is the tab/shelf label:
        // no shield (false-positive fix).
        assertNull(
            ShortVideoRegistry.match(
                "com.google.android.youtube",
                "com.google.android.apps.youtube.app.WatchWhileActivity",
                "Shorts",
            ),
        )
        // Lite variants are covered like the full apps.
        assertEquals(
            "Facebook Reels",
            ShortVideoRegistry.match("com.facebook.lite", "ReelsActivity", null),
        )
        assertEquals(
            "Instagram Reels",
            ShortVideoRegistry.match("com.instagram.lite", "ClipsViewer", null),
        )
        assertEquals(
            "TikTok",
            ShortVideoRegistry.match("com.zhiliaoapp.musically.go", "MainActivity", null),
        )
        // Browser: strong hints only, bare words do not match.
        assertEquals(
            "Short video in browser",
            ShortVideoRegistry.match("com.android.chrome", "WebView", "youtube.com/shorts"),
        )
        assertNull(
            ShortVideoRegistry.match("com.android.chrome", "WebView", "Shorts"),
        )
        // View-id player detection: clips pager shields, tab id not.
        assertEquals(
            "Instagram Reels",
            ShortVideoViewIds.match(
                "com.instagram.android",
                "com.instagram.android:id/clips_viewer_view_pager",
            ),
        )
        assertNull(
            ShortVideoViewIds.match(
                "com.instagram.android",
                "com.instagram.android:id/clips_tab",
            ),
        )
        assertEquals(
            "YouTube Shorts",
            ShortVideoViewIds.match(
                "com.google.android.youtube",
                "com.google.android.youtube:id/reel_player",
            ),
        )
        // Home Shorts shelf recycler is passive: no shield.
        assertNull(
            ShortVideoViewIds.match(
                "com.google.android.youtube",
                "com.google.android.youtube:id/reel_recycler",
            ),
        )
        // Home shelf class containing bare "Shorts": no shield.
        assertNull(
            ShortVideoRegistry.match(
                "com.google.android.youtube",
                "ShortsShelfContainer",
                "Home",
            ),
        )
        assertNull(ShortVideoViewIds.match("com.example.other", "clips_viewer"))
    }

    @Test
    fun tamperEventRoundTrip() {
        val event = TamperEvent(
            TamperKind.PERMISSION_REVOKED, 1_798_000_000_000L,
            "accessibility \"off\" \\ test\nline",
        )
        val parsed = TamperEvent.parseLine(event.toJsonLine())
        assertEquals(event, parsed)
        assertNull(TamperEvent.parseLine("not json"))
        assertNull(TamperEvent.parseLine("{}"))
    }

    @Test
    fun isoWeekStartMondayDhaka() {
        // 2026-12-24 is a Thursday; ISO week starts Monday 2026-12-21.
        val zone = TimeZone.getTimeZone("Asia/Dhaka")
        val thursday = Calendar.getInstance(zone).apply {
            set(2026, Calendar.DECEMBER, 24, 15, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val monday = Calendar.getInstance(zone).apply {
            timeInMillis = weekStartEpochMs("Asia/Dhaka", thursday.timeInMillis)
        }
        assertEquals(Calendar.MONDAY, monday.get(Calendar.DAY_OF_WEEK))
        assertEquals(21, monday.get(Calendar.DAY_OF_MONTH))
        assertEquals(0, monday.get(Calendar.HOUR_OF_DAY))
        // Sunday belongs to the week that started the previous Monday.
        val sunday = Calendar.getInstance(zone).apply {
            set(2026, Calendar.DECEMBER, 27, 10, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val sundayWeek = Calendar.getInstance(zone).apply {
            timeInMillis = weekStartEpochMs("Asia/Dhaka", sunday.timeInMillis)
        }
        assertEquals(21, sundayWeek.get(Calendar.DAY_OF_MONTH))
    }

    @Test
    fun lockedWindowKindsContain() {
        val anchor = LockedWindow(300, 360, "Fajr", "anchor")
        assertTrue(anchor.contains(330))
        assertFalse(anchor.contains(360))
        val deepWork = LockedWindow(540, 660, "Deep Work", "deep_work")
        assertTrue(deepWork.contains(600))
    }

    // ---- Wave 1 regression tests (Phase 4 audit P0s) ----

    private fun signedPolicy(
        blocked: Set<String> = setOf("com.instagram.android"),
        gaming: Set<String> = setOf("com.example.game"),
        whitelist: Set<String> = emptySet(),
        blockWindows: List<BlockWindow> = listOf(BlockWindow(0, 0, "All day")),
        notifWindows: List<BlockWindow> = listOf(BlockWindow(1320, 360, "Night")),
        locked: List<LockedWindow> =
            listOf(LockedWindow(300, 360, "Fajr", "anchor")),
        dailyCap: Int = 30,
        weeklyCap: Int = 150,
        shortVideo: Boolean = true,
        startEpochMs: Long = 1_797_049_600_000L,
        endEpochMs: Long = 1_804_825_600_000L,
        strictness: Int = 3,
        contractDay: Int = 12,
        anchor: ServerTimeAnchor? =
            ServerTimeAnchor(1_798_000_000_000L, 1_000_000L, bootCount = 7),
        contacts: List<EmergencyContact> = listOf(
            EmergencyContact("Maa", "+8801000000000", "com.whatsapp"),
        ),
        keysUsed: Int = 0,
        keyUseEpochsMs: List<Long> = emptyList(),
        keyUnlockUntilEpochMs: Long = 0L,
        delaySeconds: Int = 0,
    ): Policy = Policy(
        signed = true,
        contractId = "contract-1",
        contractDay = contractDay,
        anchorName = "Fajr",
        contractStartEpochMs = startEpochMs,
        contractEndEpochMs = endEpochMs,
        timezoneId = "Asia/Dhaka",
        strictness = strictness,
        blockedPackages = blocked,
        gamingPackages = gaming,
        whitelistPackages = whitelist,
        blockWindows = blockWindows,
        notificationBlockWindows = notifWindows,
        lockedWindows = locked,
        gamingDailyLimitMinutes = dailyCap,
        gamingWeeklyLimitMinutes = weeklyCap,
        blockShortVideo = shortVideo,
        emergencyContacts = contacts,
        serverTimeAnchor = anchor,
        keysUsed = keysUsed,
        keyUseEpochsMs = keyUseEpochsMs,
        keyUnlockUntilEpochMs = keyUnlockUntilEpochMs,
        delaySeconds = delaySeconds,
    )

    @Test
    fun emergencyKeysRatchetThreeForNinetyDays() {
        val anchorNow = 1_798_000_000_000L
        // Spending one key cancels the session: an unlock until
        // the lock would have ended (here 3 hours) is accepted.
        val one = signedPolicy(
            keysUsed = 1,
            keyUseEpochsMs = listOf(anchorNow),
            keyUnlockUntilEpochMs = anchorNow + 180 * 60_000L,
        )
        assertTrue(
            policyWeakeningViolations(signedPolicy(), one).isEmpty(),
        )
        // Refill (keysUsed backwards): rejected.
        assertTrue(
            policyWeakeningViolations(one, signedPolicy()).isNotEmpty(),
        )
        // Two at once / past 3 total: rejected.
        assertTrue(
            policyWeakeningViolations(
                signedPolicy(),
                signedPolicy(
                    keysUsed = 2,
                    keyUseEpochsMs = listOf(anchorNow, anchorNow + 1),
                ),
            ).isNotEmpty(),
        )
        assertTrue(
            policyWeakeningViolations(
                signedPolicy(
                    keysUsed = 3,
                    keyUseEpochsMs = listOf(1L, 2L, 3L),
                ),
                signedPolicy(
                    keysUsed = 4,
                    keyUseEpochsMs = listOf(1L, 2L, 3L, anchorNow),
                ),
            ).isNotEmpty(),
        )
        // Unlock past this lock session (beyond the contract
        // day, no custom lock that long): rejected.
        assertTrue(
            policyWeakeningViolations(
                signedPolicy(),
                signedPolicy(
                    keysUsed = 1,
                    keyUseEpochsMs = listOf(anchorNow),
                    keyUnlockUntilEpochMs =
                        anchorNow + 25 * 60 * 60_000L,
                ),
            ).isNotEmpty(),
        )
        // Unlock extended without spending a key: rejected.
        assertTrue(
            policyWeakeningViolations(
                one,
                one.copy(
                    keyUnlockUntilEpochMs =
                        anchorNow + 180 * 60_000L + 1,
                ),
            ).isNotEmpty(),
        )
        // Audit trail shrank: rejected.
        assertTrue(
            policyWeakeningViolations(
                one,
                signedPolicy(keysUsed = 1, keyUseEpochsMs = listOf(999L)),
            ).isNotEmpty(),
        )
        // Unlock helper: whole session cancelled, no timer.
        // Known end wins however far; unknown end falls back to
        // the contract-day end passed in.
        assertEquals(
            anchorNow + 180 * 60_000L,
            EmergencyKeys.unlockUntil(
                anchorNow,
                anchorNow + 180 * 60_000L,
                anchorNow + 600 * 60_000L,
            ),
        )
        assertEquals(
            anchorNow + 600 * 60_000L,
            EmergencyKeys.unlockUntil(
                anchorNow, 0L, anchorNow + 600 * 60_000L,
            ),
        )
        // Prayer/anchor lock: never key-openable. Deep-work and
        // no-window (custom/blocked-app) locks are.
        assertTrue(!emergencyKeyAllowedForWindowKind("anchor"))
        assertTrue(emergencyKeyAllowedForWindowKind("deep_work"))
        assertTrue(emergencyKeyAllowedForWindowKind(null))
        // Night window boundaries exact: 12:30 in, 3:00 out.
        assertTrue(!NightLock.activeAtMinute(29))
        assertTrue(NightLock.activeAtMinute(30))
        assertTrue(NightLock.activeAtMinute(179))
        assertTrue(!NightLock.activeAtMinute(180))
        // Adaptive length: rare use earns more, regular shrinks.
        val now = anchorNow
        assertEquals(
            7 * 60_000L,
            NightLock.graceDurationMs(emptyList(), now),
        )
        assertEquals(
            5 * 60_000L,
            NightLock.graceDurationMs(listOf(now - 4 * 86_400_000L), now),
        )
        assertEquals(
            3 * 60_000L,
            NightLock.graceDurationMs(listOf(now - 86_400_000L), now),
        )
        assertEquals(
            1 * 60_000L,
            NightLock.graceDurationMs(
                listOf(
                    now - 3 * 86_400_000L,
                    now - 2 * 86_400_000L,
                    now - 86_400_000L,
                ),
                now,
            ),
        )
        assertTrue(NightLock.graceOffered(3, false))
        assertTrue(!NightLock.graceOffered(2, false))
        assertTrue(!NightLock.graceOffered(9, true))
        // One key per week: second key inside 7 days rejected,
        // at 7 days accepted.
        val dayMs = 86_400_000L
        assertTrue(
            policyWeakeningViolations(
                signedPolicy(
                    keysUsed = 1,
                    keyUseEpochsMs = listOf(anchorNow),
                ),
                signedPolicy(
                    keysUsed = 2,
                    keyUseEpochsMs =
                        listOf(anchorNow, anchorNow + 6 * dayMs),
                ),
            ).isNotEmpty(),
        )
        assertTrue(
            policyWeakeningViolations(
                signedPolicy(
                    keysUsed = 1,
                    keyUseEpochsMs = listOf(anchorNow),
                ),
                signedPolicy(
                    keysUsed = 2,
                    keyUseEpochsMs =
                        listOf(anchorNow, anchorNow + 7 * dayMs),
                ),
            ).isEmpty(),
        )
    }

    @Test
    fun os01ClockJumpIgnoredAndRebootFailsClosed() {
        val anchor = ServerTimeAnchor(
            serverEpochMs = 1_798_000_000_000L,
            monotonicMs = 1_000_000L,
            bootCount = 7,
        )
        // 10 real minutes later: effective time advances 10 minutes,
        // regardless of what the wall clock says (it is not an input).
        assertEquals(
            1_798_000_600_000L,
            effectiveNowMs(anchor, 1_600_000L, bootCountNow = 7),
        )
        // Reboot: boot count changed -> unknown time -> fail closed.
        assertNull(effectiveNowMs(anchor, 50_000L, bootCountNow = 8))
        // Monotonic went backwards (reboot, boot count unknown).
        assertNull(effectiveNowMs(anchor, 500_000L, bootCountNow = -1))
        // No anchor at all -> fail closed.
        assertNull(effectiveNowMs(null, 1_600_000L, bootCountNow = 7))
        assertNull(
            effectiveNowMs(
                ServerTimeAnchor(0L, 0L), 1_600_000L, bootCountNow = 7,
            ),
        )
    }

    @Test
    fun os02EveryWeakeningRejected() {
        val old = signedPolicy()
        fun rejected(new: Policy) =
            assertTrue(policyWeakeningViolations(old, new).isNotEmpty())
        rejected(signedPolicy(blocked = emptySet()))
        rejected(signedPolicy(gaming = emptySet()))
        rejected(signedPolicy(whitelist = setOf("com.instagram.android")))
        rejected(signedPolicy(blockWindows = listOf(BlockWindow(600, 660, ""))))
        rejected(signedPolicy(blockWindows = emptyList()))
        rejected(signedPolicy(notifWindows = listOf(BlockWindow(1380, 360, ""))))
        rejected(signedPolicy(locked = listOf(LockedWindow(310, 360, "Fajr", "anchor"))))
        rejected(signedPolicy(locked = emptyList()))
        rejected(signedPolicy(dailyCap = 31))
        rejected(signedPolicy(weeklyCap = 151))
        rejected(signedPolicy(shortVideo = false))
        rejected(signedPolicy(endEpochMs = 1_804_825_599_999L))
        rejected(signedPolicy(endEpochMs = 0L))
        rejected(signedPolicy(startEpochMs = 1_797_049_600_001L))
        rejected(signedPolicy(strictness = 2))
        rejected(signedPolicy(contractDay = 11))
        rejected(signedPolicy(anchor = null))
        // Anchor jumped 1 day forwards with only 1h monotonic elapsed.
        rejected(
            signedPolicy(
                anchor = ServerTimeAnchor(
                    1_798_000_000_000L + 86_400_000L, 1_000_000L + 3_600_000L, 7,
                ),
            ),
        )
        // Anchor moved backwards.
        rejected(
            signedPolicy(
                anchor = ServerTimeAnchor(
                    1_798_000_000_000L - 3_600_000L, 1_000_000L + 3_600_000L, 7,
                ),
            ),
        )
        // Unsigned replacement.
        rejected(old.copy(signed = false))
        // Different contract.
        rejected(old.copy(contractId = "contract-2"))
    }

    @Test
    fun os02TighteningAndEqualAccepted() {
        val old = signedPolicy()
        assertTrue(isPolicyTighteningOrEqual(old, signedPolicy()))
        assertTrue(
            isPolicyTighteningOrEqual(
                old,
                signedPolicy(
                    blocked = setOf("com.instagram.android", "com.tiktok"),
                    gaming = setOf("com.example.game", "com.example.game2"),
                    notifWindows = listOf(BlockWindow(1260, 420, "Night+")),
                    locked = listOf(LockedWindow(290, 370, "Fajr", "anchor")),
                    dailyCap = 10,
                    weeklyCap = 60,
                    strictness = 5,
                    anchor = ServerTimeAnchor(
                        1_798_000_000_000L + 3_600_000L,
                        1_000_000L + 3_600_000L,
                        7,
                    ),
                ),
            ),
        )
        // Next contract day: locked windows legitimately recomputed
        // (anchor drift) — coverage not enforced across days.
        assertTrue(
            isPolicyTighteningOrEqual(
                old,
                signedPolicy(
                    contractDay = 13,
                    locked = listOf(LockedWindow(301, 361, "Fajr", "anchor")),
                    anchor = ServerTimeAnchor(
                        1_798_000_000_000L + 86_400_000L,
                        1_000_000L + 86_400_000L,
                        7,
                    ),
                ),
            ),
        )
        // After reboot the pure ratchet alone cannot check anchor
        // continuity; evaluateTimeAnchor (P0-2, persisted guard) is
        // the gate that rejects this jump — see p02 test.
        assertTrue(
            isPolicyTighteningOrEqual(
                old,
                signedPolicy(
                    anchor = ServerTimeAnchor(
                        1_798_100_000_000L, 120_000L, bootCount = 8,
                    ),
                ),
            ),
        )
    }

    @Test
    fun os04UsageRevokedCapExceeded() {
        val revoked = evaluateGamingCapsWithAccess(
            hasUsageAccess = false,
            minutesToday = 0, minutesWeek = 0,
            dailyLimitMinutes = 30, weeklyLimitMinutes = 150,
        )
        assertTrue(revoked.exceeded)
        assertTrue(revoked.dailyExceeded)
        assertTrue(revoked.weeklyExceeded)
        val granted = evaluateGamingCapsWithAccess(
            hasUsageAccess = true,
            minutesToday = 0, minutesWeek = 0,
            dailyLimitMinutes = 30, weeklyLimitMinutes = 150,
        )
        assertFalse(granted.exceeded)
    }

    @Test
    fun os04TamperDedupeOncePerEpisode() {
        assertEquals(
            setOf("usage access disabled"),
            newlyRevokedPermissions(emptySet(), setOf("usage access disabled")),
        )
        // Still revoked next sweep: no duplicate.
        assertTrue(
            newlyRevokedPermissions(
                setOf("usage access disabled"),
                setOf("usage access disabled"),
            ).isEmpty(),
        )
        // Restored then revoked again: records again.
        assertEquals(
            setOf("usage access disabled"),
            newlyRevokedPermissions(emptySet(), setOf("usage access disabled")),
        )
    }

    @Test
    fun os05RestoreRequiredResolution() {
        assertTrue(isRestoreRequired(signedMarkerPresent = true, policyReadable = false))
        assertFalse(isRestoreRequired(signedMarkerPresent = true, policyReadable = true))
        assertFalse(isRestoreRequired(signedMarkerPresent = false, policyReadable = false))
    }

    @Test
    fun os02WindowCoverageOvernightAndSplit() {
        val night = listOf(BlockWindow(1320, 360, "Night"))
        assertTrue(windowsCover(night, listOf(BlockWindow(1260, 420, ""))))
        assertFalse(windowsCover(night, listOf(BlockWindow(1320, 300, ""))))
        // Split windows can jointly cover.
        assertTrue(
            windowsCover(
                listOf(BlockWindow(600, 720, "")),
                listOf(BlockWindow(600, 660, ""), BlockWindow(660, 720, "")),
            ),
        )
        assertFalse(
            windowsCover(
                listOf(BlockWindow(600, 720, "")),
                listOf(BlockWindow(600, 660, ""), BlockWindow(661, 720, "")),
            ),
        )
    }

    @Test
    fun os16PolicyCacheInvalidation() {
        assertTrue(policyCacheValid(100, 500, 90, 100, 500, 90))
        assertFalse(policyCacheValid(100, 500, 90, 101, 500, 90)) // mtime
        assertFalse(policyCacheValid(100, 500, 90, 100, 501, 90)) // length
        assertFalse(policyCacheValid(100, 500, 90, 100, 500, 91)) // anchor
    }

    @Test
    fun os17TamperEpisodeDedupe() {
        val t = 1_000_000L
        assertTrue(shouldRecordTamper(null, null, 0, "clock_tamper", "x", t))
        assertFalse(
            shouldRecordTamper("clock_tamper", "x", t, "clock_tamper", "x", t + 60_000),
        )
        assertTrue(
            shouldRecordTamper("clock_tamper", "x", t, "clock_tamper", "y", t + 60_000),
        )
        assertTrue(
            shouldRecordTamper(
                "clock_tamper", "x", t, "clock_tamper", "x",
                t + 6L * 60 * 60 * 1000,
            ),
        )
    }

    @Test
    fun os11RollingLockedWindows() {
        val windows = listOf(LockedWindow(300, 360, "Fajr", "anchor"))
        assertEquals(windows, rolledLockedWindows(windows, 5, 5))
        assertEquals(windows, rolledLockedWindows(windows, 5, 12)) // Dart absent
        assertEquals(windows, rolledLockedWindows(windows, 5, 90))
        assertTrue(rolledLockedWindows(windows, 5, 91).isEmpty())
        assertTrue(rolledLockedWindows(windows, 5, 4).isEmpty())
        // Contract day math, Dhaka: start 2026-12-24 local midnight.
        val start = dayStartEpochMs("Asia/Dhaka", 1_798_000_000_000L)
        assertEquals(1, contractDayAt(start, "Asia/Dhaka", start + 3600_000))
        assertEquals(10, contractDayAt(start, "Asia/Dhaka", start + 9L * 86_400_000))
        assertEquals(0, contractDayAt(start, "Asia/Dhaka", start - 1))
    }

    @Test
    fun os12NotificationSpoofRule() {
        // Blocked app spoofing alarm category inside locked window.
        assertTrue(
            shouldSuppressNotification(
                "com.instagram.android", "alarm", false,
                isWhitelisted = false, isSystemPackage = false,
                isBlockedOrGaming = true,
                suppressAllWindow = true, notificationWindow = true,
            ),
        )
        // Genuine system alarm survives.
        assertFalse(
            shouldSuppressNotification(
                "com.sec.android.app.clockpackage", "alarm", false,
                isWhitelisted = true, isSystemPackage = true,
                isBlockedOrGaming = false,
                suppressAllWindow = true, notificationWindow = true,
            ),
        )
        // Ongoing from gaming app inside notification window.
        assertTrue(
            shouldSuppressNotification(
                "com.example.game", null, true,
                isWhitelisted = false, isSystemPackage = false,
                isBlockedOrGaming = true,
                suppressAllWindow = false, notificationWindow = true,
            ),
        )
        // Morning silence: any app inside notification window.
        assertTrue(
            shouldSuppressNotification(
                "com.example.news", null, false,
                isWhitelisted = false, isSystemPackage = false,
                isBlockedOrGaming = false,
                suppressAllWindow = false, notificationWindow = true,
            ),
        )
        // Ongoing media outside windows survives; whitelist always wins.
        assertFalse(
            shouldSuppressNotification(
                "com.example.game", null, true,
                isWhitelisted = false, isSystemPackage = false,
                isBlockedOrGaming = true,
                suppressAllWindow = false, notificationWindow = false,
            ),
        )
        assertFalse(
            shouldSuppressNotification(
                "com.google.android.apps.messaging", null, false,
                isWhitelisted = true, isSystemPackage = false,
                isBlockedOrGaming = false,
                suppressAllWindow = true, notificationWindow = true,
            ),
        )
    }

    @Test
    fun os15OemWhitelistMatch() {
        assertTrue(OemSafetyPackages.isSafetyPackage("com.sec.android.app.clockpackage"))
        assertTrue(OemSafetyPackages.isSafetyPackage("com.miui.clock"))
        assertTrue(OemSafetyPackages.isSafetyPackage("com.coloros.alarmclock"))
        assertTrue(OemSafetyPackages.isSafetyPackage("com.samsung.android.dialer"))
        assertTrue(OemSafetyPackages.isSafetyPackage("com.android.emergency"))
        assertFalse(OemSafetyPackages.isSafetyPackage("com.instagram.android"))
        assertFalse(OemSafetyPackages.isSafetyPackage("com.android.settings"))
        assertTrue(
            OemSafetyPackages.isMessagingPackage("com.google.android.apps.messaging"),
        )
    }

    // ---- Wave 2.1 regression tests ----

    @Test
    fun p02TimeAnchorForgeryRejected() {
        val start = 1_797_049_600_000L
        val end = start + 90L * 86_400_000L
        val wall = 1_798_000_000_000L
        // First anchor: future forgery, wall disagreement, out of bounds.
        assertFalse(
            evaluateTimeAnchor(
                ServerTimeAnchor(wall + 301_000L, 1_000_000L, 7),
                TimeAnchorGuardState(), wall, start, end,
            ).accepted,
        )
        assertFalse(
            evaluateTimeAnchor(
                ServerTimeAnchor(end, 1_000_000L, 7),
                TimeAnchorGuardState(), wall, start, end,
            ).accepted,
        )
        assertFalse(
            evaluateTimeAnchor(
                ServerTimeAnchor(start - 301_000L, 1_000_000L, 7),
                TimeAnchorGuardState(), start - 301_000L, start, end,
            ).accepted,
        )
        val first = evaluateTimeAnchor(
            ServerTimeAnchor(wall, 1_000_000L, 7),
            TimeAnchorGuardState(), wall, start, end,
        )
        assertTrue(first.accepted)
        // Rewind below last effective.
        assertFalse(
            evaluateTimeAnchor(
                ServerTimeAnchor(wall - 301_000L, 1_060_000L, 7),
                first.state, wall, start, end,
            ).accepted,
        )
        // Cumulative acceleration: +200s accepted once, second +200s
        // exceeds the single persisted 300s budget.
        val accel1 = evaluateTimeAnchor(
            ServerTimeAnchor(wall + 200_000L, 1_000_000L, 7),
            first.state, wall + 200_000L, start, end,
        )
        assertTrue(accel1.accepted)
        assertEquals(200_000L, accel1.state.cumulativeAccelerationMs)
        assertFalse(
            evaluateTimeAnchor(
                ServerTimeAnchor(wall + 400_000L, 1_000_000L, 7),
                accel1.state, wall + 400_000L, start, end,
            ).accepted,
        )
        // Reboot does not reset the budget: jump beyond uptime rejected.
        assertFalse(
            evaluateTimeAnchor(
                ServerTimeAnchor(wall + 86_400_000L, 120_000L, 8),
                accel1.state, wall + 86_400_000L, start, end,
            ).accepted,
        )
        // Legitimate monotonic advance accepted, no acceleration charged.
        val legit = evaluateTimeAnchor(
            ServerTimeAnchor(wall + 3_600_000L, 4_600_000L, 7),
            first.state, wall + 3_600_000L, start, end,
        )
        assertTrue(legit.accepted)
        assertEquals(0L, legit.state.cumulativeAccelerationMs)
        assertEquals(
            wall + 3_600_000L, legit.state.lastEffectiveEpochMs,
        )
    }

    @Test
    fun p03EmergencyContactInjectionRejected() {
        val old = signedPolicy()
        // Package injection via a new/changed contact pair.
        assertTrue(
            policyWeakeningViolations(
                old,
                signedPolicy(
                    contacts = listOf(
                        EmergencyContact(
                            "Maa", "+8801000000000", "com.instagram.android",
                        ),
                    ),
                ),
            ).isNotEmpty(),
        )
        // Added second contact whitelisting another package.
        assertTrue(
            policyWeakeningViolations(
                old,
                signedPolicy(
                    contacts = listOf(
                        EmergencyContact(
                            "Maa", "+8801000000000", "com.whatsapp",
                        ),
                        EmergencyContact(
                            "X", "+8801999999999", "com.instagram.android",
                        ),
                    ),
                ),
            ).isNotEmpty(),
        )
        // Removal / phone change rejected; name-only change accepted.
        assertTrue(
            policyWeakeningViolations(
                old, signedPolicy(contacts = emptyList()),
            ).isNotEmpty(),
        )
        assertTrue(
            isPolicyTighteningOrEqual(
                old,
                signedPolicy(
                    contacts = listOf(
                        EmergencyContact(
                            "Mother", "+8801000000000", "com.whatsapp",
                        ),
                    ),
                ),
            ),
        )
    }

    @Test
    fun p04SyntheticRestoreAlwaysAcceptedSameContract() {
        val synthetic = signedPolicy(
            blocked = emptySet(), gaming = emptySet(),
            blockWindows = emptyList(), notifWindows = emptyList(),
            locked = emptyList(), dailyCap = 0, weeklyCap = 0,
            shortVideo = false, strictness = 0, contractDay = 0,
            contacts = emptyList(), anchor = null,
        ).copy(synthetic = true)
        // Genuine restore: caps/windows/contacts all differ from the
        // synthetic zeros — still accepted, synthetic is no baseline.
        assertTrue(
            policyWeakeningViolations(synthetic, signedPolicy()).isEmpty(),
        )
        // Different contract / unsigned / synthetic candidate rejected.
        assertTrue(
            policyWeakeningViolations(
                synthetic, signedPolicy().copy(contractId = "contract-2"),
            ).isNotEmpty(),
        )
        assertTrue(
            policyWeakeningViolations(
                synthetic, signedPolicy().copy(signed = false),
            ).isNotEmpty(),
        )
        assertTrue(
            policyWeakeningViolations(
                signedPolicy(), signedPolicy().copy(synthetic = true),
            ).isNotEmpty(),
        )
    }

    @Test
    fun os02ResidualDayAndEndBounds() {
        val old = signedPolicy() // day 12, anchor on day 12
        // Day increment beyond authoritative date rejected.
        assertTrue(
            policyWeakeningViolations(
                old,
                signedPolicy(
                    contractDay = 13, locked = emptyList(),
                ),
            ).isNotEmpty(),
        )
        // Locked windows erased on proven day increment accepted.
        assertTrue(
            isPolicyTighteningOrEqual(
                old,
                signedPolicy(
                    contractDay = 13,
                    locked = emptyList(),
                    anchor = ServerTimeAnchor(
                        1_798_000_000_000L + 86_400_000L,
                        1_000_000L + 86_400_000L, 7,
                    ),
                ),
            ),
        )
        // End pushed beyond start + 90d + 1d rejected.
        assertTrue(
            policyWeakeningViolations(
                old,
                signedPolicy(
                    endEpochMs = 1_797_049_600_000L + 92L * 86_400_000L,
                ),
            ).isNotEmpty(),
        )
        assertTrue(
            isPolicyTighteningOrEqual(
                old,
                signedPolicy(
                    endEpochMs = 1_797_049_600_000L + 91L * 86_400_000L,
                ),
            ),
        )
    }

    @Test
    fun delayPlanRatchetAndEligibility() {
        // Hard block can never become a delay; signed delay
        // only rises.
        assertTrue(
            policyWeakeningViolations(
                signedPolicy(), signedPolicy(delaySeconds = 10),
            ).isNotEmpty(),
        )
        assertTrue(
            isPolicyTighteningOrEqual(
                signedPolicy(delaySeconds = 10),
                signedPolicy(delaySeconds = 30),
            ),
        )
        assertTrue(
            policyWeakeningViolations(
                signedPolicy(delaySeconds = 30),
                signedPolicy(delaySeconds = 10),
            ).isNotEmpty(),
        )
        assertTrue(
            policyWeakeningViolations(
                signedPolicy(delaySeconds = 10),
                signedPolicy(delaySeconds = 0),
            ).isNotEmpty(),
        )
        // Eligibility: plain blocked entry only. Locked kinds,
        // custom lock and used-up caps never delay-open.
        fun eligible(
            delay: Int = 30,
            blocked: Boolean = true,
            custom: Boolean = false,
            kind: String? = null,
            social: Boolean = false,
            gaming: Boolean = false,
        ) = DelayPlan.eligible(delay, blocked, custom, kind, social, gaming)
        assertTrue(eligible())
        assertFalse(eligible(delay = 0))
        assertFalse(eligible(blocked = false))
        assertFalse(eligible(custom = true))
        assertFalse(eligible(kind = "anchor"))
        assertFalse(eligible(kind = "deep_work"))
        assertFalse(eligible(kind = "custom_lock"))
        assertFalse(eligible(kind = "night"))
        assertFalse(eligible(social = true))
        assertFalse(eligible(gaming = true))
    }
}
