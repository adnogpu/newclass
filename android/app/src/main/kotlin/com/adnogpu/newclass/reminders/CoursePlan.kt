package com.adnogpu.newclass.reminders

import org.json.JSONObject
import java.time.DayOfWeek
import java.time.Duration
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

internal data class LiveCourse(
    val course: CourseAlarm,
    val endsAt: ZonedDateTime,
    val next: CourseAlarm?,
    val upcoming: Boolean = false,
) {
    val target: ZonedDateTime get() = if (upcoming) course.startsAt else endsAt

    fun progress(now: ZonedDateTime): Int {
        val elapsed = Duration.between(course.startsAt, now).toMillis()
        val duration = Duration.between(course.startsAt, endsAt).toMillis()
        return (elapsed.coerceIn(0L, duration) * 100 / duration).toInt()
    }

    // The system chronometer runs continuously. Only periodically refresh the progress bar.
    fun nextProgress(now: ZonedDateTime): Long {
        if (upcoming) return target.toInstant().toEpochMilli()
        val minutes = ChronoUnit.MINUTES.between(course.startsAt, now)
        val tick = course.startsAt.plusMinutes((minutes / 10 + 1) * 10)
        return minOf(tick, endsAt).toInstant().toEpochMilli()
    }
}

internal data class CoursePlan(
    val due: Set<CourseAlarm> = emptySet(),
    val nextAt: Long? = null,
    val current: LiveCourse? = null,
)

private val timeFormat = DateTimeFormatter.ofPattern("H:mm", Locale.ROOT)
    .withResolverStyle(ResolverStyle.STRICT)

private data class Subject(val day: Int, val name: String, val room: String, val teacher: String)

private data class Lesson(
    val subject: Subject,
    val start: Int,
    val end: Int,
    val time: LocalTime,
    val until: LocalTime?,
    val weeks: Set<Int>,
)

private fun JSONObject.time(key: String): LocalTime? = runCatching {
    LocalTime.parse(getString(key), timeFormat)
}.getOrNull()

private fun parseLesson(course: JSONObject): Lesson? {
    val day = course.optInt("day")
    val start = course.optInt("start")
    val end = course.optInt("end", start)
    val name = course.optString("name")
    if (day !in 1..7 || start <= 0 || end < start || name.isBlank()) return null
    val time = course.time("startTime") ?: return null
    val weeks = course.optJSONArray("weeks")
    return Lesson(
        Subject(day, name, course.optString("room"), course.optString("teacher")),
        start, end, time, course.time("endTime"),
        if (weeks == null) emptySet() else (0 until weeks.length()).map { weeks.optInt(it) }.toSet(),
    )
}

// Keep the original first section for the detail link, even when a block ends several rows later.
private data class Block(val first: Lesson, val last: Lesson)

private fun blocks(lessons: List<Lesson>, week: Int): List<Block> {
    val result = mutableListOf<Block>()
    val previous = mutableMapOf<Subject, Int>()
    for (lesson in lessons) {
        if (lesson.weeks.isNotEmpty() && week !in lesson.weeks) continue
        val index = previous[lesson.subject]
        if (index != null && result[index].last.end == lesson.start - 1) {
            result[index] = result[index].copy(last = lesson)
        } else {
            previous[lesson.subject] = result.size
            result += Block(lesson, lesson)
        }
    }
    return result
}

private fun Block.finish(start: ZonedDateTime): ZonedDateTime? {
    val until = last.until ?: return null
    val sameDate = start.toLocalDate().atTime(until).atZone(start.zone)
    if (sameDate.isAfter(start)) return sameDate
    // Accept a lesson spanning midnight, but do not turn a reversed range into an all-day class.
    return sameDate.plusDays(1).takeIf { it <= start.plusHours(12) }
}

/** A null lead disables advance alerts independently of the in-class notification. */
internal fun coursePlan(raw: String?, now: ZonedDateTime, minutes: Int?, live: Boolean = false): CoursePlan {
    val data = runCatching { JSONObject(raw ?: return CoursePlan()) }.getOrNull()
        ?: return CoursePlan()
    if (data.optString("state") != "synced") return CoursePlan()
    val courses = data.optJSONArray("courses") ?: return CoursePlan()
    val monday = runCatching {
        LocalDate.parse(data.getString("semesterStart")).with(DayOfWeek.MONDAY)
    }.getOrNull() ?: return CoursePlan()
    val earliest = if (live) now.toLocalDate().minusDays(1) else now.toLocalDate()
    val firstWeek = 1L + ChronoUnit.WEEKS.between(monday, earliest).coerceAtLeast(0)
    val maxWeek = data.optInt("maxWeek", 20)
    if (firstWeek > maxWeek) return CoursePlan()

    val lessons = (0 until courses.length()).mapNotNull { courses.optJSONObject(it)?.let(::parseLesson) }
        .distinct().sortedWith(compareBy({ it.start }, { it.time }, { it.subject.name }, { it.subject.room }))
    val weeks = if (lessons.any { it.weeks.isEmpty() }) {
        (firstWeek.toInt()..maxWeek).asSequence()
    } else {
        lessons.flatMap { it.weeks }.filter { it >= firstWeek && it <= maxWeek }.toSortedSet().asSequence()
    }
    val due = mutableSetOf<CourseAlarm>()
    var nextAt: Long? = null
    var active: LiveCourse? = null
    var upcoming: LiveCourse? = null
    var next: CourseAlarm? = null
    fun schedule(time: ZonedDateTime) {
        nextAt = minOf(nextAt ?: Long.MAX_VALUE, time.toInstant().toEpochMilli())
    }
    for (week in weeks) {
        val weekStart = monday.plusWeeks(week - 1L)
        for (block in blocks(lessons, week)) {
            val (subject, start, end, time) = block.first
            val lesson = weekStart.plusDays(subject.day - 1L).atTime(time).atZone(now.zone)
            val alarm = CourseAlarm(
                data.optString("semester"), week, lesson, start, end,
                subject.name, subject.room, subject.teacher,
            )
            if (lesson.isAfter(now)) {
                if (minutes != null) {
                    val trigger = lesson.minusMinutes(minutes.toLong())
                    if (trigger.isAfter(now)) schedule(trigger) else due += alarm
                }
                if (live) {
                    if (next == null || lesson < next.startsAt) next = alarm
                    val finish = block.finish(lesson) ?: continue
                    val preview = lesson.minusMinutes(10)
                    if (preview.isAfter(now)) {
                        schedule(preview)
                    } else {
                        schedule(lesson)
                        if (upcoming == null || lesson < upcoming.course.startsAt) {
                            upcoming = LiveCourse(alarm, finish, null, upcoming = true)
                        }
                    }
                }
            } else if (live) {
                val finish = block.finish(lesson) ?: continue
                if (finish > now && (active == null || finish < active.endsAt)) {
                    active = LiveCourse(alarm, finish, null)
                }
            }
        }
        // An active lesson may need the room of next week's first class.
        val lead = maxOf(minutes ?: 0, if (live) 10 else 0)
        val earliestNext = weekStart.plusWeeks(1).atStartOfDay(now.zone)
            .minusMinutes(lead.toLong()).toInstant().toEpochMilli()
        if (nextAt != null && nextAt <= earliestNext && (active == null || next != null)) break
    }
    active?.let { schedule(it.endsAt) }
    val current = active?.copy(next = next) ?: upcoming
    // Only the focused course is covered by the live notification. Parallel alerts stay distinct.
    current?.let { due.remove(it.course) }
    return CoursePlan(due, nextAt, current)
}
