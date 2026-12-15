package com.adnogpu.newclass.reminders

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

class ReminderReceiver : BroadcastReceiver() {
    companion object {
        const val DISMISS_LIVE = "com.adnogpu.newclass.reminders.DISMISS_LIVE"
    }

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            CourseTimer.ACTION -> Reminders.onAlarm(context)
            CourseTimer.TASKS -> Reminders.onTasksAlarm(context)
            CourseTimer.BRIEFING -> Reminders.onBriefingAlarm(context)
            DISMISS_LIVE -> {
                val uri = intent.data ?: return
                val until = uri.getQueryParameter("until")?.toLongOrNull() ?: return
                // A timed-out preview must not be mistaken for a user dismissal at class start.
                if (System.currentTimeMillis() < until) uri.lastPathSegment?.let { Reminders.dismissed(context, it) }
            }
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_DATE_CHANGED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED,
            -> {
                Reminders.refreshSchedule(context)
                Reminders.refreshTasks(context)
                Reminders.refreshBriefings(context)
            }
        }
    }
}

/** One replaceable alarm per domain, independent of installed widgets. */
internal object CourseTimer {
    const val ACTION = "com.adnogpu.newclass.reminders.COURSE"
    const val TASKS = "com.adnogpu.newclass.reminders.TASKS"
    const val BRIEFING = "com.adnogpu.newclass.reminders.BRIEFING"

    private fun alarms(context: Context) = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    fun exact(context: Context): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        runCatching { alarms(context).canScheduleExactAlarms() }.getOrDefault(false)

    fun replace(context: Context, at: Long?, action: String = ACTION): Boolean = runCatching {
        val manager = alarms(context)
        val intent = Intent(context, ReminderReceiver::class.java).setAction(action)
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
