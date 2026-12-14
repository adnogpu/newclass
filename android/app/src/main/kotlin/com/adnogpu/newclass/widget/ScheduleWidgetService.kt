package com.adnogpu.newclass.widget

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.view.View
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

        @Suppress("DEPRECATION")
        fun bind(context: Context, views: RemoteViews, id: Int, snapshot: ScheduleSnapshot) {
            val rows = snapshot.upcoming.mapIndexedTo(ArrayList()) { index, course ->
                courseRow(context, course, index)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val items = RemoteViews.RemoteCollectionItems.Builder().setViewTypeCount(1)
                rows.forEachIndexed { index, row -> items.addItem(index.toLong(), row) }
                views.setRemoteAdapter(android.R.id.list, items.build())
            } else {
                // Intent extras are ignored by the launcher's adapter cache key.
                val key = "newclass://schedule-rows/$id/${snapshot.date}/${snapshot.upcoming.hashCode()}"
                val adapter = Intent(context, ScheduleWidgetService::class.java)
                    .setData(Uri.parse(key))
                    .putParcelableArrayListExtra(ROWS, rows)
                views.setRemoteAdapter(android.R.id.list, adapter)
            }
        }

        private fun courseRow(context: Context, course: WidgetCourse, position: Int): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.widget_schedule_item)
            val accents = WidgetRenderer.courseAccents
            val start = WidgetRenderer.formatTime(course.startTime)
            val end = WidgetRenderer.formatTime(course.endTime)
            views.setTextViewText(R.id.widget_schedule_item_start, start.ifEmpty { course.section })
            views.setTextViewText(R.id.widget_schedule_item_end, end)
            views.setContentDescription(
                R.id.widget_schedule_item_card,
                listOf(course.name, course.section, start, end, course.room)
                    .filter { it.isNotBlank() }.joinToString("，"),
            )
            views.setViewVisibility(
                R.id.widget_schedule_item_end,
                if (end.isEmpty()) View.GONE else View.VISIBLE,
            )
            views.setTextViewText(R.id.widget_schedule_item_name, course.name)
            views.setTextViewText(R.id.widget_schedule_item_room, course.room)
            views.setViewVisibility(
                R.id.widget_schedule_item_room,
                if (course.room.isEmpty()) View.GONE else View.VISIBLE,
            )
            views.setInt(
                R.id.widget_schedule_item_accent,
                "setBackgroundResource",
                accents[position % accents.size],
            )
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
