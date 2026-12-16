package com.adnogpu.newclass.reminders

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZonedDateTime

class BriefingPlanTest {
    private val morning = ZonedDateTime.parse("2026-12-13T07:00+08:00[Asia/Shanghai]")
    private val evening = morning.withHour(21)
    private val both = ReminderConfig(morningBriefing = true, eveningBriefing = true)
    private fun ZonedDateTime.millis() = toInstant().toEpochMilli()

    @Test
    fun independentOptInAndTimesRoundTripWithoutChangingExistingOptions() {
        val base = ReminderConfig(course = true)
        val early = base.updated(mapOf("morningBriefing" to true, "morningMinute" to 0L))
        assertEquals(base.copy(morningBriefing = true, morningMinute = 0), early)
        val late = early.updated(mapOf("eveningBriefing" to true, "eveningMinute" to 1439))
        assertEquals(early.copy(eveningBriefing = true, eveningMinute = 1439), late)
        assertEquals(late, ReminderConfig().updated(late.asMap()))
        assertEquals(late, late.updated(mapOf("morningMinute" to -1, "eveningMinute" to 1440)))
        assertEquals(late, late.updated(mapOf("morningMinute" to 60.5, "eveningBriefing" to "true")))
        assertEquals(late.copy(morningBriefing = false), late.updated(mapOf("morningBriefing" to false)))
    }

    @Test
    fun disablingCancelsAndEnablingDoesNotBackfill() {
        assertNull(briefingPlan(ReminderConfig(), morning, morning.millis(), emptySet()).nextAt)
        val enabled = briefingPlan(both, morning.plusMinutes(1), null, emptySet())
        assertTrue(enabled.due.isEmpty())
        assertEquals(evening.millis(), enabled.nextAt)
        val onlyMorning = briefingPlan(both.copy(eveningBriefing = false), morning, morning.millis(), emptySet())
        assertEquals(listOf(Briefing.MORNING), onlyMorning.due)
        assertEquals(morning.plusDays(1).millis(), onlyMorning.nextAt)
        val onlyEvening = briefingPlan(both.copy(morningBriefing = false), morning, morning.millis(), emptySet())
        assertTrue(onlyEvening.due.isEmpty())
        assertEquals(evening.millis(), onlyEvening.nextAt)
    }

    @Test
    fun sameMinuteSlotsDeduplicatePerCivilDayEvenAfterEditingTimeOrRewindingClock() {
        val same = both.copy(eveningMinute = both.morningMinute)
        val first = briefingPlan(same, morning, morning.millis(), emptySet())
        assertEquals(listOf(Briefing.MORNING, Briefing.EVENING), first.due)
        val sent = first.due.map { it.event(morning.toLocalDate()) }.toSet()
        val changed = same.copy(morningMinute = 450)
        val again = briefingPlan(changed, morning.minusMinutes(10), morning.millis(), sent)
        assertTrue(again.due.isEmpty())
        assertEquals(morning.plusDays(1).millis(), again.nextAt)
        val tomorrow = briefingPlan(changed, morning.plusDays(1), again.nextAt, sent)
        assertEquals(listOf(Briefing.EVENING), tomorrow.due)
        assertEquals(morning.plusDays(1).plusMinutes(30).millis(), tomorrow.nextAt)
    }

    @Test
    fun lateAlarmsExpireAndNextAlarmTracksLocalTimeAcrossDst() {
        assertTrue(briefingPlan(both, morning.plusMinutes(30), morning.millis(), emptySet()).due.isEmpty())
        val dst = ZonedDateTime.parse("2026-03-07T07:00-05:00[America/New_York]")
        val plan = briefingPlan(both.copy(eveningBriefing = false), dst.plusMinutes(29), dst.millis(), emptySet())
        assertEquals(listOf(Briefing.MORNING), plan.due)
        assertEquals(dst.plusHours(23).millis(), plan.nextAt)
    }

    @Test
    fun inexactFirstDeliveryToleratesBatchingButStillExpiresAndDeduplicates() {
        val armed = briefingPlan(both, morning.minusMinutes(1), null, emptySet())
        for (delay in listOf(1800L, 3600L, 4499L)) {
            val now = morning.plusSeconds(delay)
            val first = briefingPlan(both, now, armed.nextAt, emptySet(), armed.slots, inexact = true)
            assertEquals(listOf(Briefing.MORNING), first.due)
            assertEquals(setOf(Briefing.MORNING.event(now.toLocalDate())), first.sent)
            assertEquals(evening.millis(), first.nextAt)
            val duplicate = briefingPlan(both, now, armed.nextAt, first.sent, armed.slots, inexact = true)
            assertTrue(duplicate.due.isEmpty())
        }
        val expired = briefingPlan(both, morning.plusMinutes(75), armed.nextAt, emptySet(), armed.slots, inexact = true)
        assertTrue(expired.due.isEmpty())
        assertEquals(evening.millis(), expired.nextAt)
    }

