package com.adnogpu.newclass.widget

import org.json.JSONArray
import org.json.JSONObject
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.format.ResolverStyle
import java.time.temporal.ChronoUnit
import java.time.temporal.TemporalAdjusters
import java.util.Locale

internal enum class WidgetSize {
    COMPACT, WIDE, LARGE;

    companion object {
        fun fromDp(width: Int, height: Int): WidgetSize = when {
            width < 220 -> COMPACT
            height < 220 -> WIDE
            else -> LARGE
        }
    }
}

internal data class WidgetStyle(val palette: String, val opacity: Int, val showTomorrow: Boolean) {
    companion object {
        fun from(data: Map<String, *>): WidgetStyle = WidgetStyle(
            palette = data["widget_palette"] as? String ?: "system",
            opacity = (data["widget_opacity"] as? Int ?: 100).coerceIn(0, 100),
            showTomorrow = data["widget_show_tomorrow"] as? Boolean ?: true,
        )
    }
}

data class WidgetCourse(
    val name: String,
    val room: String,
    val start: Int,
    val section: String,
    val startTime: LocalTime?,
    val endTime: LocalTime?,
    val teacher: String = "",
    val current: Boolean = false,
    val color: Int? = null,
)

data class ScheduleSnapshot(
    val date: LocalDate,
    val synced: Boolean,
    val todays: List<WidgetCourse>,
    val upcoming: List<WidgetCourse>,
    val nextRefresh: Long,
    val tomorrow: List<WidgetCourse> = emptyList(),
    val countdownUntil: Long? = null,
    val updated: String = "",
    val failed: Boolean = false,
) {
    val showingTomorrow get() = tomorrow.isNotEmpty()
    val displayDate get() = if (showingTomorrow) date.plusDays(1) else date
    val rows get() = if (showingTomorrow) tomorrow else upcoming
    val inClass get() = upcoming.any { it.current }
}

internal data class ElectricitySnapshot(
    val degree: String = "",
    val build: String = "",
    val room: String = "",
    val updated: String = "",
    val failed: Boolean = false,
)

