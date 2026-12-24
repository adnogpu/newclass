package com.adnogpu.newclass.widget

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.util.TypedValue
import java.time.format.DateTimeFormatter
import java.util.Locale
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import com.adnogpu.newclass.R

// Android 8–11 bind a service. Its rows must belong to the same update as the
// header, even if the launcher binds it on the other side of midnight.
class ScheduleWidgetService : RemoteViewsService() {
    @Suppress("DEPRECATION")
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        ScheduleViewsFactory(intent.getParcelableArrayListExtra<RemoteViews>(ROWS).orEmpty())

    companion object {
        private const val ROWS = "schedule_rows"

        private val time = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT)
        private val accents = intArrayOf(
            R.drawable.widget_course_icon_amber, R.drawable.widget_course_icon_green,
            R.drawable.widget_course_icon_pink, R.drawable.widget_course_icon_blue,
        )

        @Suppress("DEPRECATION")
        internal fun bind(
            context: Context, views: RemoteViews, id: Int, snapshot: ScheduleSnapshot,
            size: WidgetSize, theme: WidgetTheme,
        ) {
            val rows = snapshot.rows.mapIndexedTo(ArrayList()) { index, course ->
                courseRow(context, course, index, size, theme)
            }
            bindRows(context, views, id, "${snapshot.displayDate}/${snapshot.rows.hashCode()}/$size/${theme.cacheKey}", rows)
        }

        @Suppress("DEPRECATION")
        internal fun bindRows(
            context: Context, views: RemoteViews, id: Int, version: String, rows: ArrayList<RemoteViews>,
        ) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val items = RemoteViews.RemoteCollectionItems.Builder().setViewTypeCount(1)
                rows.forEachIndexed { index, row -> items.addItem(index.toLong(), row) }
                views.setRemoteAdapter(android.R.id.list, items.build())
            } else {
                // Intent extras are ignored by the launcher's adapter cache key.
                val key = "newclass://schedule-rows/$id/$version"
                val adapter = Intent(context, ScheduleWidgetService::class.java)
                    .setData(Uri.parse(key))
                    .putParcelableArrayListExtra(ROWS, rows)
                views.setRemoteAdapter(android.R.id.list, adapter)
            }
        }

        private fun courseRow(
            context: Context, course: WidgetCourse, position: Int,
            size: WidgetSize, theme: WidgetTheme,
        ): RemoteViews {
            val palette = theme.palette
            val views = RemoteViews(context.packageName, R.layout.widget_schedule_item)
            views.show(R.id.widget_schedule_item_accent, !theme.style.textOnly)
            val start = course.startTime?.format(time).orEmpty()
            val end = course.endTime?.format(time).orEmpty()
            val current = if (!course.current) "" else context.getString(
                if (course.isExam) R.string.widget_exam_current else R.string.widget_schedule_current,
            )
            val name = if (course.isExam) listOf(context.getString(R.string.widget_exam_label), course.name)
                .filter { it.isNotBlank() }.joinToString(" · ") else course.name
            val seat = course.examSeat?.takeIf { it.isNotBlank() }
                ?.let { context.getString(R.string.widget_exam_seat, it) }.orEmpty()
            val detail = if (course.isExam) course.room.ifBlank { context.getString(R.string.widget_exam_room_pending) }
            else buildList {
                add(course.room)
                if (size != WidgetSize.COMPACT) add(course.teacher)
                if (size == WidgetSize.LARGE && start.isNotEmpty()) add(course.section)
            }.filter { it.isNotBlank() }.joinToString(" · ")
            val ink = when {
                course.isExam -> palette.error
                course.current -> palette.accent
                else -> palette.ink
            }
            views.setInt(R.id.widget_schedule_item_card, "setBackgroundColor", if (course.current) theme.header else 0)
            views.setTextColor(R.id.widget_schedule_item_start, ink)
            views.setTextColor(R.id.widget_schedule_item_end, palette.muted)
            views.setTextColor(R.id.widget_schedule_item_name, ink)
            views.setTextColor(R.id.widget_schedule_item_room, palette.muted)
            val font = when (size) {
                WidgetSize.COMPACT -> 12f
                WidgetSize.WIDE -> 14f
                WidgetSize.LARGE -> 16f
            }
            views.setTextViewTextSize(R.id.widget_schedule_item_name, TypedValue.COMPLEX_UNIT_SP, font * theme.style.scale)
            val detailFont = (font - 2f) * theme.style.scale
            views.setTextViewTextSize(R.id.widget_schedule_item_room, TypedValue.COMPLEX_UNIT_SP, detailFont)
            // Reserve the seat's width before ellipsizing a long room. Narrow panels stack them.
            val compact = size == WidgetSize.COMPACT
            views.show(R.id.widget_schedule_item_seat, seat.isNotEmpty() && !compact)
            views.show(R.id.widget_schedule_item_compact_seat, seat.isNotEmpty() && compact)
            if (seat.isNotEmpty()) {
                val id = if (compact) R.id.widget_schedule_item_compact_seat else R.id.widget_schedule_item_seat
                views.setTextColor(id, palette.muted)
                views.setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_SP, detailFont)
                views.setTextViewText(id, if (compact) seat else " · $seat")
            }
            views.setTextViewText(R.id.widget_schedule_item_start, start.ifEmpty { course.section })
            views.setTextViewText(R.id.widget_schedule_item_end, end)
            views.setContentDescription(
                R.id.widget_schedule_item_card,
                listOf(current, name, course.section, start, end, if (course.isExam) detail else course.room, seat, course.teacher)
                    .filter { it.isNotBlank() }.joinToString("，"),
            )
            views.show(R.id.widget_schedule_item_end, end.isNotEmpty())
            views.setTextViewText(R.id.widget_schedule_item_name, name)
            views.setTextViewText(R.id.widget_schedule_item_room, detail)
            views.show(R.id.widget_schedule_item_room, detail.isNotEmpty())
            val accent = if (course.isExam) ink else course.color
            if (accent != null) {
                views.setInt(R.id.widget_schedule_item_accent, "setBackgroundColor", accent)
            } else {
                views.setInt(R.id.widget_schedule_item_accent, "setBackgroundResource", accents[position % accents.size])
            }
            views.setOnClickFillInIntent(R.id.widget_schedule_item_card, Intent())
            return views
        }
    }
}

private class ScheduleViewsFactory(
    private val rows: List<RemoteViews>,
) : RemoteViewsService.RemoteViewsFactory {
    override fun onCreate() = Unit
    override fun onDataSetChanged() = Unit
    override fun onDestroy() = Unit
    override fun getCount(): Int = rows.size
    override fun getViewAt(position: Int): RemoteViews? = rows.getOrNull(position)
    override fun getLoadingView(): RemoteViews? = null
    override fun getViewTypeCount(): Int = 1
    override fun getItemId(position: Int): Long = position.toLong()
    override fun hasStableIds(): Boolean = false
}
