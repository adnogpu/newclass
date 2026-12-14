package com.adnogpu.newclass.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.widget.RemoteViews
import com.adnogpu.newclass.R

class TodayScheduleWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        updateAll(context)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        updateAll(context)
    }

    override fun onDisabled(context: Context) {
        scheduleRefresh(context, null)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_REFRESH,
            Intent.ACTION_DATE_CHANGED,
            Intent.ACTION_BOOT_COMPLETED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_USER_PRESENT,
            Intent.ACTION_SCREEN_ON,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            -> updateAll(context)
        }
    }

    companion object {
        private const val ACTION_REFRESH =
            "com.adnogpu.newclass.widget.REFRESH_SCHEDULE"
        private const val ALARM_REQUEST_CODE = 1001

        fun refreshIntent(context: Context): Intent =
            Intent(context, TodayScheduleWidgetProvider::class.java).setAction(ACTION_REFRESH)

        fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, TodayScheduleWidgetProvider::class.java),
            )
            if (ids.isEmpty()) return

            val snapshot = WidgetRenderer.loadSchedule(context)
            val refresh = PendingIntent.getBroadcast(
                context, 0, refreshIntent(context), PendingIntent.FLAG_IMMUTABLE,
            )
            for (id in ids) {
                val views = RemoteViews(context.packageName, R.layout.widget_today_schedule)
                ScheduleWidgetService.bind(context, views, id, snapshot)
                WidgetRenderer.renderSchedule(context, views, snapshot)
                views.setOnClickPendingIntent(R.id.widget_schedule_refresh, refresh)
                manager.updateAppWidget(id, views)
            }
            scheduleRefresh(context, snapshot.nextRefresh)
        }

        private fun scheduleRefresh(context: Context, atMillis: Long?) {
            val alarmManager =
                context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                PendingIntent.FLAG_IMMUTABLE
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                ALARM_REQUEST_CODE,
                refreshIntent(context),
                flags,
            )
            if (atMillis == null) {
                alarmManager.cancel(pendingIntent)
                return
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    !alarmManager.canScheduleExactAlarms()
                ) {
                    // Exact alarms need a special-access grant on Android 12+.
                    // Inexact idle alarms still refresh near the target time.
                    alarmManager.setAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        atMillis,
                        pendingIntent,
                    )
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    alarmManager.setExactAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        atMillis,
                        pendingIntent,
                    )
                } else {
                    @Suppress("DEPRECATION")
                    alarmManager.setExact(
                        AlarmManager.RTC_WAKEUP,
                        atMillis,
                        pendingIntent,
                    )
                }
            } catch (_: SecurityException) {
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        alarmManager.setAndAllowWhileIdle(
                            AlarmManager.RTC_WAKEUP,
                            atMillis,
                            pendingIntent,
                        )
                    } else {
                        @Suppress("DEPRECATION")
                        alarmManager.set(
                            AlarmManager.RTC_WAKEUP,
                            atMillis,
                            pendingIntent,
                        )
                    }
                } catch (_: SecurityException) {
                    // Fall back to the 30-minute widget update period.
                }
            }
        }
    }
}
