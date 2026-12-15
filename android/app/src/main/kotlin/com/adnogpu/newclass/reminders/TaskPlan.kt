package com.adnogpu.newclass.reminders

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.ZonedDateTime
import java.time.temporal.ChronoUnit

private const val MINUTE = 60_000L
private const val WEEK = 7 * 24 * 60 * MINUTE

internal data class TaskAlarm(
    val id: String,
    val title: String,
    val due: Long,
    val remind: Long,
    val weekly: Boolean,
) {
    // Never backfill a missed reminder on a later launch. At-deadline alarms need a small
    // delivery window for binder latency; advance reminders stop strictly at the deadline.
    val expires: Long get() = if (due == remind) due + MINUTE else minOf(due, remind + 60 * MINUTE)
    fun isDue(time: Long): Boolean = time >= remind && time < expires && time - remind < 5 * MINUTE

    fun occurrence(weeks: Long, now: ZonedDateTime): TaskAlarm {
        if (weeks == 0L) return this
        // Match TaskItem.nextWeek(): preserve the due wall clock, then subtract the lead duration.
        val deadline = Instant.ofEpochMilli(due).atZone(now.zone).plusWeeks(weeks).toInstant().toEpochMilli()
        return copy(due = deadline, remind = deadline - (due - remind))
    }
}

internal data class TaskPlan(val current: List<TaskAlarm> = emptyList(), val nextAt: Long? = null)

private fun parseTask(item: JSONObject): TaskAlarm? {
    val id = item.opt("id") as? String ?: return null
    val title = item.opt("title") as? String ?: return null
    val due = item.opt("due")?.toString()?.toLongOrNull() ?: return null
    val remind = item.opt("remind")?.toString()?.toLongOrNull() ?: return null
    val weekly = item.opt("weekly") as? Boolean ?: return null
    if (id.isBlank() || title.isBlank() || remind <= 0 || due !in remind..253402300799999L ||
        due - remind >= WEEK || item.optBoolean("done")) return null
    return TaskAlarm(id, title, due, remind, weekly)
}

/** The projection keeps the original series even when Flutter has not run for several weeks. */
internal fun taskPlan(raw: String?, now: ZonedDateTime): TaskPlan {
    val items = runCatching { JSONArray(raw ?: return TaskPlan()) }.getOrNull() ?: return TaskPlan()
    val tasks = (0 until items.length()).mapNotNull { items.optJSONObject(it)?.let(::parseTask) }
        .associateBy { it.id }
    val time = now.toInstant().toEpochMilli()
    val current = mutableListOf<TaskAlarm>()
    var nextAt: Long? = null
    for (task in tasks.values) {
        val offsets = if (task.weekly) {
            val origin = Instant.ofEpochMilli(task.remind).atZone(now.zone).toLocalDate()
            val week = ChronoUnit.WEEKS.between(origin, now.toLocalDate()).coerceAtLeast(0)
            // Either side of a daylight-saving change the reminder can move to an adjacent day.
            (week - 1).coerceAtLeast(0)..week + 2
        } else 0L..0L
        for (offset in offsets) {
            val alarm = task.occurrence(offset, now)
            if (alarm.remind > time) {
                nextAt = minOf(nextAt ?: Long.MAX_VALUE, alarm.remind)
                break
            }
            if (time < alarm.expires) current += alarm
        }
    }
    return TaskPlan(current.sortedWith(compareBy({ it.due }, { it.id })), nextAt)
}
