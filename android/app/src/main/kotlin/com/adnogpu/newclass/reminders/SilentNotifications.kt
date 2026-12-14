package com.adnogpu.newclass.reminders

import android.Manifest
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import com.adnogpu.newclass.MainActivity
import com.adnogpu.newclass.R
import es.antonborri.home_widget.HomeWidgetLaunchIntent

internal object SilentNotifications {
    const val CHANNEL = "newclass_silent_reminders_v1"
    const val COURSE = "newclass.reminders.course."
    const val POWER = "newclass.reminders.power."
    const val PICKUP = "newclass.reminders.pickup."
    private const val ID = 2301

    fun access(context: Context): NotificationAccess {
        val permission = Build.VERSION.SDK_INT < 33 ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val enabled = runCatching { manager.areNotificationsEnabled() }.getOrDefault(false)
        val channel = runCatching {
            if (manager.getNotificationChannel(CHANNEL) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL, "静音提醒", NotificationManager.IMPORTANCE_LOW).apply {
                        setSound(null, null)
                        enableVibration(false)
                        enableLights(false)
                        setShowBadge(false)
                    },
                )
            }
            // The user or the OS may have changed the channel since its creation.
            manager.getNotificationChannel(CHANNEL)
        }.getOrNull()
        return NotificationAccess(
            permission, enabled,
            channel != null && channel.importance > NotificationManager.IMPORTANCE_NONE,
            channel != null && isSilentChannel(
                channel.importance, channel.sound != null, channel.shouldVibrate(),
            ),
        )
    }

    internal fun isSilentChannel(importance: Int, hasSound: Boolean, vibrates: Boolean): Boolean =
        importance in NotificationManager.IMPORTANCE_MIN..NotificationManager.IMPORTANCE_LOW &&
            !hasSound && !vibrates

    @SuppressLint("MissingPermission") // access() checks the runtime grant immediately before notify.
    fun post(
        context: Context,
        tag: String,
        uri: Uri,
        title: String,
        body: String,
        timeout: Long = 0L,
    ): Boolean = runCatching {
        val notification = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_reminder_silent)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, uri))
            .setAutoCancel(true)
            .setTimeoutAfter(timeout)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .build()
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!access(context).canNotify) return false
        manager.notify(tag, ID, notification)
        true
    }.getOrDefault(false)

    fun cancel(context: Context, prefix: String) {
        runCatching {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            for (item in manager.activeNotifications) {
                if (item.id == ID && item.tag?.startsWith(prefix) == true) {
                    manager.cancel(item.tag, ID)
                }
            }
        }
    }
}
