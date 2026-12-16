package com.adnogpu.newclass.reminders

import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import es.antonborri.home_widget.HomeWidgetPlugin
import java.math.BigDecimal
import java.security.MessageDigest
import java.time.Instant
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Base64

/** Shared by the foreground and background Flutter engines and the system broadcast receiver. */
object Reminders {
    private const val ARMED = "armed"
    private const val BRIEFING_AT = "briefing.at"
    private const val BRIEFING_ARMED = "briefing.armed"
    private const val BRIEFINGS_SENT = "briefing.sent"
    private const val TASKS_ARMED = "tasks.armed"
    private const val TASKS_SENT = "tasks.sent"
    private const val TASKS_SHOWN = "tasks.shown"
    private const val LIVE_EVENT = "live.event"
    private const val LIVE_RENDER = "live.render"
    private const val DISMISSED = "live.dismissed"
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
            .putBoolean("live", options.live)
            .putBoolean("changes", options.changes)
            .putBoolean("morningBriefing", options.morningBriefing)
            .putBoolean("eveningBriefing", options.eveningBriefing)
            .putInt("morningMinute", options.morningMinute)
            .putInt("eveningMinute", options.eveningMinute)
            .apply()
        if (old.morningBriefing && !options.morningBriefing) {
            SilentNotifications.cancel(context, SilentNotifications.BRIEFING + Briefing.MORNING.name)
        }
        if (old.eveningBriefing && !options.eveningBriefing) {
            SilentNotifications.cancel(context, SilentNotifications.BRIEFING + Briefing.EVENING.name)
        }
        refreshBriefings(context, options, old)
        if (old.changes && !options.changes) SilentNotifications.cancel(context, SilentNotifications.CHANGES)
        if (old.power && !options.power) clearPower(context)
        if (old.pickup && !options.pickup) SilentNotifications.cancel(context, SilentNotifications.PICKUP)
        return options.asMap()
    }

    fun status(context: Context): Map<String, Any> {
        val access = SilentNotifications.access(context)
        val prefs = state(context)
        val nextAt = prefs.getLong(BRIEFING_AT, 0L)
        val now = ZonedDateTime.now()
        return mapOf(
            "briefingNextAt" to nextAt,
            "briefingArmed" to (nextAt > 0L && prefs.getBoolean(BRIEFING_ARMED, true)),
            "briefingPending" to prefs.briefingSlots().values.any { it.pending(now) },
            "permission" to access.permission, "enabled" to access.enabled,
            "channelEnabled" to access.channelEnabled, "channelSilent" to access.channelSilent,
            "canNotify" to access.canNotify, "channelId" to SilentNotifications.CHANNEL,
            "exact" to CourseTimer.exact(context),
            "promoted" to (access.canNotify && SilentNotifications.canPromote(context)),
            "taskReminders" to state(context).getBoolean(TASKS_ARMED, false),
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
        val plan = if (options.course || options.live) runCatching {
            val raw = HomeWidgetPlugin.getData(context).getString("today_schedule_json", null)
            coursePlan(raw, now, options.minutes.takeIf { options.course }, options.live)
        }.getOrDefault(CoursePlan()) else CoursePlan()
        val dismissed = state(context).getString(DISMISSED, null)?.split(',').orEmpty().toSet()
        val due = plan.due.associateWith { it.uri() }.filterValues { digest(it.toString()) !in dismissed }
        SilentNotifications.cancel(context, SilentNotifications.COURSE,
            due.values.mapTo(mutableSetOf()) { SilentNotifications.COURSE + digest(it.toString()) })
        val progressAt = refreshLive(context, plan.current, now, dismissed)
        val armed = CourseTimer.replace(context, listOfNotNull(plan.nextAt, progressAt).minOrNull())
        state(context).edit().putBoolean(ARMED, armed).apply()
        for ((course, uri) in due) {
            val remaining = course.startsAt.toInstant().toEpochMilli() - System.currentTimeMillis()
            if (remaining <= 0L) continue
            val details = listOf(course.startsAt.toLocalTime().toString(), course.room, course.teacher)
                .filter { it.isNotBlank() }.joinToString(" · ")
            postOnce(context, SilentNotifications.COURSE, uri.toString(), uri, course.name, details, remaining)
        }
        return armed
    }

    private fun CourseAlarm.uri(): Uri {
        val builder = Uri.parse("newclass://schedule").buildUpon()
        for ((key, value) in parameters()) builder.appendQueryParameter(key, value)
        return builder.build()
    }

    @Synchronized
    internal fun dismissed(context: Context, event: String) {
        val prefs = state(context)
        val recent = prefs.getString(DISMISSED, null)?.split(',').orEmpty()
        prefs.edit().putString(DISMISSED, (recent + event).takeLast(32).joinToString(",")).apply()
        if (prefs.getString(LIVE_EVENT, null) == event) SilentNotifications.cancel(context, SilentNotifications.LIVE)
    }

    private fun refreshLive(
        context: Context,
        live: LiveCourse?,
        now: ZonedDateTime,
        dismissed: Set<String>,
    ): Long? {
        val prefs = state(context)
        val previous = prefs.getString(LIVE_EVENT, null)
        fun clear() {
            if (previous != null) {
                SilentNotifications.cancel(context, SilentNotifications.LIVE)
                prefs.edit().remove(LIVE_EVENT).remove(LIVE_RENDER).apply()
            }
        }
        if (live == null || !SilentNotifications.access(context).canNotify) {
            clear()
            return null
        }
        val uri = live.course.uri()
        val event = digest(uri.toString())
        if (event in dismissed) {
            clear()
            return null
        }
        val render = digest("$live|${live.progress(now)}|${SilentNotifications.canPromote(context)}")
        if (previous == event && SilentNotifications.isActive(context, SilentNotifications.LIVE) &&
            prefs.getString(LIVE_RENDER, null) == render) return live.nextProgress(now)
        if (!SilentNotifications.postLive(context, event, uri, live, now)) {
            clear()
            return null
        }
        prefs.edit().putString(LIVE_EVENT, event).putString(LIVE_RENDER, render).apply()
        return live.nextProgress(now)
    }

    @Synchronized
    internal fun onBriefingAlarm(context: Context) {
        if (state(context).contains(BRIEFING_AT)) refreshBriefings(context)
    }

    private fun SharedPreferences.briefingSlots() = buildMap {
        for (type in Briefing.entries) {
            val key = "briefing.${type.name}"
            val at = getLong("$key.next", 0L)
            if (at > 0L) put(type, BriefingSlot(at, getLong("$key.pending", 0L), getLong("$key.retry", 0L)))
        }
    }

    @Synchronized
    fun refreshBriefings(context: Context) {
        val options = config(context)
        refreshBriefings(context, options, options)
    }

    private fun refreshBriefings(context: Context, options: ReminderConfig, previous: ReminderConfig) {
        val prefs = state(context)
        val at = prefs.getLong(BRIEFING_AT, 0L).takeIf { it > 0L }
        if (!options.morningBriefing && !options.eveningBriefing && at == null) return
        val now = ZonedDateTime.now()
        val today = now.toLocalDate()
        val midnight = today.plusDays(1).atStartOfDay(now.zone).toInstant().toEpochMilli()
        val sent = prefs.getString(BRIEFINGS_SENT, null)?.split(',')?.toSet().orEmpty()
        val data by lazy { HomeWidgetPlugin.getData(context).all }
        val plan = briefingPlan(options, now, at, sent, prefs.briefingSlots(), previous,
            inexact = !CourseTimer.exact(context)) { type ->
            if (!SilentNotifications.access(context).canNotify) return@briefingPlan false
            val body = type.body(data, now)
            val timeout = midnight - System.currentTimeMillis()
            timeout > 0 && SilentNotifications.post(context, SilentNotifications.BRIEFING + type.name,
                Uri.parse("newclass://schedule"), type.title, body, timeout)
        }
        val nextAt = plan.nextAt
        val armed = CourseTimer.replace(context, nextAt, CourseTimer.BRIEFING)
        val edit = prefs.edit().putBoolean(BRIEFING_ARMED, armed)
        // Keep the intended wake time on registration failure so status and a later refresh can recover.
        if (nextAt != null) edit.putLong(BRIEFING_AT, nextAt) else edit.remove(BRIEFING_AT)
        for (type in Briefing.entries) {
            val key = "briefing.${type.name}"
            val slot = plan.slots[type]
            if (slot == null) {
                edit.remove("$key.next").remove("$key.pending").remove("$key.retry")
            } else {
                edit.putLong("$key.next", slot.nextAt).putLong("$key.pending", slot.pendingAt)
                    .putLong("$key.retry", slot.retryAt)
            }
        }
        if (plan.sent != sent) edit.putString(BRIEFINGS_SENT, plan.sent.toList().takeLast(64).joinToString(","))
        edit.apply()
    }

    fun testBriefing(context: Context): Boolean = SilentNotifications.post(
        context, SilentNotifications.BRIEFING + "TEST", Uri.parse("newclass://settings"),
        "校园简报测试", "这是一条静音测试通知，不影响早晚简报的发送。", 5 * 60_000L,
    )

    @Synchronized
    internal fun onTasksAlarm(context: Context) {
        if (state(context).getBoolean(TASKS_ARMED, false)) refreshTasks(context)
    }

    @Synchronized
    fun refreshTasks(context: Context): Boolean {
        val now = ZonedDateTime.now()
        val plan = runCatching {
            taskPlan(HomeWidgetPlugin.getData(context).getString("planner_tasks", null), now)
        }.getOrDefault(TaskPlan())
        val armed = CourseTimer.replace(context, plan.nextAt, CourseTimer.TASKS)
        val prefs = state(context)
        val edit = prefs.edit().putBoolean(TASKS_ARMED, armed)
        // An edit invalidates the displayed text, but renaming a task must not re-alert it.
        fun TaskAlarm.version() = digest(toString())
        fun TaskAlarm.event() = digest("$id|$remind")
        val shown = prefs.getStringSet(TASKS_SHOWN, null).orEmpty()
        if (shown.isNotEmpty() && !plan.current.map { it.version() }.containsAll(shown)) {
            SilentNotifications.cancel(context, SilentNotifications.TASK)
            edit.remove(TASKS_SHOWN)
        }
        val sent = prefs.getStringSet(TASKS_SENT, null).orEmpty()
        val time = System.currentTimeMillis()
        val due = plan.current.filter { it.isDue(time) && it.event() !in sent }
        if (due.isNotEmpty()) {
            val first = due.first()
            val deadline = Instant.ofEpochMilli(first.due).atZone(now.zone)
                .format(DateTimeFormatter.ofPattern("M月d日 HH:mm"))
            val title = if (due.size == 1) first.title else "${due.size} 项待办提醒"
            val body = if (due.size == 1) "$deadline 截止" else due.take(4).joinToString("、") { it.title }
            val timeout = due.minOf { it.expires } - System.currentTimeMillis()
            if (timeout > 0 && SilentNotifications.post(context, SilentNotifications.TASK,
                    Uri.parse("newclass://tasks"), title, body, timeout)) {
                edit.putStringSet(TASKS_SHOWN, due.mapTo(mutableSetOf()) { it.version() })
                edit.putStringSet(TASKS_SENT, (sent + due.map { it.event() })
                    .intersect(plan.current.map { it.event() }.toSet()))
            }
        }
        edit.apply()
        return armed
    }

    @Synchronized
    fun changes(context: Context, count: Int): Boolean {
        if (count <= 0 || !config(context).changes) return false
        return SilentNotifications.post(context, SilentNotifications.CHANGES, Uri.parse("newclass://changes"),
            "课表有 $count 处变动", "点击查看课程变动详情")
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
        val dismiss = if (category == SilentNotifications.COURSE && key != null) {
            SilentNotifications.dismissIntent(context, key, System.currentTimeMillis() + timeout)
        } else null
        if (!SilentNotifications.post(context, category + key.orEmpty(), uri, title, body, timeout, dismiss)) return false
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
        CourseTimer.replace(context, null, CourseTimer.TASKS)
        CourseTimer.replace(context, null, CourseTimer.BRIEFING)
        SilentNotifications.cancel(context, "newclass.reminders.")
    }
}
