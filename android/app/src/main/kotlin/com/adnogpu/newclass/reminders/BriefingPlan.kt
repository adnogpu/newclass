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

private const val BRIEFING_WINDOW = 30 * 60_000L
// Android may batch an inexact alarm for an hour. Allow delivery jitter on
// the first attempt only. Failed sends still use the original retry window.
private const val INEXACT_WINDOW = 75 * 60_000L

/** The next regular occurrence survives even when today's retry is exhausted or registration fails. */
internal data class BriefingSlot(val nextAt: Long, val pendingAt: Long = 0L, val retryAt: Long = 0L) {
    fun pending(now: ZonedDateTime): Boolean {
        val at = now.toInstant().toEpochMilli()
        return pendingAt > 0L && pendingAt <= at && at < pendingAt + BRIEFING_WINDOW &&
            pendingAt >= now.toLocalDate().atStartOfDay(now.zone).toInstant().toEpochMilli()
    }
}

internal data class BriefingPlan(
    val due: List<Briefing>,
    val slots: Map<Briefing, BriefingSlot>,
    val sent: Set<String>,
) {
    val nextAt: Long? get() = slots.values.minOfOrNull { if (it.retryAt > 0L) it.retryAt else it.nextAt }
}

private fun ReminderConfig.minute(type: Briefing): Int? = when (type) {
    Briefing.MORNING -> morningMinute.takeIf { morningBriefing }
    Briefing.EVENING -> eveningMinute.takeIf { eveningBriefing }
}

/** Only 1.6.0's first refresh may infer eligibility from the shared alarm, using the old options. */
internal fun briefingPlan(
    config: ReminderConfig,
    now: ZonedDateTime,
    armedAt: Long?,
    sent: Set<String>,
    slots: Map<Briefing, BriefingSlot> = emptyMap(),
    previous: ReminderConfig = config,
    inexact: Boolean = false,
    post: (Briefing) -> Boolean = { true },
): BriefingPlan {
    val due = mutableListOf<Briefing>()
    val delivered = sent.toMutableSet()
    val upcoming = mutableMapOf<Briefing, BriefingSlot>()
    val day = now.toLocalDate()
    val current = now.toInstant().toEpochMilli()
    val midnight = day.plusDays(1).atStartOfDay(now.zone).toInstant().toEpochMilli()
    for (type in Briefing.entries) {
        val minute = config.minute(type) ?: continue
        val time = LocalTime.of(minute / 60, minute % 60)
        val today = day.atTime(time).atZone(now.zone).toInstant().toEpochMilli()
        // Rebuild tomorrow's civil time in case today fell in a DST gap.
        val tomorrow = day.plusDays(1).atTime(time).atZone(now.zone).toInstant().toEpochMilli()
        val unsent = type.event(day) !in sent
        upcoming[type] = BriefingSlot(if (unsent && today > current) today else tomorrow)
        val old = slots[type]
        val window = if (inexact && old?.pendingAt != today) INEXACT_WINDOW else BRIEFING_WINDOW
        if (!unsent || today > current || current >= today + window || previous.minute(type) != minute) continue
        val legacy = slots.isEmpty() && armedAt != null && armedAt <= today
        if (!legacy && old?.nextAt != today && old?.pendingAt != today) continue
        due += type
        if (runCatching { post(type) }.getOrDefault(false)) {
            delivered += type.event(day)
            continue
        }

        // One automatic retry. Other refreshes can recover until expiry without extending the window.
        val remaining = minOf(midnight, today + BRIEFING_WINDOW) - current
        if (remaining <= 0L) continue
        val retry = when {
            old?.pendingAt == today -> old.retryAt.takeIf { it > current } ?: 0L
            remaining < 2_000L -> 0L
            else -> current + minOf(5 * 60_000L, remaining / 2)
        }
        upcoming[type] = BriefingSlot(tomorrow, today, retry)
    }
    return BriefingPlan(due, upcoming, delivered)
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
