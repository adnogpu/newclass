package com.adnogpu.newclass.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

class TodayScheduleWidgetProvider : CampusWidgetProvider() {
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
            -> WidgetRenderer.updateAll(context)
        }
    }

    companion object {
        private const val ACTION_REFRESH = "com.adnogpu.newclass.widget.REFRESH_SCHEDULE"
        private const val ALARM_REQUEST_CODE = 1001

        fun refreshIntent(context: Context): Intent =
            Intent(context, TodayScheduleWidgetProvider::class.java).setAction(ACTION_REFRESH)

        internal fun scheduleRefresh(context: Context, atMillis: Long?) {
            val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val pending = PendingIntent.getBroadcast(
                context, ALARM_REQUEST_CODE, refreshIntent(context),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            if (atMillis == null) {
                manager.cancel(pending)
                return
            }
            try {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms()) {
                    manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
                    return
                }
            } catch (_: SecurityException) {
                // The grant can be revoked between the check and setExact.
            }
            try {
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
            } catch (_: SecurityException) {
                // Both schedule-bearing providers also have a 30-minute update period.
            }
        }
    }
}
