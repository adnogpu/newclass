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
