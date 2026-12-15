package com.adnogpu.newclass

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.AlarmManager
import android.app.NotificationManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import androidx.work.WorkInfo
import androidx.work.WorkManager
import com.adnogpu.newclass.reminders.SilentNotifications
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

object BackgroundDiagnostics {
    private const val PERIODIC = "newclass.electricity.periodic"
    private val executor = Executors.newSingleThreadExecutor()
    private val providers = mapOf(
        "schedule" to "widget.TodayScheduleWidgetProvider",
        "electricity" to "widget.ElectricityWidgetProvider",
        "combined" to "widget.CombinedWidgetProvider",
        "tasks" to "widget.TasksWidgetProvider",
        "countdown" to "widget.CountdownWidgetProvider",
        "nextClass" to "widget.NextClassWidgetProvider",
        "weekSchedule" to "widget.WeekScheduleWidgetProvider",
        "weather" to "widget.CampusWeatherWidgetProvider",
    )

    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "backgroundDiagnostics" -> {
                val app = activity.applicationContext
                // WorkManager initialization and its database future both stay off the UI thread.
                executor.execute {
                    val data = runCatching { inspect(app) }.getOrNull()
                    Handler(Looper.getMainLooper()).post { result.success(data) }
                }
            }
            "openDiagnosticSettings" -> {
                val target = (call.arguments as? Map<*, *>)?.get("target") as? String
                result.success(openSettings(activity, target))
            }
            else -> result.notImplemented()
        }
    }

    private fun inspect(app: Context): Map<String, Any?> {
        val power = runCatching { app.getSystemService(PowerManager::class.java) }.getOrNull()
        val notifications = runCatching { app.getSystemService(NotificationManager::class.java) }.getOrNull()
        val data = mutableMapOf<String, Any?>(
            "brand" to Build.BRAND,
            "manufacturer" to Build.MANUFACTURER,
            "permission" to runCatching {
                Build.VERSION.SDK_INT < 33 || app.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                    PackageManager.PERMISSION_GRANTED
            }.getOrNull(),
            "enabled" to runCatching { notifications?.areNotificationsEnabled() }.getOrNull(),
            "exact" to runCatching {
                if (Build.VERSION.SDK_INT < 31) true
                else app.getSystemService(AlarmManager::class.java)?.canScheduleExactAlarms()
            }.getOrNull(),
            "exempt" to runCatching { power?.isIgnoringBatteryOptimizations(app.packageName) }.getOrNull(),
            "powerSaver" to runCatching { power?.isPowerSaveMode }.getOrNull(),
            "restricted" to runCatching {
                if (Build.VERSION.SDK_INT >= 28) app.getSystemService(ActivityManager::class.java)?.isBackgroundRestricted
                else null
            }.getOrNull(),
            "widgets" to providers.mapValues { (_, provider) ->
                runCatching {
                    val component = ComponentName(app, "${app.packageName}.$provider")
                    AppWidgetManager.getInstance(app).getAppWidgetIds(component).size
                }.getOrNull()
            },
        )
        // Read the actual channel without creating it or posting a test notification.
        runCatching {
            val channel = (notifications ?: return@runCatching).getNotificationChannel(SilentNotifications.CHANNEL)
            data["channelExists"] = channel != null
            if (channel != null) {
                data["channelEnabled"] = channel.importance > NotificationManager.IMPORTANCE_NONE
                data["channelSilent"] = SilentNotifications.isSilentChannel(
                    channel.importance, channel.sound != null, channel.shouldVibrate(),
                )
            }
        }
        runCatching {
            val infos = WorkManager.getInstance(app).getWorkInfosForUniqueWork(PERIODIC)
                .get(2, TimeUnit.SECONDS)
            // Old cancelled instances can coexist with a replacement. Only an active
            // periodic worker provides an estimate, never the one-off widget refresh.
            val work = infos.firstOrNull { !it.state.isFinished }
            data["workState"] = work?.state?.name ?: "INACTIVE"
            if (work?.state == WorkInfo.State.ENQUEUED) {
                val next = work.nextScheduleTimeMillis
                if (next in 1L..8640000000000000L) data["nextAt"] = next
            }
        }
        return data
    }

    private fun openSettings(activity: Activity, target: String?): Boolean {
        val uri = Uri.fromParts("package", activity.packageName, null)
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri)
        val notifications = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        val intents = when (target) {
            "app", "autostart" -> emptyList()
            "battery" -> listOf(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            "powerSaver" -> listOf(Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS))
            "exact" -> if (Build.VERSION.SDK_INT >= 31) listOf(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, uri)) else emptyList()
            "notifications" -> listOf(notifications)
            "channel" -> listOf(
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, SilentNotifications.CHANNEL),
                notifications,
            )
            else -> return false
        }
        return (intents + details).any { intent -> runCatching { activity.startActivity(intent) }.isSuccess }
    }
}
