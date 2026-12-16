package com.adnogpu.newclass

import android.app.Application
import android.content.res.Configuration
import com.adnogpu.bridge.CampusBridgePlugin
import com.adnogpu.newclass.reminders.Reminders
import com.adnogpu.newclass.widget.WidgetRenderer
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class CampusApplication : Application(), CampusBridgePlugin.Host {
    private var nightMode = Configuration.UI_MODE_NIGHT_UNDEFINED

    override fun onCreate() {
        super.onCreate()
        nightMode = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        val mode = newConfig.uiMode and Configuration.UI_MODE_NIGHT_MASK
        if (mode != nightMode) {
            nightMode = mode
            WidgetRenderer.updateAll(this)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val value = when (call.method) {
            "state" -> state()
            "configure" -> {
                Reminders.saveConfig(this, call.arguments as Map<*, *>)
                Reminders.refreshSchedule(this)
                state()
            }
            "testBriefing" -> Reminders.testBriefing(this)
            "schedule" -> Reminders.refreshSchedule(this)
            "tasks" -> {
                Reminders.refreshTasks(this)
                Reminders.refreshBriefings(this)
                true
            }
            "weatherDemand" -> {
                val config = Reminders.readConfig(this)
                mapOf(
                    "widget" to WidgetRenderer.needsWeather(this),
                    "briefing" to (config["morningBriefing"] == true || config["eveningBriefing"] == true),
                )
            }
            "changes" -> Reminders.changes(this, (call.arguments as? Number)?.toInt() ?: 0)
            "power" -> Reminders.onPower(
                this,
                call.argument<String>("roomKey")!!,
                call.argument<Number>("degree")!!,
                call.argument<Number>("fetchedAt")!!.toLong(),
                call.argument<String>("advisory"),
            )
            "pickup" -> Reminders.notifyPickup(this, "外卖已入柜", "点击查看取餐信息")
            "clearPower" -> { Reminders.clearPower(this); null }
            "reset" -> { Reminders.cancelAll(this); null }
            else -> return result.notImplemented()
        }
        result.success(value)
    }

    private fun state() = Reminders.readConfig(this) + Reminders.status(this)
}
