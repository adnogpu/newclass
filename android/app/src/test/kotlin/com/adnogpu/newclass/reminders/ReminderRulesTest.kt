package com.adnogpu.newclass.reminders

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ReminderRulesTest {
    private val power = ReminderConfig(power = true)
    private val forecast = power.copy(forecast = true)
    private val day = 86_400_000L

    @Test
    fun defaultsAreOptInAndPartialChangesPreserveOtherSwitches() {
        assertEquals(
            mapOf("course" to false, "minutes" to 10, "power" to false,
                "thresholds" to listOf(30, 15, 8), "forecast" to false, "pickup" to false,
                "live" to false, "changes" to false,
                "morningBriefing" to false, "eveningBriefing" to false,
                "morningMinute" to 420, "eveningMinute" to 1260),
            ReminderConfig().asMap(),
        )
        val configured = power.updated(mapOf(
            "thresholds" to listOf(5, 0, 20L, -1, 5, 1.5, "30"), "minutes" to 15L, "pickup" to true,
        ))
        assertEquals(power.copy(minutes = 15, thresholds = listOf(20, 5), pickup = true), configured)
        assertEquals(configured, configured.updated(mapOf("thresholds" to emptyList<Int>(), "minutes" to -1)))
        val live = configured.updated(mapOf("live" to true, "changes" to true))
        assertEquals(configured.copy(live = true, changes = true), live)
        assertEquals(live.copy(changes = false), live.updated(mapOf("changes" to false)))
        assertNull(ReminderConfig(forecast = true).evaluatePower(null, 2.0, 1, "预警"))
    }

    @Test
    fun firstLowReadingAndCrossingSeveralLevelsUseOnlyMostUrgentLevel() {
        assertEquals(8, power.evaluatePower(null, -0.5, 1, null)!!.threshold)
        val high = power.evaluatePower(null, 50.0, 1, null)!!
        assertFalse(high.shouldNotify)
        val low = power.evaluatePower(high.state, 7.99, 2, "关闭的预测")!!
        assertEquals(8, low.threshold)
        assertNull(low.advisory)
        assertFalse(power.evaluatePower(low.state, 7.0, 3, null)!!.shouldNotify)
        val partial = power.evaluatePower(low.state, 18.0, 4, null)!!
        assertFalse(partial.shouldNotify)
        assertEquals(15, power.evaluatePower(partial.state, 13.0, 5, null)!!.threshold)
        val full = power.evaluatePower(partial.state, 60.0, 6, null)!!
        val edge = power.evaluatePower(full.state, 30.0, 7, null)!!
        assertFalse(edge.shouldNotify)
        assertEquals(30, power.evaluatePower(edge.state, 29.99, 8, null)!!.threshold)
    }

    @Test
    fun duplicateOldOrInvalidReadingsNeverOverwritePersistedState() {
        val saved = forecast.evaluatePower(null, 7.0, 100, "预计不足一天")!!.state
        assertEquals(saved, PowerState.decode(saved.encode()))
        assertNull(PowerState.decode("not json"))
        assertNull(power.evaluatePower(saved, 50.0, 100, null))
        assertNull(power.evaluatePower(saved, 50.0, 90, null))
        assertNull(power.evaluatePower(saved, Double.NaN, 101, null))
        assertNull(power.evaluatePower(null, Double.POSITIVE_INFINITY, 101, null))
        assertNull(power.evaluatePower(null, 2.0, 0, null))
        val same = power.evaluatePower(saved, 7.0, 110, null)!!
        assertFalse(same.shouldNotify)
        assertEquals(110L, same.state.fetchedAt)
    }

    @Test
    fun forecastRequiresChangedReadingAndStaysQuietUntilRecoveredAndCooledDown() {
        val healthy = forecast.evaluatePower(null, 60.0, 1, null)!!
        val identical = forecast.evaluatePower(healthy.state, 60.00001, 2, "预测")!!
        assertFalse(identical.shouldNotify)
        val warned = forecast.evaluatePower(identical.state, 59.0, 3, " 预测 ")!!
        assertEquals("预测", warned.advisory)
        assertNull(warned.threshold)
        val pending = forecast.evaluatePower(warned.state, 58.0, day + 4, "预测变化")!!
        assertFalse(pending.shouldNotify)
        val recovered = forecast.evaluatePower(warned.state, 58.0, 4, " ")!!
        assertFalse(recovered.shouldNotify)
        val soon = forecast.evaluatePower(recovered.state, 57.0, day + 2, "预测")!!
        assertFalse(soon.shouldNotify)
        assertTrue(forecast.evaluatePower(soon.state, 56.0, day + 3, "预测")!!.shouldNotify)
    }

    @Test
    fun thresholdAndForecastShareOneUpdateAndDoNotTriggerAnImmediateFollowup() {
        val update = forecast.evaluatePower(null, 14.0, 1, "不足两天")!!
        assertEquals(15, update.threshold)
        assertEquals("不足两天", update.advisory)
        assertFalse(forecast.evaluatePower(update.state, 13.0, 2, "不足一天")!!.shouldNotify)
        assertFalse(power.evaluatePower(null, 60.0, 1, "未开启预测")!!.shouldNotify)
    }

    @Test
    fun allPermissionAndChannelChecksAreRequired() {
        val allowed = NotificationAccess(true, true, true, true)
        assertTrue(allowed.canNotify)
        assertFalse(allowed.copy(permission = false).canNotify)
        assertFalse(allowed.copy(enabled = false).canNotify)
        assertFalse(allowed.copy(channelEnabled = false).canNotify)
        assertFalse(allowed.copy(channelSilent = false).canNotify)
        for (importance in -1..5) {
            assertEquals(importance in 1..2, SilentNotifications.isSilentChannel(importance, false, false))
            assertFalse(SilentNotifications.isSilentChannel(importance, true, false))
            assertFalse(SilentNotifications.isSilentChannel(importance, false, true))
        }
    }
}
