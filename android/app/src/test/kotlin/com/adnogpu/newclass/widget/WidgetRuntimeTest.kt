package com.adnogpu.newclass.widget

import java.time.ZoneId
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetRuntimeTest {
    private val monday = ZonedDateTime.of(2026, 12, 14, 0, 0, 0, 0, ZoneId.of("Asia/Shanghai"))
    private fun ZonedDateTime.ms() = toInstant().toEpochMilli()
    private val raw = """
        {"state":"synced","semesterStart":"2026-12-09","week":1,"maxWeek":2,
         "fetchedAt":${monday.minusMinutes(1).ms()},"courses":[
           {"day":1,"name":"数学","teacher":"李老师","room":"101","start":1,"color":4294967295,
            "weeks":[2],"startTime":"8:00","endTime":"09:30"},
           {"day":1,"name":"英语","start":3,"weeks":[2],"startTime":"10:00","endTime":"11:00"},
           {"day":2,"name":"物理","start":2,"weeks":[],"startTime":"09:00","endTime":"10:00"}
         ]}
    """.trimIndent()

    @Test
    fun resizeRulesCoverSmallWideTallAndMissingHostOptions() {
        assertEquals(WidgetSize.COMPACT, WidgetSize.fromDp(0, 0))
        assertEquals(WidgetSize.COMPACT, WidgetSize.fromDp(130, 130))
        assertEquals(WidgetSize.COMPACT, WidgetSize.fromDp(219, 260))
        assertEquals(WidgetSize.WIDE, WidgetSize.fromDp(220, 219))
        assertEquals(WidgetSize.WIDE, WidgetSize.fromDp(280, 130))
        assertEquals(WidgetSize.LARGE, WidgetSize.fromDp(260, 260))
    }

    @Test
    fun removingLastScheduleKeepsAlarmForCombinedOnly() {
        assertTrue(WidgetRenderer.needsClock(1, 0))
        assertTrue(WidgetRenderer.needsClock(0, 1))
        assertTrue(WidgetRenderer.needsClock(2, 2))
        assertFalse(WidgetRenderer.needsClock(0, 0))
    }

    @Test
    fun preferencesDefaultToSystemAndConstrainAlphaWithoutTintingText() {
        val defaults = WidgetStyle.from(emptyMap<String, Any>())
        assertEquals(WidgetStyle("system", 100, true), defaults)
        assertEquals(WidgetPalette.CREAM, WidgetPalette.resolve(defaults.palette, false))
        assertEquals(WidgetPalette.DARK, WidgetPalette.resolve(defaults.palette, true))
        assertEquals(WidgetPalette.MINT, WidgetPalette.resolve("mint", true))
        assertEquals(WidgetPalette.SAKURA, WidgetPalette.resolve("sakura", false))
        assertEquals(WidgetPalette.CREAM, WidgetPalette.resolve("cream", true))
        assertEquals(WidgetPalette.DARK, WidgetPalette.resolve("dark", false))
        val settings = WidgetStyle.from(mapOf("widget_palette" to "mint", "widget_opacity" to -5, "widget_show_tomorrow" to false))
        assertEquals(WidgetStyle("mint", 0, false), settings)
        assertEquals(100, WidgetStyle.from(mapOf("widget_opacity" to 105)).opacity)
        assertEquals(0x00123456, 0xFF123456.toInt().withOpacity(settings.opacity))
        assertEquals(0xFF123456.toInt(), 0xFF123456.toInt().withOpacity(100))
    }

    @Test
    fun countdownAndHighlightChangeAtExactStartsAndEnds() {
        val start = monday.plusHours(8)
        val end = monday.plusMinutes(570)
        val before = WidgetRenderer.scheduleAt(raw, start.minusNanos(1_000_000))
        assertFalse(before.inClass)
        assertEquals(start.ms(), before.nextRefresh)
        assertEquals(start.ms(), before.countdownUntil)
        val active = WidgetRenderer.scheduleAt(raw, start)
        assertTrue(active.inClass)
        assertEquals(listOf(true, false), active.rows.map { it.current })
        assertEquals("李老师", active.rows.first().teacher)
        assertEquals(-1, active.rows.first().color)
        assertEquals(end.ms(), active.countdownUntil)
        assertEquals(end.ms(), active.nextRefresh)
        val between = WidgetRenderer.scheduleAt(raw, end)
        assertFalse(between.inClass)
        assertEquals("英语", between.rows.single().name)
        assertEquals(monday.plusHours(10).ms(), between.countdownUntil)
        assertEquals(monday.plusHours(10).ms(), between.nextRefresh)
    }

    @Test
    fun overlappingCourseStartRepaintsBeforeFirstEnd() {
        val overlap = raw.replace("10:00", "08:30").replace("11:00", "09:00")
        val first = WidgetRenderer.scheduleAt(overlap, monday.plusHours(8))
        assertEquals(monday.plusMinutes(510).ms(), first.nextRefresh)
        assertEquals(monday.plusMinutes(570).ms(), first.countdownUntil)
        val both = WidgetRenderer.scheduleAt(overlap, monday.plusMinutes(510))
        assertTrue(both.rows.all { it.current })
        assertEquals(monday.plusHours(9).ms(), both.countdownUntil)
        val one = WidgetRenderer.scheduleAt(overlap, monday.plusHours(9))
        assertTrue(one.rows.single().current)
        assertEquals("数学", one.rows.single().name)
    }

    @Test
    fun tomorrowUsesNextWeekRowsAndStillRefreshesAtLocalMidnight() {
        val sunday = monday.minusSeconds(1)
        val preview = WidgetRenderer.scheduleAt(raw, sunday)
        assertTrue(preview.todays.isEmpty())
        assertTrue(preview.upcoming.isEmpty())
        assertTrue(preview.showingTomorrow)
        assertEquals(monday.toLocalDate(), preview.displayDate)
        assertEquals(listOf("数学", "英语"), preview.rows.map { it.name })
        assertEquals(monday.ms(), preview.nextRefresh)
        assertEquals(monday.plusHours(8).ms(), preview.countdownUntil)
        val today = WidgetRenderer.scheduleAt(raw, monday)
        assertFalse(today.showingTomorrow)
        assertEquals(preview.rows, today.rows)
        assertEquals(monday.plusHours(8).ms(), today.nextRefresh)
        assertTrue(WidgetSnapshot.schedule(raw, sunday, showTomorrow = false).rows.isEmpty())
    }

    @Test
    fun lastEndRespectsTomorrowOptOutAndNeverBorrowsTodaysHighlight() {
        val end = monday.plusHours(11)
        val preview = WidgetRenderer.scheduleAt(raw, end)
        assertEquals("物理", preview.rows.single().name)
        assertFalse(preview.inClass)
        assertEquals(monday.plusDays(1).ms(), preview.nextRefresh)
        val off = WidgetSnapshot.schedule(raw, end, showTomorrow = false)
        assertTrue(off.rows.isEmpty())
        assertFalse(off.showingTomorrow)
        assertNull(off.countdownUntil)
        assertEquals(monday.plusDays(1).ms(), off.nextRefresh)
    }

    @Test
    fun coursesWithUnspecifiedWeeksStayInsideSemester() {
        for (day in listOf(monday.minusWeeks(2), monday.plusWeeks(1))) {
            val snapshot = WidgetRenderer.scheduleAt(raw, day)
            assertTrue(snapshot.rows.isEmpty())
            assertTrue(WidgetRenderer.scheduleAt(raw, day.plusDays(1)).todays.isEmpty())
            assertEquals(day.plusDays(1).ms(), snapshot.nextRefresh)
        }
    }

    @Test
    fun badTimesRemainVisibleWithoutPhantomCountdownOrImmediateAlarm() {
        val bad = raw.replace("8:00", "24:00").replace("09:30", "09:61").replace("11:00", "09:59")
        val snapshot = WidgetRenderer.scheduleAt(bad, monday.plusHours(8))
        assertFalse(snapshot.inClass)
        assertNull(snapshot.countdownUntil)
        assertEquals(2, snapshot.rows.size)
        assertEquals(monday.plusDays(1).ms(), snapshot.nextRefresh)
    }

    @Test
    fun errorKeepsCachedValuesAndUsesLocalTimestampAcrossMidnight() {
        val schedule = WidgetSnapshot.schedule(raw, monday, failed = true)
        assertTrue(schedule.failed)
        assertEquals(2, schedule.rows.size)
        assertEquals("12/13 23:59", schedule.updated)
        val power = WidgetSnapshot.electricity(
            """{"state":"ok","degree":"0.00","room":"一栋 · 2楼 · 201","fetchedAt":${monday.ms()}}""",
            monday.plusMinutes(1), true,
        )
        assertTrue(power.failed)
        assertEquals("0.00", power.degree)
        assertEquals("一栋", power.build)
        assertEquals("2楼 · 201", power.room)
        assertEquals("00:00", power.updated)
        val legacy = WidgetSnapshot.electricity("""{"state":"ok","degree":"10","updated":"08:12"}""", monday, false)
        assertFalse(legacy.failed)
        assertEquals("08:12", legacy.updated)
    }

    @Test
    fun malformedAndExplicitlyEmptyCachesRemainDistinct() {
        val schedule = WidgetRenderer.scheduleAt("{", monday)
        assertTrue(schedule.failed)
        assertTrue(schedule.rows.isEmpty())
        assertEquals(monday.plusDays(1).ms(), schedule.nextRefresh)
        assertFalse(WidgetRenderer.scheduleAt("""{"state":"unsynced"}""", monday).failed)
        assertTrue(WidgetSnapshot.electricity("{", monday, false).failed)
        assertFalse(WidgetSnapshot.electricity("""{"state":"none"}""", monday, false).failed)
    }

    @Test
    fun localMidnightIsNotAlwaysTwentyFourHoursAway() {
        val spring = ZonedDateTime.of(2026, 3, 8, 0, 0, 0, 0, ZoneId.of("America/New_York"))
        assertEquals(spring.plusHours(23).ms(), WidgetRenderer.scheduleAt(null, spring).nextRefresh)
    }
}
