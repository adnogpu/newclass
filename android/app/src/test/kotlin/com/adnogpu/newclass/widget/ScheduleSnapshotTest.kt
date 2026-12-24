package com.adnogpu.newclass.widget

import java.time.ZoneId
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ScheduleSnapshotTest {
    private val monday = ZonedDateTime.of(2026, 12, 14, 0, 0, 0, 0, ZoneId.of("Asia/Shanghai"))
    private val schedule = """
        {"state":"synced","semesterStart":"2026-12-07","week":1,"courses":[
          {"name":"上周课程","weeks":[1],"day":1,"start":1,"endTime":"09:00"},
          {"name":"英语","weeks":[2],"day":1,"start":3,"endTime":"10:00"},
          {"name":"数学","weeks":[2],"day":1,"start":1,"endTime":"09:00"}
        ]}
    """.trimIndent()

    @Test
    fun emptySundayRefreshesAtLocalMidnightEvenWhenUtcIsStillSunday() {
        val sunday = WidgetRenderer.scheduleAt(schedule, monday.minusSeconds(1))
        assertTrue(sunday.synced)
        assertTrue(sunday.todays.isEmpty())
        assertEquals(monday.toInstant().toEpochMilli(), sunday.nextRefresh)
        for (time in listOf(monday, monday.plusMinutes(30))) {
            val snapshot = WidgetRenderer.scheduleAt(schedule, time)
            assertEquals(monday.toLocalDate(), snapshot.date)
            assertEquals(listOf("数学", "英语"), snapshot.upcoming.map { it.name })
            assertEquals(monday.plusHours(9).toInstant().toEpochMilli(), snapshot.nextRefresh)
        }
    }

    @Test
    fun endOfLessonRemovesOnlyFinishedCoursesAndSchedulesNextBoundary() {
        val firstEnd = WidgetRenderer.scheduleAt(schedule, monday.plusHours(9))
        assertEquals(listOf("英语"), firstEnd.upcoming.map { it.name })
        assertEquals(monday.plusHours(10).toInstant().toEpochMilli(), firstEnd.nextRefresh)
        val lastEnd = WidgetRenderer.scheduleAt(schedule, monday.plusHours(10))
        assertEquals(2, lastEnd.todays.size)
        assertTrue(lastEnd.upcoming.isEmpty())
        assertEquals(monday.plusDays(1).toInstant().toEpochMilli(), lastEnd.nextRefresh)
    }

    private val friday = monday.plusDays(25) // 2027-01-08
    private val math = """{"date":"2027-01-08","start":"09:00","end":"11:00","name":"高等数学","room":"A301","seat":"037"}"""
    private val examOnly = """{"state":"synced","semesterStart":"2026-12-07","maxWeek":2,"courses":[],"exams":[$math]}"""
    private fun ZonedDateTime.ms() = toInstant().toEpochMilli()

    @Test
    fun examsOutsideTeachingWeeksUseBeijingTimeEvenOnAnotherDeviceDay() {
        val device = friday.withZoneSameInstant(ZoneId.of("America/Los_Angeles"))
        val before = WidgetRenderer.scheduleAt(examOnly, device)
        assertTrue(before.synced)
        assertNull(before.week)
        assertNull(before.next)
        assertTrue(before.days.all { it.isEmpty() })
        assertEquals(friday.toLocalDate(), before.displayDate)
        assertFalse(before.showingTomorrow)
        assertEquals(1, before.examCount)
        val row = before.rows.single()
        assertEquals("037", row.examSeat)
        assertEquals("A301", row.room)
        assertEquals("高等数学", row.name)
        assertTrue(before.examTimer)
        assertFalse(row.current)
        assertEquals(friday.plusHours(9).ms(), before.nextRefresh)
        assertEquals(before.nextRefresh, before.countdownUntil)
        assertEquals("09:00 · 约9时0分", WidgetRenderer.minuteClock(before.countdownUntil, device.withZoneSameInstant(before.zone)))
        val active = WidgetRenderer.scheduleAt(examOnly, device.plusHours(9))
        assertTrue(active.rows.single().current)
        assertTrue(active.examTimer)
        assertEquals(friday.plusHours(11).ms(), active.nextRefresh)
        assertEquals(active.nextRefresh, active.countdownUntil)
        val after = WidgetRenderer.scheduleAt(examOnly, device.plusHours(11))
        assertTrue(after.rows.isEmpty())
        assertEquals(1, after.todays.size)
        assertFalse(after.examTimer)
        assertNull(after.countdownUntil)
        assertEquals(friday.plusDays(1).ms(), after.nextRefresh)
    }

    @Test
    fun multipleExamsMergeChronologicallyWithoutChangingLessonWidgets() {
        val afternoon = math.replace("09:00", "14:00").replace("11:00", "16:00").replace("高等数学", "英语")
        val raw = """{"state":"synced","courses":[
            {"day":5,"name":"物理","start":3,"startTime":"11:20","endTime":"12:00"},
            {"day":5,"name":"编程","start":1,"startTime":"08:00","endTime":"08:45"},
            {"day":6,"name":"明天的课","start":1,"startTime":"07:00","endTime":"08:00"}
        ],"exams":[$afternoon,$math]}"""
        val early = WidgetRenderer.scheduleAt(raw, friday)
        assertEquals(listOf("编程", "高等数学", "物理", "英语"), early.rows.map { it.name })
        assertEquals(2, early.examCount)
        assertFalse(early.examTimer)
        assertEquals(listOf("编程", "物理"), early.days[4].map { it.name })
        val morning = WidgetRenderer.scheduleAt(raw, friday.plusHours(9))
        assertTrue(morning.examTimer)
        assertEquals("物理", morning.next?.course?.name)
        val noon = WidgetRenderer.scheduleAt(raw, friday.plusHours(12))
        assertFalse(noon.showingTomorrow)
        assertEquals("英语", noon.rows.single().name)
        assertEquals(friday.plusHours(14).ms(), noon.countdownUntil)
        val evening = WidgetRenderer.scheduleAt(raw, friday.plusHours(16))
        assertTrue(evening.showingTomorrow)
        assertFalse(evening.examTimer)
        assertEquals("明天的课", evening.rows.single().name)
    }

    @Test
    fun sharedCacheKeepsExamAndLessonTimersSeparateOnATie() {
        val raw = """{"state":"synced","courses":[
            {"day":5,"name":"编程","start":1,"startTime":"09:00","endTime":"12:00"}
        ],"exams":[$math]}"""
        val input = WidgetSnapshot.ScheduleInput(raw, friday.plusHours(9), failed = true)
        val daily = input.snapshot()
        assertTrue(daily.failed)
        assertEquals(listOf("高等数学", "编程"), daily.rows.map { it.name })
        assertTrue(daily.rows.all { it.current })
        assertTrue(daily.examTimer)
        assertEquals(friday.plusHours(11).ms(), daily.countdownUntil)
        val lessons = input.snapshot(includeExams = false)
        assertEquals("编程", lessons.rows.single().name)
        assertFalse(lessons.examTimer)
        assertEquals(friday.plusHours(12).ms(), lessons.countdownUntil)
    }

    @Test
    fun previewAndOptOutRespectTheDisplayedDayAtMidnight() {
        val thursday = friday.minusSeconds(1)
        val preview = WidgetRenderer.scheduleAt(examOnly, thursday)
        assertTrue(preview.showingTomorrow)
        assertEquals(friday.toLocalDate(), preview.displayDate)
        assertEquals(friday.ms(), preview.nextRefresh)
        assertEquals(friday.plusHours(9).ms(), preview.countdownUntil)
        assertTrue(preview.examTimer)
        val off = preview.forDisplay(false)
        assertEquals(WidgetSnapshot.schedule(examOnly, thursday, showTomorrow = false), off)
        assertTrue(off.rows.isEmpty())
        assertFalse(off.examTimer)
        assertNull(off.countdownUntil)
        assertEquals(preview.rows, WidgetRenderer.scheduleAt(examOnly, friday).rows)
        assertTrue(WidgetRenderer.scheduleAt(examOnly, friday.plusDays(1)).rows.isEmpty())
    }

    @Test
    fun changedSeatAndRevokedExamInvalidateTheCachedListImmediately() {
        val original = WidgetRenderer.scheduleAt(examOnly, friday)
        val refresh = WidgetRefresh(friday.ms(), 0, original.nextRefresh, setOf(5), mapOf("today_schedule_json" to examOnly))
        val changed = examOnly.replace("037", "001")
        for (raw in listOf(changed, examOnly.replace(math, ""), examOnly.substringBefore(",\"exams\"") + "}")) {
            assertFalse(refresh.covers(intArrayOf(5), mapOf("today_schedule_json" to raw), friday.ms() + 1, 1))
            val updated = WidgetRenderer.scheduleAt(raw, friday)
            assertNotEquals(original.rows.hashCode(), updated.rows.hashCode())
            if (raw == changed) assertEquals("001", updated.rows.single().examSeat)
            else {
                assertTrue(updated.rows.isEmpty())
                assertNull(updated.countdownUntil)
            }
        }
        assertTrue(WidgetRenderer.scheduleAt(examOnly.replace("synced", "unsynced"), friday).rows.isEmpty())
    }

    @Test
    fun malformedExamsDoNotBlockValidRowsOrCreateAlarms() {
        val bad = listOf("null", "{}", math.replace("09:00", "24:00"), math.replace("11:00", "08:00"),
            math.replace("11:00", ""), math.replace("2027-01-08", "2027-01-32"))
        val valid = math.replace("037", "").replace("A301", "")
        val input = examOnly.replace(math, (bad + valid).joinToString(","))
        val snapshot = WidgetRenderer.scheduleAt(input, friday)
        assertTrue(snapshot.rows.single().isExam)
        assertEquals("", snapshot.rows.single().examSeat)
        assertEquals(friday.plusHours(9).ms(), snapshot.nextRefresh)
        assertTrue(WidgetRenderer.scheduleAt(input, friday.plusHours(12)).rows.isEmpty())
    }

    @Test
    fun unsyncedScheduleStillSchedulesMidnight() {
        val snapshot = WidgetRenderer.scheduleAt(null, monday.minusMinutes(1))
        assertFalse(snapshot.synced)
        assertTrue(snapshot.upcoming.isEmpty())
        assertEquals(monday.toInstant().toEpochMilli(), snapshot.nextRefresh)
    }
}
