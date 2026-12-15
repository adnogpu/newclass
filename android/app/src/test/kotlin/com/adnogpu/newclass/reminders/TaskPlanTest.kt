package com.adnogpu.newclass.reminders

import java.time.ZoneId
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TaskPlanTest {
    private val base = ZonedDateTime.of(2026, 12, 14, 8, 0, 0, 0, ZoneId.of("Asia/Shanghai"))
    private fun ZonedDateTime.ms() = toInstant().toEpochMilli()
    private fun item(
        id: String = "1",
        due: ZonedDateTime = base,
        remind: ZonedDateTime? = due.minusMinutes(15),
        weekly: Boolean = false,
    ) = """{"id":"$id","title":"复习","due":${due.ms()},"remind":${remind?.ms()},"weekly":$weekly}"""

    @Test
    fun nextAlarmIsReplacedByEditsOrCancelledWhenNothingRemains() {
        val now = base.minusWeeks(10)
        val raw = "[${item()},${item("2", base.plusWeeks(7))}]"
        assertEquals(base.minusMinutes(15).ms(), taskPlan(raw, now).nextAt)
        assertEquals(base.plusWeeks(7).minusMinutes(15).ms(), taskPlan(raw, base).nextAt)
        assertEquals(base.minusMinutes(5).ms(), taskPlan("[${item(remind = base.minusMinutes(5))}]", now).nextAt)
        for (invalid in listOf(null, "[", "[]", "[${item(remind = null)}]", "[${item(remind = base.plusMinutes(1))}]")) {
            assertEquals(TaskPlan(), taskPlan(invalid, now))
        }
    }

    @Test
    fun weeksWithoutOpeningDoNotBackfillMissedOccurrencesOrLoseNextAlarm() {
        val trigger = base.plusWeeks(42).minusMinutes(15)
        val raw = "[${item(weekly = true)},${item("2")}]"
        val early = taskPlan(raw, trigger.minusSeconds(1))
        assertTrue(early.current.isEmpty())
        assertEquals(trigger.ms(), early.nextAt)
        val plan = taskPlan(raw, trigger)
        assertEquals(trigger.plusWeeks(1).ms(), plan.nextAt)
        assertEquals(trigger.ms(), plan.current.single().remind)
        assertTrue(plan.current.single().isDue(trigger.ms()))
        assertFalse(plan.current.single().isDue(trigger.plusMinutes(5).ms()))
        assertTrue(taskPlan(raw, trigger.plusMinutes(16)).current.isEmpty())
        val advanced = item(due = base.plusWeeks(42), weekly = true)
        assertEquals(plan, taskPlan("[$advanced]", trigger))
    }

    @Test
    fun simultaneousDeadlinesSurviveDuplicatesAndAStaleAdvanceReminderStopsAtDue() {
        val exact = item(remind = base)
        val other = item("other", remind = base)
        val advance = item("past", remind = base.minusMinutes(1))
        val plan = taskPlan("[null,$exact,$exact,$other,$advance]", base)
        assertNull(plan.nextAt)
        assertEquals(listOf("1", "other"), plan.current.map { it.id })
        assertTrue(plan.current.all { it.isDue(base.plusSeconds(2).ms()) })
        assertFalse(plan.current.any { it.isDue(base.plusMinutes(1).ms()) })
    }

    @Test
    fun weeklyLeadPreservesLocalDeadlineAcrossDaylightSaving() {
        val due = ZonedDateTime.of(2026, 3, 1, 8, 0, 0, 0, ZoneId.of("America/New_York"))
        val raw = "[${item(due = due, remind = due.minusHours(12), weekly = true)}]"
        val trigger = due.plusWeeks(1).minusHours(12)
        assertEquals(trigger.ms(), taskPlan(raw, due).nextAt)
        assertEquals(due.plusWeeks(1).ms(), taskPlan(raw, trigger).current.single().due)
    }
}
