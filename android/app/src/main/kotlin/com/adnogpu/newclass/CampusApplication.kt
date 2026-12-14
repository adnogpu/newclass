package com.adnogpu.newclass

import android.app.Application
import com.adnogpu.bridge.CampusBridgePlugin
import com.adnogpu.newclass.reminders.Reminders
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class CampusApplication : Application(), CampusBridgePlugin.Host {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val value = when (call.method) {
            "state" -> state()
            "configure" -> {
                Reminders.saveConfig(this, call.arguments as Map<*, *>)
                Reminders.refreshSchedule(this)
                state()
            }
            "schedule" -> Reminders.refreshSchedule(this)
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
