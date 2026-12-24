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
                "com.google.android.apps.youtube.app.watchwhile.WatchWhileActivity",
                "Shorts",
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
}