// Parse once at a single local instant. Neither an adapter bind nor a second widget
// should advance the day independently of the date, countdown and alarm.
internal object WidgetSnapshot {
    private val parseClock = DateTimeFormatter.ofPattern("H:mm", Locale.ROOT)
        .withResolverStyle(ResolverStyle.STRICT)
    private val clock = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT)
    private val stamp = DateTimeFormatter.ofPattern("M/d HH:mm", Locale.ROOT)

    private fun String.asTime() = runCatching { LocalTime.parse(this, parseClock) }.getOrNull()
    private fun String?.asJson() = this?.let { runCatching { JSONObject(it) }.getOrNull() }
    private fun JSONObject.text(key: String) = if (isNull(key)) "" else optString(key).trim()

    private fun JSONObject.updated(now: ZonedDateTime): String {
        val millis = optLong("fetchedAt", 0L)
        if (millis <= 0) return text("updated")
        val time = Instant.ofEpochMilli(millis).atZone(now.zone)
        return time.format(if (time.toLocalDate() == now.toLocalDate()) clock else stamp)
    }

    fun electricity(raw: String?, now: ZonedDateTime, failed: Boolean): ElectricitySnapshot {
        val data = raw.asJson()
        if (data == null || data.text("state") != "ok") {
            return ElectricitySnapshot(failed = failed || (raw != null && data?.text("state") != "none"))
        }
        val parts = data.text("room").split('·').map { it.trim() }
        val building = data.text("build").ifEmpty { if (parts.size > 1) parts.first() else "" }
        val floor = data.text("floor").ifEmpty { if (parts.size > 2) parts[1] else "" }
        val room = data.text("roomName").ifEmpty { parts.last() }
        val degree = data.text("degree")
        return ElectricitySnapshot(
            degree, building, listOf(floor, room).filter { it.isNotBlank() }.joinToString(" · "),
            data.updated(now), failed || degree.isBlank(),
        )
    }

    fun schedule(
        raw: String?,
        now: ZonedDateTime,
        showTomorrow: Boolean = true,
        failed: Boolean = false,
    ): ScheduleSnapshot {
        val today = now.toLocalDate()
        val midnight = today.plusDays(1).atStartOfDay(now.zone).toInstant().toEpochMilli()
        val data = raw.asJson()
        val courses = data?.optJSONArray("courses")
        if (data == null || data.text("state") != "synced" || courses == null) {
            return ScheduleSnapshot(
                today, false, emptyList(), emptyList(), midnight,
                failed = failed || (raw != null && data?.text("state") != "unsynced"),
            )
        }
        val firstMonday = runCatching {
            LocalDate.parse(data.text("semesterStart"))
                .with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
        }.getOrNull()
        val maxWeek = data.optInt("maxWeek", Int.MAX_VALUE)
        fun coursesOn(date: LocalDate): List<WidgetCourse> {
            val week = if (firstMonday != null) {
                if (date.isBefore(firstMonday)) return emptyList()
                ChronoUnit.WEEKS.between(firstMonday, date).toInt() + 1
            } else {
                data.optInt("week", 1) + if (date != today && date.dayOfWeek == DayOfWeek.MONDAY) 1 else 0
            }
            if (week !in 1..maxWeek) return emptyList()
            val result = mutableListOf<WidgetCourse>()
            for (index in 0 until courses.length()) {
                val item = courses.optJSONObject(index) ?: continue
                if (item.optInt("day") != date.dayOfWeek.value) continue
                if (!matchesWeek(item.optJSONArray("weeks"), week)) continue
                val from = item.text("startTime").asTime()
                val to = item.text("endTime").asTime()
                val reversed = from != null && to != null && from >= to
                val start = if (reversed) null else from
                val end = if (reversed) null else to
                val current = date == today && start != null && end != null &&
                    now.toLocalTime() >= start && now.toLocalTime() < end
                result.add(
                    WidgetCourse(
                        name = item.text("name"), room = item.text("room"), start = item.optInt("start"),
                        section = item.text("section").ifEmpty { item.text("time") },
                        startTime = start, endTime = end, teacher = item.text("teacher"), current = current,
                        color = (item.opt("color") as? Number)?.toInt(),
                    ),
                )
            }
            return result.sortedBy { it.start }
        }

        val todays = coursesOn(today)
        val upcoming = todays.filter { it.endTime == null || now.toLocalTime() < it.endTime }
        val tomorrow = if (showTomorrow && upcoming.isEmpty()) coursesOn(today.plusDays(1)) else emptyList()
        fun boundary(date: LocalDate, time: LocalTime) = date.atTime(time).atZone(now.zone).toInstant().toEpochMilli()
        val starts = upcoming.mapNotNull { it.startTime }.filter { it > now.toLocalTime() }
        val ends = upcoming.mapNotNull { it.endTime }
        val nextRefresh = (starts + ends).map { boundary(today, it) }
            .filter { it > now.toInstant().toEpochMilli() && it < midnight }.minOrNull() ?: midnight
        val currentEnd = upcoming.filter { it.current }.mapNotNull { it.endTime }.minOrNull()
        val countdown = (currentEnd ?: starts.minOrNull())?.let { boundary(today, it) }
            ?: tomorrow.mapNotNull { it.startTime }.minOrNull()?.let { boundary(today.plusDays(1), it) }
        return ScheduleSnapshot(
            today, true, todays, upcoming, nextRefresh, tomorrow,
            countdown?.takeIf { it > now.toInstant().toEpochMilli() }, data.updated(now), failed,
        )
    }

    private fun matchesWeek(weeks: JSONArray?, week: Int): Boolean =
        weeks == null || weeks.length() == 0 || (0 until weeks.length()).any { weeks.optInt(it) == week }
}
