package com.adnogpu.newclass.widget

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.res.Configuration
import android.net.Uri
import android.widget.RemoteViews
import com.adnogpu.newclass.MainActivity
import com.adnogpu.newclass.R
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray
import java.time.Instant
import java.time.LocalDate
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

class TasksWidgetProvider : CampusWidgetProvider()
class CountdownWidgetProvider : CampusWidgetProvider()

internal data class PlannerRow(val title: String, val detail: String, val at: Long, val late: Boolean = false)

internal object PlannerWidgets {
    private val clock = DateTimeFormatter.ofPattern("HH:mm")
    private val dateTime = DateTimeFormatter.ofPattern("M/d HH:mm")

    fun rows(raw: String?, tasks: Boolean, now: ZonedDateTime): List<PlannerRow> {
        val array = runCatching { JSONArray(raw ?: "[]") }.getOrNull() ?: return emptyList()
        val today = now.toLocalDate()
        return buildList {
            for (i in 0 until array.length()) {
                val item = array.optJSONObject(i) ?: continue
                val title = item.optString("title").trim().takeIf { it.isNotEmpty() } ?: continue
                if (tasks) {
                    val at = item.optLong("due", 0)
                    if (at <= 0) continue
                    val due = Instant.ofEpochMilli(at).atZone(now.zone)
                    val late = !due.isAfter(now)
                    val detail = when {
                        late -> "已逾期 · ${due.format(dateTime)}"
                        due.toLocalDate() == today -> "今天 ${due.format(clock)} 截止"
                        due.toLocalDate() == today.plusDays(1) -> "明天 ${due.format(clock)} 截止"
                        else -> "${due.format(dateTime)} 截止"
                    }
                    add(PlannerRow(title, detail, at, late))
                } else {
                    val date = runCatching { LocalDate.parse(item.optString("date")) }.getOrNull() ?: continue
                    val end = runCatching { LocalDate.parse(item.optString("end")) }.getOrNull() ?: date
                    if (end < today || end < date) continue
                    val days = ChronoUnit.DAYS.between(today, date)
                    val text = when {
                        days < 0 -> "进行中 · 至 ${end.monthValue}/${end.dayOfMonth}"
                        days == 0L -> "就是今天"
                        else -> "还有 $days 天 · ${date.monthValue}/${date.dayOfMonth}"
                    }
                    val label = if (item.optBoolean("tentative")) "$title（暂定）" else title
                    add(PlannerRow(label, text, date.atStartOfDay(now.zone).toInstant().toEpochMilli()))
                }
            }
        }.sortedBy { it.at }
    }

    fun update(context: Context, manager: AppWidgetManager): Long? {
        fun ids(type: Class<*>) = manager.getAppWidgetIds(ComponentName(context, type))
        val taskIds = ids(TasksWidgetProvider::class.java)
        val dateIds = ids(CountdownWidgetProvider::class.java)
        if (taskIds.isEmpty() && dateIds.isEmpty()) return null
        val now = ZonedDateTime.now()
        val data = HomeWidgetPlugin.getData(context).all
        val colors = WidgetRenderer.themeFor(context, data)
        val landscape = context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        var refresh = now.toLocalDate().plusDays(1).atStartOfDay(now.zone).toInstant().toEpochMilli()
        for ((tasks, widgets) in listOf(true to taskIds, false to dateIds)) {
            if (widgets.isEmpty()) continue
            val items = rows(data[if (tasks) "planner_tasks" else "planner_countdowns"] as? String, tasks, now)
            if (tasks) items.firstOrNull { !it.late }?.let { refresh = minOf(refresh, it.at) }
            val title = if (tasks) "待办 · ${items.size}" else "倒计时"
            val target = Uri.parse(if (tasks) "newclass://tasks" else "newclass://calendar")
            val click = HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, target)
            for (id in widgets) {
                val options = manager.getAppWidgetOptions(id)
                val height = options.getInt(if (landscape) AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
                val count = ((height - 45) / (52 * context.resources.configuration.fontScale)).toInt().coerceIn(1, 6)
                val views = RemoteViews(context.packageName, R.layout.widget_planner).apply {
                    setOnClickPendingIntent(R.id.planner_root, click)
                    setInt(R.id.planner_body, "setBackgroundColor", colors.paper)
                    setInt(R.id.planner_bar, "setBackgroundColor", colors.header)
                    setTextColor(R.id.planner_title, colors.ink)
                    setTextViewText(R.id.planner_title, title)
                    removeAllViews(R.id.planner_list)
                    val empty = if (tasks) PlannerRow("暂无待办", "点此添加作业", 0) else PlannerRow("暂无倒计时", "点此查看校历", 0)
                    for (row in items.take(count).ifEmpty { listOf(empty) }) {
                        addView(R.id.planner_list, RemoteViews(context.packageName, R.layout.widget_planner_row).apply {
                            setTextViewText(R.id.planner_name, row.title.take(160))
                            setTextColor(R.id.planner_name, colors.ink)
                            setTextViewText(R.id.planner_detail, row.detail)
                            setTextColor(R.id.planner_detail, if (row.late) colors.error else colors.accent)
                        })
                    }
                }
                manager.updateAppWidget(id, views)
            }
        }
        return refresh
    }
}
