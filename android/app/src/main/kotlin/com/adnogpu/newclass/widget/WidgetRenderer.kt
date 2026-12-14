package com.adnogpu.newclass.widget

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import com.adnogpu.newclass.MainActivity
import com.adnogpu.newclass.R
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

data class WidgetCourse(
    val name: String,
    val room: String,
    val start: Int,
    val section: String,
    val startTime: LocalTime?,
    val endTime: LocalTime?,
)

data class ScheduleSnapshot(
    val date: LocalDate,
    val synced: Boolean,
    val todays: List<WidgetCourse>,
    val upcoming: List<WidgetCourse>,
    val nextRefresh: Long,
)

object WidgetRenderer {
    private const val SCHEDULE_KEY = "today_schedule_json"
    private const val ELECTRICITY_KEY = "electricity_json"
    private val timeFormatter = DateTimeFormatter.ofPattern("H:mm")
    private val displayTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")

    val courseAccents = intArrayOf(
        R.drawable.widget_course_icon_amber,
        R.drawable.widget_course_icon_green,
        R.drawable.widget_course_icon_pink,
        R.drawable.widget_course_icon_blue,
    )

    fun formatTime(time: LocalTime?): String =
        time?.format(displayTimeFormatter).orEmpty()

    fun loadSchedule(context: Context): ScheduleSnapshot {
        val prefs = HomeWidgetPlugin.getData(context)
        return scheduleAt(prefs.getString(SCHEDULE_KEY, null), ZonedDateTime.now())
    }

    internal fun scheduleAt(raw: String?, now: ZonedDateTime): ScheduleSnapshot {
        val today = now.toLocalDate()
        val nowTime = now.toLocalTime()
        var synced = false
        val todays = mutableListOf<WidgetCourse>()

        if (raw != null) {
            runCatching {
                val data = JSONObject(raw)
                if (data.optString("state") == "synced") {
                    synced = true
                    val start = runCatching {
                        LocalDate.parse(data.optString("semesterStart"))
                    }.getOrNull()
                    val week = if (start != null) {
                        (ChronoUnit.DAYS.between(start, today).toInt() / 7) + 1
                    } else {
                        data.optInt("week", 1)
                    }
                    val array = data.optJSONArray("courses") ?: JSONArray()
                    for (index in 0 until array.length()) {
                        val item = array.optJSONObject(index) ?: continue
                        if (item.optInt("day") != today.dayOfWeek.value) continue
                        if (!matchesWeek(item.optJSONArray("weeks"), week)) continue
                        val section = item.optString("section")
                            .ifBlank { item.optString("time") }
                        todays.add(
                            WidgetCourse(
                                name = item.optString("name"),
                                room = item.optString("room"),
                                start = item.optInt("start"),
                                section = section,
                                startTime = parseTime(item.optString("startTime")),
                                endTime = parseTime(item.optString("endTime")),
                            ),
                        )
                    }
                    todays.sortBy { it.start }
                }
            }
        }

        val upcoming = todays.filter { course ->
            course.endTime == null || nowTime.isBefore(course.endTime)
        }

        val nextMidnight = today.plusDays(1).atStartOfDay(now.zone)
        val nextRefresh = upcoming.mapNotNull { it.endTime }
            .map { today.atTime(it).atZone(now.zone) }
            .filter { it.isAfter(now) && it.isBefore(nextMidnight) }
            .minOrNull() ?: nextMidnight
        return ScheduleSnapshot(
            today, synced, todays, upcoming, nextRefresh.toInstant().toEpochMilli(),
        )
    }

