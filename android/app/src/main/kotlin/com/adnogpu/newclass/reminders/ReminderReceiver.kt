package com.adnogpu.newclass.reminders

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            CourseTimer.ACTION -> Reminders.onAlarm(context)
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_DATE_CHANGED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED,
            -> Reminders.refreshSchedule(context)
        }
    }
}

/** One explicit alarm for the whole timetable, independent of installed widgets. */
internal object CourseTimer {
    const val ACTION = "com.adnogpu.newclass.reminders.COURSE"

    private fun alarms(context: Context) = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    fun exact(context: Context): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        runCatching { alarms(context).canScheduleExactAlarms() }.getOrDefault(false)

    fun replace(context: Context, at: Long?): Boolean = runCatching {
        val manager = alarms(context)
        val intent = Intent(context, ReminderReceiver::class.java).setAction(ACTION)
        val flags = PendingIntent.FLAG_IMMUTABLE or
            (if (at == null) PendingIntent.FLAG_NO_CREATE else PendingIntent.FLAG_UPDATE_CURRENT)
        val operation = PendingIntent.getBroadcast(context, 2302, intent, flags) ?: return false
        if (at == null) {
            manager.cancel(operation)
            operation.cancel()
            return false
        }
        if (exact(context)) {
            try {
                manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, operation)
                return true
            } catch (_: SecurityException) {
                // Special access can be revoked between the check and the binder call.
            }
        }
        manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, operation)
        true
    }.getOrDefault(false)
}
