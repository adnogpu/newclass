package com.adnogpu.newclass.widget

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Bundle

class CombinedWidgetProvider : CampusWidgetProvider()

abstract class CampusWidgetProvider : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        // HomeWidget also broadcasts an empty id array when only the combined
        // widget is installed. AppWidgetProvider would skip onUpdate in that case.
        if (intent.action == AppWidgetManager.ACTION_APPWIDGET_UPDATE &&
            intent.getIntArrayExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS).let { it == null || it.isEmpty() }
        ) {
            WidgetRenderer.updateAll(context)
            return
        }
        super.onReceive(context, intent)
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        WidgetRenderer.updateAll(context)

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        newOptions: Bundle,
    ) = WidgetRenderer.updateAll(context)

    // Removing the last standalone schedule must keep the alarm for any combined widgets.
    override fun onDisabled(context: Context) = WidgetRenderer.updateAll(context)
}
