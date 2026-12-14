package com.adnogpu.newclass.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews
import com.adnogpu.newclass.MainActivity
import com.adnogpu.newclass.R
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter

internal enum class WidgetPalette(
    val paper: Int, val header: Int, val ink: Int, val muted: Int, val accent: Int, val error: Int,
) {
    CREAM(0xFFFFFCF3.toInt(), 0xFFFFE6B4.toInt(), 0xFF412C20.toInt(), 0xFF745C47.toInt(), 0xFF994617.toInt(), 0xFFAC3028.toInt()),
    MINT(0xFFF1FBF6.toInt(), 0xFFC8F0DD.toInt(), 0xFF143B32.toInt(), 0xFF44685C.toInt(), 0xFF07694F.toInt(), 0xFFA92E37.toInt()),
    SAKURA(0xFFFFF6F8.toInt(), 0xFFFFD9E3.toInt(), 0xFF492432.toInt(), 0xFF795463.toInt(), 0xFF9C305C.toInt(), 0xFFAA2E27.toInt()),
    DARK(0xFF31291F.toInt(), 0xFF503923.toInt(), 0xFFFFF3DF.toInt(), 0xFFD0BCA6.toInt(), 0xFFFFA958.toInt(), 0xFFFFA59F.toInt());

    companion object {
        fun resolve(key: String, night: Boolean) = when (key) {
            "cream" -> CREAM
            "mint" -> MINT
            "sakura" -> SAKURA
            "dark" -> DARK
            else -> if (night) DARK else CREAM
        }
    }
}

internal fun RemoteViews.show(id: Int, visible: Boolean) =
    setViewVisibility(id, if (visible) View.VISIBLE else View.GONE)

internal fun Int.withOpacity(percent: Int) = (this and 0xFFFFFF) or ((percent * 255 / 100) shl 24)

object WidgetRenderer {
    internal fun scheduleAt(raw: String?, now: ZonedDateTime): ScheduleSnapshot =
        WidgetSnapshot.schedule(raw, now)

    internal fun needsClock(scheduleCount: Int, combinedCount: Int) = scheduleCount > 0 || combinedCount > 0

    internal fun updateAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        fun ids(provider: Class<*>) = manager.getAppWidgetIds(ComponentName(context, provider))
        val schedules = ids(TodayScheduleWidgetProvider::class.java)
        val powers = ids(ElectricityWidgetProvider::class.java)
        val combined = ids(CombinedWidgetProvider::class.java)
        val hasSchedule = needsClock(schedules.size, combined.size)
        if (!hasSchedule && powers.isEmpty()) {
            TodayScheduleWidgetProvider.scheduleRefresh(context, null)
            return
        }

