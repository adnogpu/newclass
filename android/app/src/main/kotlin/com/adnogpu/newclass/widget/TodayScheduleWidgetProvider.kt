package com.adnogpu.newclass.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat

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

        // Both inexact alarms and TIME_TICK may arrive late. Schedule one local
        // callback while awake, keeping the RTC alarm for idle and process death.
        private val handler by lazy { Handler(Looper.getMainLooper()) }
        private var fallbackAt: Long? = null
        private var callback: Runnable? = null

        private fun armCallback(app: Context) {
            callback?.let { handler.removeCallbacks(it) }
            callback = null
            val target = fallbackAt ?: return
            val task = Runnable {
                if (fallbackAt == target) checkBoundary(app)
            }
            callback = task
            handler.postDelayed(task, (target - System.currentTimeMillis()).coerceAtLeast(0L))
        }

        private fun checkBoundary(app: Context) {
            val target = fallbackAt ?: return
            if (System.currentTimeMillis() >= target) {
                WidgetRenderer.updateAll(app)
            } else {
                // Handler uses uptime, which stops in deep sleep.
                armCallback(app)
            }
        }

        private val boundaryReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val target = fallbackAt ?: return
                if (intent.action != Intent.ACTION_TIME_TICK || System.currentTimeMillis() >= target) {
                    checkBoundary(context.applicationContext)
                }
            }
        }

        private fun watchBoundary(context: Context, target: Long?) {
            val app = context.applicationContext
            if (target == null && fallbackAt != null) {
                app.unregisterReceiver(boundaryReceiver)
            } else if (target != null && fallbackAt == null) {
                ContextCompat.registerReceiver(app, boundaryReceiver, IntentFilter().apply {
                    addAction(Intent.ACTION_TIME_TICK)
                    addAction(Intent.ACTION_SCREEN_ON)
                    addAction(Intent.ACTION_USER_PRESENT)
                }, ContextCompat.RECEIVER_NOT_EXPORTED)
            }
            fallbackAt = target
            armCallback(app)
        }

        // Return whether the actual boundary has an exact alarm. The separate
        // non-waking window lets the launcher stop counting before a late alarm.
        internal fun scheduleRefresh(context: Context, atMillis: Long?, switchAt: Long? = null): Boolean {
            val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            fun alarm(code: Int) = PendingIntent.getBroadcast(
                context, code, refreshIntent(context),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val pending = alarm(ALARM_REQUEST_CODE)
            val switch = alarm(ALARM_REQUEST_CODE + 1)
            manager.cancel(switch)
            if (atMillis == null) {
                watchBoundary(context, null)
                manager.cancel(pending)
                return false
            }
            try {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms()) {
                    manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
                    watchBoundary(context, null)
                    return true
                }
            } catch (_: SecurityException) {
                // The grant can be revoked between the check and setExact.
            }
            watchBoundary(context, atMillis)
            try {
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
                if (switchAt != null && switchAt < atMillis && switchAt > System.currentTimeMillis()) {
                    manager.setWindow(AlarmManager.RTC, switchAt, 10 * 60_000L, switch)
                }
            } catch (_: SecurityException) {
                // Both schedule-bearing providers also have a 30-minute update period.
            }
            return false
        }
    }
}
