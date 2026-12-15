package com.adnogpu.newclass.reminders

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import com.adnogpu.newclass.MainActivity
import com.adnogpu.newclass.R
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter

internal object SilentNotifications {
    const val CHANNEL = "newclass_silent_reminders_v1"
    const val COURSE = "newclass.reminders.course."
    const val LIVE = "newclass.reminders.live"
    const val CHANGES = "newclass.reminders.changes"
    const val TASK = "newclass.reminders.task."
    const val BRIEFING = "newclass.reminders.briefing."
    // NotificationCompat.Builder.setRequestPromotedOngoing from AndroidX Core 1.17.
    private const val REQUEST_PROMOTED = "android.requestPromotedOngoing"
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

    fun post(
        context: Context,
        tag: String,
        uri: Uri,
        title: String,
        body: String,
        timeout: Long = 0L,
        dismiss: PendingIntent? = null,
    ): Boolean = runCatching {
        val notification = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_reminder_silent)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, uri))
            .setAutoCancel(true)
            .setDeleteIntent(dismiss)
            .setTimeoutAfter(timeout)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .build()
        send(context, tag, notification)
    }.getOrDefault(false)

    fun canPromote(context: Context): Boolean = Build.VERSION.SDK_INT >= 36 && runCatching {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.canPostPromotedNotifications() &&
            manager.getNotificationChannel(CHANNEL)?.importance == NotificationManager.IMPORTANCE_LOW
    }.getOrDefault(false)

    fun dismissIntent(context: Context, event: String, until: Long): PendingIntent {
        val intent = Intent(context, ReminderReceiver::class.java).setAction(ReminderReceiver.DISMISS_LIVE)
            .setData(Uri.parse("newclass://dismiss/$event?until=$until"))
        return PendingIntent.getBroadcast(context, 2304, intent, PendingIntent.FLAG_IMMUTABLE)
    }

    @Suppress("DEPRECATION")
    fun postLive(context: Context, event: String, uri: Uri, live: LiveCourse, now: ZonedDateTime): Boolean = runCatching {
        val end = live.target.toInstant().toEpochMilli()
        val remaining = end - System.currentTimeMillis()
        if (remaining <= 0 || !access(context).canNotify) return false
        val course = live.course
        val next = live.next?.let {
            val pattern = if (it.startsAt.toLocalDate() == now.toLocalDate()) "HH:mm" else "M月d日 HH:mm"
            val time = it.startsAt.format(DateTimeFormatter.ofPattern(pattern))
            "下节 $time ${it.room.ifBlank { it.name }}"
        }
        val details = if (live.upcoming) {
            listOf("${live.target.toLocalTime()} 上课", course.teacher).filter { it.isNotBlank() }.joinToString(" · ")
        } else listOfNotNull("${live.target.toLocalTime()} 下课", next).joinToString(" · ")
        // Compat setSilent(true) implicitly groups on O+, making a Live Update ineligible.
        // Keep this notification ungrouped, with no defaults, sound or vibration.
        val builder = Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_reminder_silent)
            .setContentTitle(listOf(course.name, course.room).filter { it.isNotBlank() }.joinToString(" · "))
            .setContentText(details)
            .setContentIntent(HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, uri))
            .setDeleteIntent(dismissIntent(context, event, end))
            .setOngoing(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPriority(Notification.PRIORITY_LOW)
            .setDefaults(0).setSound(null).setVibrate(null)
            .setOnlyAlertOnce(true)
            .setTimeoutAfter(remaining)
            .setWhen(end).setShowWhen(true).setUsesChronometer(true).setChronometerCountDown(true)
        if (!live.upcoming) builder.setProgress(100, live.progress(now), false)
        val regular = builder.build().clone()
        if (Build.VERSION.SDK_INT >= 36 && canPromote(context)) {
            val promoted = runCatching {
                builder.setShortCriticalText(live.target.toLocalTime().toString())
                builder.extras.putBoolean(REQUEST_PROMOTED, true)
                if (!live.upcoming) builder.setStyle(Notification.ProgressStyle()
                    .addProgressSegment(Notification.ProgressStyle.Segment(100))
                    .setProgress(live.progress(now)))
                builder.build().takeIf { it.hasPromotableCharacteristics() }
            }.getOrNull()
            if (promoted != null && send(context, LIVE, promoted)) return true
        }
        send(context, LIVE, regular)
    }.getOrDefault(false)

    @SuppressLint("MissingPermission") // Check the current, effective channel before every post and update.
    private fun send(context: Context, tag: String, notification: Notification): Boolean = runCatching {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!access(context).canNotify) return false
        manager.notify(tag, ID, notification)
        true
    }.getOrDefault(false)

    fun isActive(context: Context, tag: String): Boolean = runCatching {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.activeNotifications.any { it.id == ID && it.tag == tag }
    }.getOrDefault(false)

    fun cancel(context: Context, prefix: String, keep: Set<String> = emptySet()) {
        runCatching {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            for (item in manager.activeNotifications) {
                if (item.id == ID && item.tag?.startsWith(prefix) == true && item.tag !in keep) {
                    manager.cancel(item.tag, ID)
                }
            }
        }
    }
}
