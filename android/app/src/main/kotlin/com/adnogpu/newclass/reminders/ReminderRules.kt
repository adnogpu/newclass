package com.adnogpu.newclass.reminders

import org.json.JSONObject
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Duration

internal data class ReminderConfig(
    val course: Boolean = false,
    val minutes: Int = 10,
    val power: Boolean = false,
    val thresholds: List<Int> = listOf(30, 15, 8),
    val forecast: Boolean = false,
    val pickup: Boolean = false,
    val live: Boolean = false,
    val changes: Boolean = false,
    val morningBriefing: Boolean = false,
    val eveningBriefing: Boolean = false,
    val morningMinute: Int = 7 * 60,
    val eveningMinute: Int = 21 * 60,
) {
    fun updated(values: Map<*, *>): ReminderConfig {
        val levels = (values["thresholds"] as? List<*>)
            ?.mapNotNull { it.positiveInt() }
            ?.distinct()?.sortedDescending()?.takeIf { it.isNotEmpty() }
        return ReminderConfig(
            course = values["course"] as? Boolean ?: course,
            minutes = values["minutes"].positiveInt()?.takeIf { it <= 1440 } ?: minutes,
            power = values["power"] as? Boolean ?: power,
            thresholds = levels ?: thresholds,
            forecast = values["forecast"] as? Boolean ?: forecast,
            pickup = values["pickup"] as? Boolean ?: pickup,
            live = values["live"] as? Boolean ?: live,
            changes = values["changes"] as? Boolean ?: changes,
            morningBriefing = values["morningBriefing"] as? Boolean ?: morningBriefing,
            eveningBriefing = values["eveningBriefing"] as? Boolean ?: eveningBriefing,
            morningMinute = values["morningMinute"].minuteOfDay() ?: morningMinute,
            eveningMinute = values["eveningMinute"].minuteOfDay() ?: eveningMinute,
        )
    }

    private fun Any?.minuteOfDay(): Int? {
        val value = (this as? Number)?.toDouble() ?: return null
        return value.toInt().takeIf { it in 0..1439 && it.toDouble() == value }
    }

    private fun Any?.positiveInt(): Int? {
        val value = (this as? Number)?.toDouble() ?: return null
        return value.toInt().takeIf { it > 0 && it.toDouble() == value }
    }

    fun asMap(): Map<String, Any> = mapOf(
        "course" to course, "minutes" to minutes, "power" to power,
        "thresholds" to thresholds, "forecast" to forecast, "pickup" to pickup,
        "live" to live, "changes" to changes,
        "morningBriefing" to morningBriefing, "eveningBriefing" to eveningBriefing,
        "morningMinute" to morningMinute, "eveningMinute" to eveningMinute,
    )
}

internal data class PowerState(
    val degree: Double,
    val fetchedAt: Long,
    val forecastSent: Boolean,
    val lastForecastAt: Long,
) {
    fun encode(): String = JSONObject()
        .put("degree", degree).put("fetchedAt", fetchedAt)
        .put("forecastSent", forecastSent).put("lastForecastAt", lastForecastAt)
        .toString()

    companion object {
        fun decode(raw: String?): PowerState? = runCatching {
            val json = JSONObject(raw ?: return null)
            PowerState(
                json.getDouble("degree"), json.getLong("fetchedAt"),
                json.optBoolean("forecastSent"), json.optLong("lastForecastAt"),
            )
        }.getOrNull()
    }
}

internal data class PowerUpdate(
    val state: PowerState,
    val threshold: Int?,
    val advisory: String?,
) {
    val shouldNotify: Boolean get() = threshold != null || advisory != null
}

private val forecastInterval = Duration.ofDays(1).toMillis()

/** Null means even the stored reading must stay unchanged, e.g. a late background response. */
internal fun ReminderConfig.evaluatePower(
    previous: PowerState?,
    rawDegree: Double,
    fetchedAt: Long,
    advisory: String?,
): PowerUpdate? {
    if (!power || !rawDegree.isFinite() || fetchedAt <= (previous?.fetchedAt ?: 0L)) return null
    // Match the displayed precision used by ElectricityHistory in Dart.
    val degree = BigDecimal(rawDegree).setScale(2, RoundingMode.HALF_UP).toDouble()

    // A recharge re-arms only levels the balance actually rose above.
    val threshold = thresholds.lastOrNull {
        degree < it && (previous == null || previous.degree >= it)
    }
    val warning = advisory?.trim()?.takeIf { forecast && it.isNotEmpty() }
    val lastForecast = previous?.lastForecastAt ?: 0L
    val alreadyWarned = warning != null && previous?.forecastSent == true
    val standalone = !alreadyWarned && previous?.degree != degree &&
        (lastForecast == 0L || fetchedAt - lastForecast >= forecastInterval)
    val message = warning?.takeIf { threshold != null || standalone }
    return PowerUpdate(
        PowerState(
            degree, fetchedAt, alreadyWarned || message != null,
            if (message != null) fetchedAt else lastForecast,
        ),
        threshold, message,
    )
}

internal data class NotificationAccess(
    val permission: Boolean,
    val enabled: Boolean,
    val channelEnabled: Boolean,
    val channelSilent: Boolean,
) {
    val canNotify: Boolean get() = permission && enabled && channelEnabled && channelSilent
}