    @Test
    fun inexactDeliveryDoesNotReviveExpiredRetriesOrSchedulePastOnes() {
        for (delay in listOf(0L, 30L, 60L)) {
            val now = morning.plusMinutes(delay)
            val failed = briefingPlan(both, now, morning.millis(), emptySet(), inexact = true) { false }
            assertEquals(listOf(Briefing.MORNING), failed.due)
            assertTrue(failed.sent.isEmpty())
            if (delay >= 30L) {
                assertEquals(BriefingSlot(morning.plusDays(1).millis()), failed.slots[Briefing.MORNING])
                assertEquals(evening.millis(), failed.nextAt)
            }
            val later = briefingPlan(both, morning.plusMinutes(61), failed.nextAt, failed.sent, failed.slots, inexact = true)
            assertTrue(later.due.isEmpty())
            assertEquals(evening.millis(), later.nextAt)
        }
    }

    @Test
    fun inexactWakeDoesNotCrossMidnightOrBackfillNewSlots() {
        val late = both.copy(morningBriefing = false, eveningMinute = 1439)
        val end = evening.withHour(23).withMinute(59)
        val armed = briefingPlan(late, end.minusMinutes(1), null, emptySet())
        val after = briefingPlan(late, end.plusMinutes(2), armed.nextAt, emptySet(), armed.slots, inexact = true)
        assertTrue(after.due.isEmpty())
        assertEquals(end.plusDays(1).millis(), after.nextAt)
        val old = both.copy(eveningBriefing = false)
        val early = briefingPlan(old, morning.minusMinutes(1), null, emptySet())
        val changed = briefingPlan(both.copy(eveningMinute = 425), morning.plusHours(1), early.nextAt,
            emptySet(), early.slots, old, inexact = true)
        assertEquals(listOf(Briefing.MORNING), changed.due)
    }

    @Test
    fun legacyWakePreservesUnchangedSlotsButNeverBackfillsNewOrEditedOnes() {
        val close = both.copy(eveningMinute = 425)
        val now = morning.plusMinutes(6)
        val migrated = briefingPlan(close, now, morning.millis(), emptySet())
        assertEquals(listOf(Briefing.MORNING, Briefing.EVENING), migrated.due)
        for (old in listOf(both, close.copy(eveningBriefing = false))) {
            val plan = briefingPlan(close, now, morning.millis(), emptySet(), previous = old)
            assertEquals(listOf(Briefing.MORNING), plan.due)
            assertEquals(morning.plusDays(1).plusMinutes(5).millis(), plan.slots[Briefing.EVENING]?.nextAt)
        }
        val changed = briefingPlan(close, now, null, emptySet(), previous = both)
        assertTrue(changed.due.isEmpty())
    }

    @Test
    fun failedRegistrationAndAnUnrelatedRefreshDoNotEraseAnOccurrence() {
        val first = briefingPlan(both, morning.minusMinutes(1), null, emptySet())
        assertEquals(morning.millis(), first.nextAt)
        assertEquals(evening.millis(), first.slots[Briefing.EVENING]?.nextAt)
        // No registered wake, e.g. AlarmManager failed, but a foreground refresh can deliver.
        val refreshed = briefingPlan(both.copy(power = true), morning, null, emptySet(), first.slots, both)
        assertEquals(listOf(Briefing.MORNING), refreshed.due)
        assertEquals(evening.millis(), refreshed.nextAt)
        val duplicate = briefingPlan(both, morning, morning.millis(), emptySet(), refreshed.slots)
        assertTrue(duplicate.due.isEmpty())
    }

    @Test
    fun failureGetsOneFixedRetryAndCanStillRecoverWithinTheOriginalWindow() {
        val failed = briefingPlan(both, morning, morning.millis(), emptySet()) { false }
        val retry = morning.plusMinutes(5)
        assertEquals(retry.millis(), failed.nextAt)
        assertTrue(failed.slots.getValue(Briefing.MORNING).pending(morning))
        val early = briefingPlan(both, morning.plusMinutes(2), failed.nextAt, emptySet(), failed.slots) { false }
        assertEquals(retry.millis(), early.nextAt)
        val exhausted = briefingPlan(both, retry, early.nextAt, emptySet(), early.slots) { false }
        assertEquals(evening.millis(), exhausted.nextAt)
        val last = morning.plusMinutes(30).minusNanos(1_000_000)
        val pending = exhausted.slots.getValue(Briefing.MORNING)
        assertTrue(pending.pending(last))
        assertFalse(pending.pending(morning.plusMinutes(30)))
        val recovered = briefingPlan(both, last, exhausted.nextAt, emptySet(), exhausted.slots)
        assertEquals(listOf(Briefing.MORNING), recovered.due)
        assertFalse(recovered.slots.getValue(Briefing.MORNING).pending(last))
        val expired = briefingPlan(both, morning.plusMinutes(30), exhausted.nextAt, emptySet(), exhausted.slots)
        assertTrue(expired.due.isEmpty())
        assertEquals(evening.millis(), expired.nextAt)
    }