    fun renderSchedule(context: Context, views: RemoteViews, snapshot: ScheduleSnapshot) {
        // A reused TextClock can still show yesterday until its next tick.
        // Update it with the rows too, while retaining clock ticks for delayed alarms.
        val dateFormat = DateTimeFormatter.ofPattern(
            context.getString(R.string.widget_schedule_date),
            context.resources.configuration.locales[0],
        )
        val date = snapshot.date.format(dateFormat)
        views.setTextViewText(R.id.widget_schedule_date, date)
        views.setContentDescription(R.id.widget_schedule_date, date)
        views.setTextViewText(
            R.id.widget_schedule_remaining,
            context.getString(R.string.widget_schedule_remaining, snapshot.upcoming.size),
        )
        views.setViewVisibility(
            R.id.widget_schedule_remaining,
            if (snapshot.synced) View.VISIBLE else View.GONE,
        )

        val emptyMessage = when {
            !snapshot.synced -> context.getString(R.string.widget_schedule_unsynced)
            snapshot.todays.isEmpty() -> context.getString(R.string.widget_schedule_empty)
            snapshot.upcoming.isEmpty() -> context.getString(R.string.widget_schedule_ended)
            else -> null
        }
        // The launcher may reuse an old view. Always reset both sides of the switch.
        views.setViewVisibility(android.R.id.list, if (emptyMessage == null) View.VISIBLE else View.GONE)
        views.setViewVisibility(
            R.id.widget_schedule_empty,
            if (emptyMessage == null) View.GONE else View.VISIBLE,
        )
        views.setTextViewText(R.id.widget_schedule_empty_text, emptyMessage.orEmpty())

        val openSchedule = HomeWidgetLaunchIntent.getActivity(
            context,
            MainActivity::class.java,
            Uri.parse("newclass://schedule"),
        )
        views.setOnClickPendingIntent(R.id.widget_schedule_root, openSchedule)
        views.setPendingIntentTemplate(android.R.id.list, openSchedule)
    }

    fun renderElectricity(context: Context, views: RemoteViews) {
        val prefs = HomeWidgetPlugin.getData(context)
        val raw = prefs.getString(ELECTRICITY_KEY, null)
        val placeholder = context.getString(R.string.widget_value_placeholder)
        var degree = placeholder
        var build = ""
        var floor = ""
        var roomName = ""
        var updated = context.getString(R.string.widget_electricity_none)

        if (raw != null) {
            runCatching {
                val data = JSONObject(raw)
                if (data.optString("state") == "ok") {
                    degree = data.optString("degree").ifBlank { placeholder }
                    val combined = data.optString("room")
                    val parts = combined.split("·").map { it.trim() }
                    build = data.optString("build")
                        .ifBlank { parts.getOrNull(0).orEmpty() }
                    floor = data.optString("floor")
                        .ifBlank { parts.getOrNull(1).orEmpty() }
                    roomName = data.optString("roomName")
                        .ifBlank { parts.getOrNull(2).orEmpty() }
                    if (roomName.isEmpty()) {
                        roomName = parts.lastOrNull().orEmpty()
                    }
                    val time = data.optString("updated")
                    if (time.isNotEmpty()) {
                        updated = context.getString(
                            R.string.widget_electricity_updated,
                            time,
                        )
                    }
                }
            }
        }

        views.setTextViewText(R.id.widget_electricity_degree, degree)
        views.setTextViewText(
            R.id.widget_electricity_build,
            build.ifEmpty { "—" },
        )
        val location = listOf(floor, roomName).filter { it.isNotBlank() }.joinToString(" · ")
        views.setTextViewText(R.id.widget_electricity_room, location.ifEmpty { placeholder })
        views.setTextViewText(R.id.widget_electricity_updated, updated)
        views.setOnClickPendingIntent(
            R.id.widget_electricity_root,
            HomeWidgetLaunchIntent.getActivity(
                context,
                MainActivity::class.java,
                Uri.parse("newclass://electricity"),
            ),
        )
        val refreshIntent = Intent(
            context,
            ElectricityWidgetProvider::class.java,
        ).setAction(ElectricityWidgetProvider.ACTION_REFRESH)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            PendingIntent.FLAG_IMMUTABLE
        views.setOnClickPendingIntent(
            R.id.widget_electricity_refresh,
            PendingIntent.getBroadcast(context, 2002, refreshIntent, flags),
        )
    }

    private fun parseTime(text: String): LocalTime? = runCatching {
        LocalTime.parse(text, timeFormatter)
    }.getOrNull()

    private fun matchesWeek(weeks: JSONArray?, week: Int): Boolean {
        if (weeks == null || weeks.length() == 0) return true
        for (index in 0 until weeks.length()) {
            if (weeks.optInt(index) == week) return true
        }
        return false
    }
}