        val data = HomeWidgetPlugin.getData(context).all
        val style = WidgetStyle.from(data)
        val config = context.resources.configuration
        val night = (config.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val palette = WidgetPalette.resolve(style.palette, night)
        val now = ZonedDateTime.now()
        val elapsedOffset = SystemClock.elapsedRealtime() - now.toInstant().toEpochMilli()
        val schedule = if (hasSchedule) WidgetSnapshot.schedule(
            data["today_schedule_json"] as? String, now, style.showTomorrow, data["schedule_error"] == true,
        ) else null
        val power = if (powers.isNotEmpty() || combined.isNotEmpty()) WidgetSnapshot.electricity(
            data["electricity_json"] as? String, now, data["electricity_error"] == true,
        ) else null
        TodayScheduleWidgetProvider.scheduleRefresh(context, schedule?.nextRefresh)

        fun draw(id: Int, layout: Int, withSchedule: Boolean, withPower: Boolean) {
            val options = manager.getAppWidgetOptions(id)
            val landscape = config.orientation == Configuration.ORIENTATION_LANDSCAPE
            val width = options.getInt(if (landscape) AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
            val height = options.getInt(if (landscape) AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
            val views = RemoteViews(context.packageName, layout)
            if (withSchedule && schedule != null) {
                val size = WidgetSize.fromDp(if (withPower) (width - 5) * 11 / 20 else width, height)
                ScheduleWidgetService.bind(context, views, id, schedule, size, palette, style.opacity)
                renderSchedule(context, views, schedule, palette, style, elapsedOffset)
            }
            if (withPower && power != null) {
                val size = WidgetSize.fromDp(if (withSchedule) (width - 5) * 9 / 20 else width, height)
                renderElectricity(context, views, power, palette, style, size)
            }
            manager.updateAppWidget(id, views)
        }
        schedules.forEach { draw(it, R.layout.widget_today_schedule, withSchedule = true, withPower = false) }
        powers.forEach { draw(it, R.layout.widget_electricity, withSchedule = false, withPower = true) }
        combined.forEach { draw(it, R.layout.widget_combined, withSchedule = true, withPower = true) }
    }

    private fun renderSchedule(
        context: Context, views: RemoteViews, snapshot: ScheduleSnapshot, palette: WidgetPalette,
        style: WidgetStyle, elapsedOffset: Long,
    ) = with(views) {
        val original = style.palette == "system" && style.opacity == 100
        setInt(R.id.widget_schedule_content, "setBackgroundColor", palette.paper.withOpacity(style.opacity))
        if (original) {
            setInt(R.id.widget_schedule_header, "setBackgroundResource", R.drawable.widget_header_bg)
        } else {
            setInt(R.id.widget_schedule_header, "setBackgroundColor", palette.header.withOpacity(style.opacity))
        }
        show(R.id.widget_schedule_wave, original)
        val tomorrow = snapshot.showingTomorrow
        val date = snapshot.displayDate.format(DateTimeFormatter.ofPattern(
            context.getString(R.string.widget_schedule_date), context.resources.configuration.locales[0],
        ))
        // Keep TextClock as the delayed-alarm fallback only for today's date.
        show(R.id.widget_schedule_date, !tomorrow)
        show(R.id.widget_schedule_tomorrow_date, tomorrow)
        val dateView = if (tomorrow) R.id.widget_schedule_tomorrow_date else R.id.widget_schedule_date
        setTextViewText(dateView, date)
        setContentDescription(dateView, date)
        setTextColor(dateView, palette.muted)
        setTextViewText(R.id.widget_schedule_title, context.getString(
            if (tomorrow) R.string.widget_schedule_tomorrow else R.string.widget_schedule_title,
        ))
        setTextColor(R.id.widget_schedule_title, palette.ink)
        setTextViewText(R.id.widget_schedule_remaining, context.getString(
            if (tomorrow) R.string.widget_schedule_total else R.string.widget_schedule_remaining, snapshot.rows.size,
        ))
        setTextColor(R.id.widget_schedule_remaining, palette.accent)
        show(R.id.widget_schedule_remaining, snapshot.synced)

        val target = snapshot.countdownUntil
        val timer = R.id.widget_schedule_countdown
        show(timer, target != null)
        setTextColor(timer, palette.accent)
        setChronometerCountDown(timer, true)
        setChronometer(timer, (target ?: 0L) + elapsedOffset, context.getString(
            if (snapshot.inClass) R.string.widget_schedule_until_end else R.string.widget_schedule_until_start,
        ), target != null)

        val empty = snapshot.rows.isEmpty()
        show(android.R.id.list, !empty)
        show(R.id.widget_schedule_empty, empty)
        setTextColor(R.id.widget_schedule_empty_text, palette.muted)
        setTextViewText(R.id.widget_schedule_empty_text, context.getString(when {
            !snapshot.synced -> R.string.widget_schedule_unsynced
            snapshot.todays.isEmpty() -> R.string.widget_schedule_empty
            else -> R.string.widget_schedule_ended
        }))
        val status = status(context, snapshot.updated, snapshot.failed, R.string.widget_schedule_updated)
        show(R.id.widget_schedule_updated, status.isNotEmpty())
        setTextViewText(R.id.widget_schedule_updated, status)
        setTextColor(R.id.widget_schedule_updated, if (snapshot.failed) palette.error else palette.muted)

        val open = HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse("newclass://schedule"))
        setOnClickPendingIntent(R.id.widget_schedule_root, open)
        setPendingIntentTemplate(android.R.id.list, open)
        setOnClickPendingIntent(R.id.widget_schedule_refresh, PendingIntent.getBroadcast(
            context, 0, TodayScheduleWidgetProvider.refreshIntent(context), PendingIntent.FLAG_IMMUTABLE,
        ))
    }

    private fun renderElectricity(
        context: Context, views: RemoteViews, power: ElectricitySnapshot, palette: WidgetPalette,
        style: WidgetStyle, size: WidgetSize,
    ) = with(views) {
        val original = style.palette == "system" && style.opacity == 100
        if (original) {
            setInt(R.id.widget_electricity_content, "setBackgroundResource", R.drawable.widget_power_bg)
        } else {
            setInt(R.id.widget_electricity_content, "setBackgroundColor", palette.paper.withOpacity(style.opacity))
        }
        show(R.id.widget_electricity_wave, original && size != WidgetSize.WIDE)
        show(R.id.widget_electricity_side_cat, size == WidgetSize.WIDE)
        show(R.id.widget_electricity_cat, size != WidgetSize.WIDE)
        val inset = if (size == WidgetSize.LARGE) (context.resources.displayMetrics.density * 12).toInt() else 0
        setViewPadding(R.id.widget_electricity_content, inset, inset, inset, 0)
        val placeholder = context.getString(R.string.widget_value_placeholder)
        setTextViewText(R.id.widget_electricity_degree, power.degree.ifEmpty { placeholder })
        setTextViewText(R.id.widget_electricity_build, power.build.ifEmpty { placeholder })
        setTextViewText(R.id.widget_electricity_room, power.room.ifEmpty { placeholder })
        setTextColor(R.id.widget_electricity_title, palette.ink)
        setTextColor(R.id.widget_electricity_build, palette.ink)
        setTextColor(R.id.widget_electricity_room, palette.muted)
        setTextColor(R.id.widget_electricity_unit, palette.accent)
        setTextColor(R.id.widget_electricity_degree, palette.ink)
        setTextColor(R.id.widget_electricity_updated, if (power.failed) palette.error else palette.muted)
        setTextViewText(R.id.widget_electricity_updated, status(context, power.updated, power.failed, R.string.widget_electricity_updated)
            .ifEmpty { if (power.degree.isEmpty()) context.getString(R.string.widget_electricity_none) else "" })
        setOnClickPendingIntent(R.id.widget_electricity_root, HomeWidgetLaunchIntent.getActivity(
            context, MainActivity::class.java, Uri.parse("newclass://electricity"),
        ))
        val refresh = Intent(context, ElectricityWidgetProvider::class.java).setAction(ElectricityWidgetProvider.ACTION_REFRESH)
        setOnClickPendingIntent(R.id.widget_electricity_refresh, PendingIntent.getBroadcast(
            context, 2002, refresh, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        ))
    }

    private fun status(context: Context, updated: String, failed: Boolean, label: Int) = when {
        failed && updated.isNotEmpty() -> context.getString(R.string.widget_cached_after_error, updated)
        failed -> context.getString(R.string.widget_refresh_failed)
        updated.isNotEmpty() -> context.getString(label, updated)
        else -> ""
    }
}
