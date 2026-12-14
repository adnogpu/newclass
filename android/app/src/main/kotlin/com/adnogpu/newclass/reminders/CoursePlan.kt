package com.adnogpu.newclass.reminders

import org.json.JSONObject
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.format.ResolverStyle
import java.time.temporal.ChronoUnit
import java.util.Locale

internal data class CourseAlarm(
    val semester: String,
    val week: Int,
    val startsAt: ZonedDateTime,
    val start: Int,
    val end: Int,
    val name: String,
    val room: String,
    val teacher: String,
) {
    fun parameters(): Map<String, String> = mapOf(
        "semester" to semester, "date" to startsAt.toLocalDate().toString(),
        "week" to week.toString(), "day" to startsAt.dayOfWeek.value.toString(),
        "start" to start.toString(), "end" to end.toString(),
        "name" to name, "room" to room, "teacher" to teacher,
    )
}

internal data class CoursePlan(
    val due: Set<CourseAlarm> = emptySet(),
    val nextAt: Long? = null,
)

private val timeFormat = DateTimeFormatter.ofPattern("H:mm", Locale.ROOT)
    .withResolverStyle(ResolverStyle.STRICT)

private data class Subject(val day: Int, val name: String, val room: String, val teacher: String)

private data class Lesson(
    val subject: Subject,
    val start: Int,
    val end: Int,
    val time: LocalTime,
    val weeks: Set<Int>,
)

private fun parseLesson(course: JSONObject): Lesson? {
    val day = course.optInt("day")
    val start = course.optInt("start")
    val end = course.optInt("end", start)
    val name = course.optString("name")
    if (day !in 1..7 || start <= 0 || end < start || name.isBlank()) return null
    val time = runCatching {
        LocalTime.parse(course.getString("startTime"), timeFormat)
    }.getOrNull() ?: return null
    val weeks = course.optJSONArray("weeks")
    return Lesson(
        Subject(day, name, course.optString("room"), course.optString("teacher")),
        start, end, time,
        if (weeks == null) emptySet() else (0 until weeks.length()).map { weeks.optInt(it) }.toSet(),
    )
}

/** Recompute on every tick. Inexact delivery can still help until the lesson has started. */
internal fun coursePlan(raw: String?, now: ZonedDateTime, minutes: Int): CoursePlan {
    val data = runCatching { JSONObject(raw ?: return CoursePlan()) }.getOrNull()
        ?: return CoursePlan()
    if (data.optString("state") != "synced") return CoursePlan()
    val courses = data.optJSONArray("courses") ?: return CoursePlan()
    val monday = runCatching {
        LocalDate.parse(data.getString("semesterStart")).with(DayOfWeek.MONDAY)
    }.getOrNull() ?: return CoursePlan()
    val firstWeek = 1L + ChronoUnit.WEEKS.between(monday, now.toLocalDate()).coerceAtLeast(0)
    val maxWeek = data.optInt("maxWeek", 20)
    if (firstWeek > maxWeek) return CoursePlan()

    val lessons = (0 until courses.length()).mapNotNull { courses.optJSONObject(it)?.let(::parseLesson) }
        .sortedBy { it.start }
    val weeks = if (lessons.any { it.weeks.isEmpty() }) {
        (firstWeek.toInt()..maxWeek).asSequence()
    } else {
        lessons.flatMap { it.weeks }.filter { it >= firstWeek && it <= maxWeek }.toSortedSet().asSequence()
    }
    val due = mutableSetOf<CourseAlarm>()
    var nextAt: Long? = null
    for (week in weeks) {
        val weekStart = monday.plusWeeks(week - 1L)
        val endings = mutableSetOf<Pair<Subject, Int>>()
        for ((subject, start, end, time, activeWeeks) in lessons) {
            if (activeWeeks.isNotEmpty() && week !in activeWeeks) continue
            // Include past sections here so a late wakeup cannot alert halfway through a block.
            endings += subject to end
            if ((subject to (start - 1)) in endings) continue
            val lesson = weekStart.plusDays(subject.day - 1L).atTime(time).atZone(now.zone)
            if (!lesson.isAfter(now)) continue
            val trigger = lesson.minusMinutes(minutes.toLong())
            if (trigger.isAfter(now)) {
                nextAt = minOf(nextAt ?: Long.MAX_VALUE, trigger.toInstant().toEpochMilli())
                continue
            }
            due += CourseAlarm(
                data.optString("semester"), week, lesson, start, end,
                subject.name, subject.room, subject.teacher,
            )
        }
        if (nextAt != null) break
    }
    return CoursePlan(due, nextAt)
}
