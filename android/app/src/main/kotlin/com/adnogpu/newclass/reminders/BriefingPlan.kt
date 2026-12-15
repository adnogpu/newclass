package com.adnogpu.newclass.reminders

import com.adnogpu.newclass.widget.PlannerWidgets
import com.adnogpu.newclass.widget.WidgetSnapshot
import com.adnogpu.newclass.widget.WidgetWeather
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import kotlin.math.roundToInt

internal enum class Briefing(val title: String) {
    MORNING("早间简报"), EVENING("晚间简报");

    fun event(day: LocalDate) = "$name/$day"
    fun target(day: LocalDate): LocalDate = if (this == EVENING) day.plusDays(1) else day
}

internal data class BriefingPlan(val due: List<Briefing>, val nextAt: Long?)

/** One local-time alarm covers both slots. Don't backfill a missed day or a newly enabled slot. */
internal fun briefingPlan(
    config: ReminderConfig,
    now: ZonedDateTime,
    armedAt: Long?,
    sent: Set<String>,
): BriefingPlan {
    val due = mutableListOf<Briefing>()
    val upcoming = mutableListOf<Long>()
    fun slot(type: Briefing, minute: Int) {
        val time = LocalTime.of(minute / 60, minute % 60)
        val day = now.toLocalDate()
        val today = day.atTime(time).atZone(now.zone)
        val millis = today.toInstant().toEpochMilli()
        if (type.event(day) !in sent) {
            if (today.isAfter(now)) {
                upcoming += millis
                return
            }
            // A delayed alarm can cover a second slot due in the same interval.
            if (armedAt != null && armedAt <= millis && now.isBefore(today.plusMinutes(30))) due += type
        }
        // Construct the next civil time again in case today's wall time fell in a DST gap.
        upcoming += day.plusDays(1).atTime(time).atZone(now.zone).toInstant().toEpochMilli()
    }
    if (config.morningBriefing) slot(Briefing.MORNING, config.morningMinute)
    if (config.eveningBriefing) slot(Briefing.EVENING, config.eveningMinute)
    return BriefingPlan(due, upcoming.minOrNull())
}

private val clock = DateTimeFormatter.ofPattern("HH:mm")

/** Read only the existing widget projections. The receiver never starts Flutter or performs I/O over HTTP. */
internal fun Briefing.body(data: Map<String, *>, now: ZonedDateTime): String {
    val target = target(now.toLocalDate())
    val start = target.atStartOfDay(now.zone)
    val label = if (this == Briefing.EVENING) "明日" else "今日"
    val schedule = WidgetSnapshot.schedule(data["today_schedule_json"] as? String, start, showTomorrow = false)
    val courses = schedule.todays
    val first = courses.firstOrNull()
    val lessons = when {
        !schedule.synced -> "课表未同步"
        first == null -> "${label}无课"
        else -> {
            val time = first.startTime?.format(clock) ?: first.section.ifBlank { "第${first.start}节" }
            val detail = listOf(time, first.name.take(32), first.room.take(24)).filter { it.isNotBlank() }
            "$label${courses.size} 节课 · 首课 ${detail.joinToString(" ")}"
        }
    }
    val until = target.plusDays(1).atStartOfDay(now.zone).toInstant().toEpochMilli()
    val tasks = PlannerWidgets.rows(data["planner_tasks"] as? String, true, now).filter { it.at < until }
    val late = tasks.count { it.late }
    val next = tasks.firstOrNull { !it.late }
    val deadlines = listOfNotNull(
        if (late > 0) "$late 项已逾期" else null,
        next?.let { "${tasks.size - late} 项待办 · ${it.title.take(28)} ${it.detail}" },
    ).joinToString("，").ifBlank { null }
    val calendar = PlannerWidgets.rows(data["planner_countdowns"] as? String, false, start).firstOrNull()
    val power = WidgetSnapshot.electricity(data["electricity_json"] as? String, now, false)
    val degree = power.degree.toDoubleOrNull()?.takeIf { it.isFinite() }
    return listOfNotNull(
        lessons,
        briefingWeather(data["campus_weather_v1"] as? String, now, target),
        deadlines,
        calendar?.let {
            val date = java.time.Instant.ofEpochMilli(it.at).atZone(now.zone).toLocalDate()
            val detail = when {
                date < target -> "进行中"
                date == target -> label
                else -> "${date.monthValue}月${date.dayOfMonth}日"
            }
            "${it.title.take(42)} · $detail"
        },
        if (degree != null) "电量缓存 ${power.degree} 度 ${power.updated}" else null,
    ).joinToString("\n")
}

private fun briefingWeather(raw: String?, now: ZonedDateTime, target: LocalDate): String? = runCatching {
    if (raw == null || WidgetWeather.from(raw, now)?.stale != false) return null
    val daily = JSONObject(raw).getJSONObject("data").getJSONObject("daily")
    val index = if (target == now.toLocalDate()) 0 else 1
    if (daily.getJSONArray("time").getString(index) != target.toString()) return null
    val low = daily.getJSONArray("temperature_2m_min").getDouble(index)
    val high = daily.getJSONArray("temperature_2m_max").getDouble(index)
    if (low !in -90.0..65.0 || high !in low..65.0) return null
    val rain = daily.optJSONArray("precipitation_probability_max")?.optInt(index)
    val tip = when (daily.optJSONArray("weather_code")?.optInt(index)) {
        95, 96, 99 -> "留意雷雨"
        56, 57, 66, 67, 71, 73, 75, 77, 85, 86 -> "注意防滑保暖"
        45, 48 -> "有雾，提前出门"
        51, 53, 55, 61, 63, 65, 80, 81, 82 -> "记得带伞"
        else -> when {
            rain != null && rain in 50..100 -> "记得带伞"
            high >= 30 -> "注意防晒补水"
            low <= 10 -> "出门多穿一层"
            else -> "留意天气变化"
        }
    }
    "${low.roundToInt()}°–${high.roundToInt()}° · $tip · Open-Meteo"
}.getOrNull()