    @Test
    fun sameMinuteFailuresAreIndependentAndChangingOrDisablingDropsOnlyThatRetry() {
        val same = both.copy(eveningMinute = both.morningMinute)
        val failed = briefingPlan(same, morning, morning.millis(), emptySet()) { type ->
            if (type == Briefing.MORNING) error("cache unavailable")
            true
        }
        assertEquals(listOf(Briefing.MORNING, Briefing.EVENING), failed.due)
        val sent = failed.sent
        assertEquals(setOf(Briefing.EVENING.event(morning.toLocalDate())), sent)
        val now = morning.plusMinutes(3)
        val restored = briefingPlan(same, now, failed.nextAt, sent, failed.slots)
        assertEquals(listOf(Briefing.MORNING), restored.due)
        assertEquals(sent + Briefing.MORNING.event(morning.toLocalDate()), restored.sent)
        val duplicate = briefingPlan(same, now, failed.nextAt, restored.sent, failed.slots)
        assertTrue(duplicate.due.isEmpty())
        for (changed in listOf(same.copy(morningMinute = 422), same.copy(morningBriefing = false))) {
            val updated = briefingPlan(changed, now, failed.nextAt, sent, failed.slots, same)
            assertTrue(updated.due.isEmpty())
            assertEquals(morning.plusDays(1).millis(), updated.nextAt)
            assertFalse(updated.slots.values.any { it.pending(now) })
        }
        val edited = briefingPlan(same.copy(eveningMinute = 430), now, failed.nextAt, sent, failed.slots, same)
        assertEquals(listOf(Briefing.MORNING), edited.due)
        assertEquals(morning.plusDays(1).millis(), edited.nextAt)
    }

    @Test
    fun retryDoesNotDisplaceAnotherSlotOrCrossMidnight() {
        val close = both.copy(eveningMinute = 422)
        val failure = briefingPlan(close, morning, morning.millis(), emptySet()) { false }
        assertEquals(morning.plusMinutes(2).millis(), failure.nextAt)
        val late = both.copy(morningBriefing = false, eveningMinute = 1439)
        val end = evening.withHour(23).withMinute(59)
        val midnight = end.plusMinutes(1)
        val pending = briefingPlan(late, end, end.millis(), emptySet()) { false }
        assertTrue(pending.nextAt!! in (end.millis() + 1) until midnight.millis())
        assertFalse(pending.slots.getValue(Briefing.EVENING).pending(midnight))
        val tomorrow = briefingPlan(late, midnight, pending.nextAt, emptySet(), pending.slots)
        assertTrue(tomorrow.due.isEmpty())
        assertEquals(end.plusDays(1).millis(), tomorrow.nextAt)
        val nextDay = briefingPlan(late, end.plusDays(1), pending.nextAt, emptySet(), pending.slots)
        assertEquals(listOf(Briefing.EVENING), nextDay.due)
    }

    @Test
    fun sundayPreviewUsesMondayTimetableAndFreshForecastAndIgnoresPrivateFields() {
        val data = mapOf(
            "today_schedule_json" to """{"state":"synced","semesterStart":"2026-12-07","maxWeek":2,"courses":[
                {"day":7,"weeks":[1],"name":"语文","start":1},
                {"day":1,"weeks":[2],"name":"实验","startTime":"08:30","start":1,"room":"A101"}]}""",
            "planner_tasks" to """[{"title":"交报告","due":${evening.plusHours(12).millis()},"note":"隐私"}]""",
            "planner_countdowns" to """[{"title":"调课","date":"2026-12-14","tentative":true}]""",
            "electricity_json" to """{"state":"ok","degree":"17.5","room":"隐私","updated":"19:00"}""",
            "campus_weather_v1" to """{"fetchedAt":"2026-12-13T21:00:00.000","data":{"utc_offset_seconds":28800,
                "current":{"time":"2026-12-13T21:00","temperature_2m":10},"daily":{"time":["2026-12-13","2026-12-14"],
                "temperature_2m_min":[2,8],"temperature_2m_max":[10,20],"weather_code":[0,61]}}}""",
        )
        val preview = Briefing.EVENING.body(data, evening)
        for (text in listOf("明日1 节课", "08:30 实验 A101", "交报告", "调课（暂定）", "电量缓存 17.5 度", "记得带伞")) {
            assertTrue(preview, text in preview)
        }
        for (text in listOf("隐私", "语文")) assertFalse(text in preview)
        val today = Briefing.MORNING.body(data, morning)
        assertTrue("语文" in today)
        assertFalse("交报告" in today)
        assertFalse("记得带伞" in Briefing.EVENING.body(data, evening.plusHours(1)))
        assertEquals("课表未同步", Briefing.EVENING.body(data.mapValues { "{" }, evening))
    }
}
