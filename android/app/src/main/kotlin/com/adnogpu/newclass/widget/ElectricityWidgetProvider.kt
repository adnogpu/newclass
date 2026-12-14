package com.adnogpu.newclass.widget

import android.content.Context
import android.content.Intent
import androidx.work.Constraints
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager
import dev.fluttercommunity.workmanager.BackgroundWorker
import dev.fluttercommunity.workmanager.UNIQUE_NAME_KEY

class ElectricityWidgetProvider : CampusWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_REFRESH) {
            WidgetRenderer.updateAll(context)
            enqueueRefresh(context)
        }
    }

    companion object {
        const val ACTION_REFRESH =
            "com.adnogpu.newclass.widget.REFRESH_ELECTRICITY"
        private const val MANUAL_REFRESH_WORK = "newclass.electricity.manual"

        private fun enqueueRefresh(context: Context) {
            try {
                val input = Data.Builder()
                    .putString(
                        BackgroundWorker.DART_TASK_KEY,
                        "electricity-refresh",
                    )
                    .putString(UNIQUE_NAME_KEY, MANUAL_REFRESH_WORK)
                    .build()
                val request = OneTimeWorkRequest.Builder(
                    BackgroundWorker::class.java,
                )
                    .setInputData(input)
                    .setConstraints(
                        Constraints.Builder()
                            .setRequiredNetworkType(NetworkType.CONNECTED)
                            .build(),
                    )
                    .build()
                WorkManager.getInstance(context).enqueueUniqueWork(
                    MANUAL_REFRESH_WORK,
                    ExistingWorkPolicy.REPLACE,
                    request,
                )
            } catch (_: Throwable) {
                // The periodic refresh remains available if this enqueue fails.
            }
        }
    }
}
