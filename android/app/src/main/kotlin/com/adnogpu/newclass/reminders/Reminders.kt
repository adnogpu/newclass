package com.adnogpu.newclass.reminders

import android.content.Context
import android.net.Uri
import es.antonborri.home_widget.HomeWidgetPlugin
import java.math.BigDecimal
import java.security.MessageDigest
import java.time.ZonedDateTime
import java.util.Base64

/** Shared by the foreground and background Flutter engines and the system broadcast receiver. */
object Reminders {
    private const val ARMED = "armed"
    private const val POWER_KEY = "power."

    private fun settings(context: Context) = context.getSharedPreferences("reminder_options", Context.MODE_PRIVATE)
    private fun state(context: Context) = context.getSharedPreferences("reminder_state", Context.MODE_PRIVATE)

    private fun config(context: Context): ReminderConfig {
        val values = settings(context).all.toMutableMap()
        val levels = values["thresholds"] as? String
        if (levels != null) values["thresholds"] = levels.split(',').mapNotNull { it.toIntOrNull() }
        return ReminderConfig().updated(values)
    }

    fun readConfig(context: Context): Map<String, Any> = config(context).asMap()

    @Synchronized
    fun saveConfig(context: Context, values: Map<*, *>): Map<String, Any> {
        val old = config(context)
        val options = old.updated(values)
        settings(context).edit()
            .putBoolean("course", options.course)
            .putInt("minutes", options.minutes)
            .putBoolean("power", options.power)
            .putString("thresholds", options.thresholds.joinToString(","))
            .putBoolean("forecast", options.forecast)
            .putBoolean("pickup", options.pickup)
            .apply()
        if (old.course && !options.course) {
            CourseTimer.replace(context, null)
            state(context).edit().remove(ARMED).apply()
            SilentNotifications.cancel(context, SilentNotifications.COURSE)
        }
        if (old.power && !options.power) clearPower(context)
        if (old.pickup && !options.pickup) SilentNotifications.cancel(context, SilentNotifications.PICKUP)
        return options.asMap()
    }

    fun status(context: Context): Map<String, Any> {
        val access = SilentNotifications.access(context)
        return mapOf(
            "permission" to access.permission, "enabled" to access.enabled,
            "channelEnabled" to access.channelEnabled, "channelSilent" to access.channelSilent,
            "canNotify" to access.canNotify, "channelId" to SilentNotifications.CHANNEL,
            "exact" to CourseTimer.exact(context),
        )
    }

    @Synchronized
    internal fun onAlarm(context: Context) {
        // Ignore broadcasts already queued when the account or schedule was cleared.
        if (state(context).getBoolean(ARMED, false)) refreshSchedule(context)
    }

    @Synchronized
    fun refreshSchedule(context: Context): Boolean {
        val options = config(context)
        val now = ZonedDateTime.now()
        val plan = if (options.course) runCatching {
            val raw = HomeWidgetPlugin.getData(context).getString("today_schedule_json", null)
            coursePlan(raw, now, options.minutes)
        }.getOrDefault(CoursePlan()) else CoursePlan()
        val armed = CourseTimer.replace(context, plan.nextAt)
        state(context).edit().putBoolean(ARMED, armed).apply()
        for (course in plan.due) {
            val builder = Uri.parse("newclass://schedule").buildUpon()
            for ((key, value) in course.parameters()) builder.appendQueryParameter(key, value)
            val uri = builder.build()
            val remaining = course.startsAt.toInstant().toEpochMilli() - System.currentTimeMillis()
            if (remaining <= 0L) continue
            val details = listOf(course.startsAt.toLocalTime().toString(), course.room, course.teacher)
                .filter { it.isNotBlank() }.joinToString(" · ")
            postOnce(context, SilentNotifications.COURSE, uri.toString(), uri, course.name, details, remaining)
        }
        return armed
    }

    @Synchronized
    fun onPower(
        context: Context,
        roomKey: String,
        degree: Number,
        fetchedAt: Long,
        advisory: String? = null,
    ): Boolean {
        if (roomKey.isBlank()) return false
        val prefs = state(context)
        val room = digest(roomKey)
        val key = POWER_KEY + room
        val previous = PowerState.decode(prefs.getString(key, null))
        val update = config(context).evaluatePower(previous, degree.toDouble(), fetchedAt, advisory)
            ?: return false
        prefs.edit().putString(key, update.state.encode()).apply()
        val tag = SilentNotifications.POWER + room
        if (!update.shouldNotify) {
            if (previous != null && update.state.degree > previous.degree) SilentNotifications.cancel(context, tag)
            return false
        }
        val balance = BigDecimal.valueOf(update.state.degree).stripTrailingZeros().toPlainString()
        val title = update.threshold?.let { "宿舍电量低于 $it 度" } ?: "宿舍用电提醒"
        val body = listOfNotNull("学校最近返回 $balance 度，读数可能延迟", update.advisory).joinToString("。")
        return SilentNotifications.post(context, tag, Uri.parse("newclass://electricity"), title, body)
    }

    @Synchronized
    fun notifyPickup(context: Context, title: String, body: String, eventId: String? = null): Boolean {
        if (!config(context).pickup) return false
        return postOnce(context, SilentNotifications.PICKUP, eventId, Uri.parse("newclass://pickup"), title, body)
    }

    private fun postOnce(
        context: Context,
        category: String,
        eventId: String?,
        uri: Uri,
        title: String,
        body: String,
        timeout: Long = 0L,
    ): Boolean {
        val key = eventId?.takeIf { it.isNotBlank() }?.let(::digest)
        val prefs = state(context)
        val recent = prefs.getString(category, null)?.split(',').orEmpty()
        if (key != null && key in recent) return false
        if (!SilentNotifications.post(context, category + key.orEmpty(), uri, title, body, timeout)) return false
        if (key != null) {
            prefs.edit().putString(category, (recent + key).takeLast(64).joinToString(",")).apply()
        }
        return true
    }

    private fun digest(value: String): String = Base64.getUrlEncoder().withoutPadding()
        .encodeToString(MessageDigest.getInstance("SHA-256").digest(value.toByteArray()))

    @Synchronized
    fun clearPower(context: Context) {
        val prefs = state(context)
        val edit = prefs.edit()
        for (key in prefs.all.keys) if (key.startsWith(POWER_KEY)) edit.remove(key)
        edit.apply()
        SilentNotifications.cancel(context, SilentNotifications.POWER)
    }

    @Synchronized
    fun cancelAll(context: Context) {
        state(context).edit().clear().apply()
        CourseTimer.replace(context, null)
        SilentNotifications.cancel(context, "newclass.reminders.")
    }
}
