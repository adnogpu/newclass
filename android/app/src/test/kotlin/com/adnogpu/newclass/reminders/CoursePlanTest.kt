package com.adnogpu.newclass.reminders

import java.time.ZoneId
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CoursePlanTest {
    private val monday = ZonedDateTime.of(2026, 12, 14, 0, 0, 0, 0, ZoneId.of("Asia/Shanghai"))
    private val lesson = """{"name":"化学 & 实验","day":1,"start":1,"end":2,"room":"A#1",
        "teacher":"张老师","startTime":"8:00","weeks":[3,2,2]}"""

    private fun schedule(vararg courses: String) = """
        {"state":"synced","semester":"2026-2027-1","semesterStart":"2026-12-09",
         "week":1,"maxWeek":3,"courses":[${courses.joinToString(",")}]}
    """.trimIndent()

    private fun ZonedDateTime.millis() = toInstant().toEpochMilli()

    @Test
    fun computesWeekFromMondayAndPreservesCourseLocator() {
        val now = monday.plusHours(8).minusMinutes(10)
        val raw = schedule(lesson, lesson)
        assertEquals(now.millis(), coursePlan(raw, now.minusSeconds(1), 10).nextAt)
        val plan = coursePlan(raw, now, 10)
        assertEquals(now.plusWeeks(1).millis(), plan.nextAt)
        assertEquals(
            mapOf(
                "semester" to "2026-2027-1", "date" to "2026-12-14", "week" to "2",
                "day" to "1", "start" to "1", "end" to "2", "name" to "化学 & 实验",
                "room" to "A#1", "teacher" to "张老师",
            ),
            plan.due.single().parameters(),
        )
    }

    @Test
    fun delayedDeliverySkipsStartedLessonsAndStillFindsNextAlarm() {
        val raw = schedule(lesson)
        val start = monday.plusHours(8)
        assertEquals(1, coursePlan(raw, start.minusSeconds(1), 10).due.size)
        val late = coursePlan(raw, start, 10)
        assertTrue(late.due.isEmpty())
        assertEquals(start.plusWeeks(1).minusMinutes(10).millis(), late.nextAt)
        assertEquals(CoursePlan(), coursePlan(raw, start.plusWeeks(1), 10))
        assertEquals(CoursePlan(), coursePlan(raw, start.plusWeeks(2), 10))
    }

    @Test
    fun emptyWeeksStopAtSemesterEndAndLeadTimeCanCrossMidnight() {
        val raw = schedule("""{"name":"实验","start":1,"day":1,"startTime":"00:05","weeks":[]}""")
        val lastMonday = monday.plusWeeks(1)
        val trigger = lastMonday.minusMinutes(5)
        assertEquals(trigger.millis(), coursePlan(raw, trigger.minusSeconds(1), 10).nextAt)
        val plan = coursePlan(raw, trigger, 10)
        assertEquals(lastMonday.plusMinutes(5), plan.due.single().startsAt)
        assertNull(plan.nextAt)
        assertEquals(monday.minusWeeks(1).minusMinutes(5).millis(),
            coursePlan(raw, monday.minusWeeks(5), 10).nextAt)
    }

    @Test
    fun timezoneChangeKeepsWallClockAndParallelCoursesRemainDistinct() {
        val raw = schedule(lesson, lesson.replace("化学 & 实验", "物理"), lesson.replace("8:00", "09:10"))
        for (zone in listOf("Asia/Shanghai", "America/New_York")) {
            val local = monday.withZoneSameLocal(ZoneId.of(zone))
            val trigger = local.plusHours(8).minusMinutes(20)
            assertEquals(trigger.millis(), coursePlan(raw, local, 20).nextAt)
            val plan = coursePlan(raw, trigger, 20)
            assertEquals(2, plan.due.size)
            assertEquals(local.plusHours(8).plusMinutes(50).millis(), plan.nextAt)
        }
    }

    @Test
    fun adjacentSectionsShareOnlyTheFirstReminderInWeeksWhereBothMeet() {
        val second = lesson.replace("\"start\":1,\"end\":2", "\"start\":3,\"end\":4").replace("8:00", "10:00")
        val first = lesson.replace("[3,2,2]", "[2]")
        val raw = schedule(second, first)
        val atSecond = monday.plusHours(10).minusMinutes(10)
        val before = coursePlan(raw, monday.plusHours(8).minusMinutes(10), 10)
        assertEquals(1, before.due.single().start)
        assertEquals(atSecond.plusWeeks(1).millis(), before.nextAt)
        assertTrue(coursePlan(raw, atSecond, 10).due.isEmpty())
        assertEquals(3, coursePlan(raw, atSecond.plusWeeks(1), 10).due.single().start)
        val otherRoom = schedule(first, second.replace("A#1", "B#1"))
        assertEquals("B#1", coursePlan(otherRoom, atSecond, 10).due.single().room)
    }

    @Test
    fun previewAndInClassShareOneDismissalIdentityAndRespectEarlierReminders() {
        val raw = schedule(lesson.replace("\"startTime\"", "\"endTime\":\"09:40\",\"startTime\""))
        val start = monday.plusHours(8)
        val preview = start.minusMinutes(10)
        val early = coursePlan(raw, start.minusMinutes(30), 30, true)
        assertEquals(1, early.due.size)
        assertNull(early.current)
        assertEquals(preview.millis(), early.nextAt)
        assertEquals(preview.millis(), coursePlan(raw, preview.minusSeconds(1), null, true).nextAt)
        val active = coursePlan(raw, start, 10, true).current!!
        assertTrue(!active.upcoming)
        assertEquals(start.plusMinutes(100), active.target)
        for (lead in listOf(5, 10, 30, null)) {
            val plan = coursePlan(raw, preview, lead, true)
            val live = plan.current!!
            assertTrue(live.upcoming)
            assertEquals(start, live.target)
            assertEquals(if (lead == 5) start.minusMinutes(5).millis() else start.millis(), plan.nextAt)
            assertTrue(plan.due.isEmpty())
            assertTrue(coursePlan(raw, start.minusMinutes(4), lead, true).due.isEmpty())
            assertEquals(active.course.parameters(), live.course.parameters())
            assertEquals(early.due.single(), live.course)
        }
    }

    @Test
    fun previewCrossesMidnightAndDoesNotSuppressParallelCourses() {
        val first = """{"name":"实验","start":1,"day":1,"startTime":"00:05","endTime":"01:00"}"""
        val raw = schedule(first, first.replace("实验", "化学"))
        val plan = coursePlan(raw, monday.minusMinutes(5), 10, true)
        assertTrue(plan.current!!.upcoming)
        assertEquals(monday.plusMinutes(5).millis(), plan.nextAt)
        assertEquals(setOf("实验", "化学"), setOf(plan.current.course.name, plan.due.single().name))
    }

    @Test
    fun liveOnlyUsesOneBlockAndRetainsOriginalSectionForTheDeepLink() {
        val first = lesson.replace("\"startTime\"", "\"endTime\":\"09:40\",\"startTime\"")
        val second = first.replace("\"start\":1,\"end\":2", "\"start\":3,\"end\":4")
            .replace("8:00", "10:00").replace("09:40", "12:00")
        val other = first.replace("A#1", "B#2").replace("\"day\":1", "\"day\":2")
        val raw = schedule(second, second, first, other)
        val start = monday.plusHours(8)
        val before = coursePlan(raw, start.minusMinutes(1), null, true)
        assertTrue(before.due.isEmpty())
        assertEquals(start.millis(), before.nextAt)
        val middle = start.plusHours(2)
        val plan = coursePlan(raw, middle, null, true)
        val active = plan.current!!
        assertEquals("2", active.course.parameters()["end"])
        assertEquals(50, active.progress(middle))
        assertEquals(middle.plusMinutes(10).millis(), active.nextProgress(middle))
        assertEquals("B#2", active.next?.room)
        assertEquals(start.plusHours(4).millis(), plan.nextAt)
        assertNull(coursePlan(raw, start.plusHours(4), null, true).current)
        assertNull(coursePlan(raw, middle, 10).current)
    }

    @Test
    fun crossWeekEndRetainsSundayLessonAndMondayAdvanceAlarm() {
        val sunday = """{"name":"实验","start":1,"day":7,"startTime":"23:30","endTime":"00:20","weeks":[2]}"""
        val next = """{"name":"讨论","room":"B","start":2,"day":1,"startTime":"00:25","endTime":"01:00","weeks":[3]}"""
        val raw = schedule(sunday, next)
        val midnight = monday.plusWeeks(1)
        val plan = coursePlan(raw, midnight.minusMinutes(5), 30, true)
        assertEquals("讨论", plan.due.single().name)
        assertEquals("B", plan.current!!.next?.room)
        assertEquals(midnight.plusMinutes(15).millis(), plan.nextAt)
        val overlap = coursePlan(raw, midnight.plusMinutes(15), 30, true)
        assertEquals("实验", overlap.current!!.course.name)
        assertEquals(midnight.plusMinutes(20).millis(), overlap.nextAt)
        assertTrue(coursePlan(raw, midnight.plusMinutes(20), 30, true).current!!.upcoming)
        assertEquals("实验", coursePlan(raw, midnight, 10, true).current!!.course.name)
        assertEquals(midnight.plusMinutes(15).millis(), coursePlan(raw, midnight, 10, true).nextAt)
        assertEquals(CoursePlan(), coursePlan(raw, midnight.plusHours(1), 30, true))
    }

    @Test
    fun noMadeUpLiveDurationWhenEndIsMissingOrMalformed() {
        val invalid = lesson.replace("\"startTime\"", "\"endTime\":\"07:30\",\"startTime\"")
        assertEquals(CoursePlan(), coursePlan(schedule(invalid, lesson), monday, null, true))
        val plan = coursePlan(schedule(lesson), monday.plusHours(8).minusMinutes(1), 10, true)
        assertEquals(1, plan.due.size)
        assertNull(plan.current)
    }

    @Test
    fun skipsMalformedSnapshotsAndEntriesWithoutInventingLessonTimes() {
        for (raw in listOf(null, "{", """{"state":"unsynced"}""", schedule(lesson).replace("2026-12-09", "invalid"))) {
            assertEquals(CoursePlan(), coursePlan(raw, monday, 10))
        }
        val raw = schedule(
            "null", lesson.replace("8:00", "24:00"), lesson.replace("8:00", ""),
            lesson.replace("[3,2,2]", "[0,4]"), lesson.replace("\"day\":1", "\"day\":8"),
            lesson.replace("8:00", "10:30"),
        )
        assertEquals(monday.plusHours(10).plusMinutes(20).millis(), coursePlan(raw, monday, 10).nextAt)
    }
}
