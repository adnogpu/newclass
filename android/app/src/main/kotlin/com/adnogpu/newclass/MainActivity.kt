package com.adnogpu.newclass

import android.app.AlarmManager
import android.Manifest
import android.content.pm.PackageManager
import com.adnogpu.newclass.reminders.Reminders
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.FileProvider
import com.adnogpu.newclass.widget.TodayScheduleWidgetProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.ArrayDeque

class MainActivity : FlutterActivity() {
    private val permissionIntents = ArrayDeque<Intent>()
    private val permissionRequestCode = 2001

    override fun onResume() {
        super.onResume()
        // Reconcile missed midnight/end-of-lesson alarms without a network sync.
        sendBroadcast(TodayScheduleWidgetProvider.refreshIntent(this))
        Reminders.refreshSchedule(this)
    }

    override fun onNewIntent(intent: Intent) {
        // The widget stream may still be starting when Android restores a task.
        setIntent(intent)
        super.onNewIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "newclass/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ocrCaptcha" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null) {
                            result.error("bad_args", "missing bytes", null)
                        } else {
                            CaptchaOcrEngine.recognize(
                                applicationContext,
                                bytes,
                                onSuccess = { result.success(it) },
                                onError = { error ->
                                    result.error("ocr_failed", error.message, null)
                                },
                            )
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("bad_args", "missing path", null)
                        } else {
                            installApk(path, result)
                        }
                    }
                    "appVersion" -> {
                        try {
                            val info = packageManager.getPackageInfo(packageName, 0)
                            val code = if (Build.VERSION.SDK_INT >= 28) {
                                info.longVersionCode.toInt()
                            } else {
                                @Suppress("DEPRECATION")
                                info.versionCode
                            }
                            result.success(
                                mapOf(
                                    "code" to code,
                                    "name" to (info.versionName ?: ""),
                                ),
                            )
                        } catch (error: Exception) {
                            result.error("version_failed", error.message, null)
                        }
                    }
                    "openCampusIdentity", "pinCampusIdentity" -> CampusShortcuts.handle(this, call, result)
                    "saveExport" -> saveExport(call.argument("name"), call.argument("bytes"), result)
                    "requestNotifications" -> requestNotifications(result)
                    "notificationSettings" -> {
                        val channel = Reminders.status(this)["channelId"] as? String
                        val action = if (channel != null) Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS
                            else Settings.ACTION_APP_NOTIFICATION_SETTINGS
                        try {
                            startActivity(Intent(action)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                .putExtra(Settings.EXTRA_CHANNEL_ID, channel))
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "openAppSettings" -> {
                        try {
                            val intent = Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName"),
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (error: Exception) {
                            result.error("settings_failed", error.message, null)
                        }
                    }
                    "requestStartupPermissions" -> {
                        requestStartupPermissions()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private var notificationRequest: MethodChannel.Result? = null
    private var exportRequest: Pair<ByteArray, MethodChannel.Result>? = null

    private fun requestNotifications(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 33 || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
        } else if (notificationRequest != null) {
            result.success(false)
        } else {
            notificationRequest = result
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 2003)
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code == 2003) {
            notificationRequest?.success(grants.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            notificationRequest = null
        }
    }

    private fun saveExport(name: String?, bytes: ByteArray?, result: MethodChannel.Result) {
        val mime = when (name?.substringAfterLast('.')) {
            "ics" -> "text/calendar"
            "png" -> "image/png"
            else -> return result.error("format", "不支持的文件类型", null)
        }
        if (bytes == null || bytes.isEmpty() || exportRequest != null) {
            return result.error("export", "无法保存课表", null)
        }
        exportRequest = bytes to result
        try {
            startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mime
                putExtra(Intent.EXTRA_TITLE, name)
            }, 2004)
        } catch (_: Exception) {
            exportRequest = null
            result.error("export", "设备没有可用的文件选择器", null)
        }
    }

    private fun requestStartupPermissions() {
        permissionIntents.clear()
        val powerManager = getSystemService(PowerManager::class.java)
        if (powerManager != null &&
            !powerManager.isIgnoringBatteryOptimizations(packageName)
        ) {
            permissionIntents.add(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:$packageName"),
                ),
            )
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val alarmManager = getSystemService(AlarmManager::class.java)
            if (alarmManager != null && !alarmManager.canScheduleExactAlarms()) {
                permissionIntents.add(
                    Intent(
                        Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                        Uri.parse("package:$packageName"),
                    ),
                )
            }
        }
        launchNextPermission()
    }

    private fun launchNextPermission() {
        val intent = permissionIntents.pollFirst() ?: return
        try {
            startActivityForResult(intent, permissionRequestCode)
        } catch (_: Exception) {
            launchNextPermission()
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 2004) {
            val (bytes, result) = exportRequest ?: return
            exportRequest = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) return result.success(false)
            Thread {
                try {
                    requireNotNull(contentResolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                    runOnUiThread { result.success(true) }
                } catch (_: Exception) {
                    runOnUiThread { result.error("export", "文件写入失败", null) }
                }
            }.start()
        } else if (requestCode == permissionRequestCode) {
            launchNextPermission()
        }
    }

    private fun installApk(path: String, result: MethodChannel.Result) {
        try {
            val file = File(path).canonicalFile
            val cacheRoot = cacheDir.canonicalFile
            if (!file.path.startsWith(cacheRoot.path + File.separator)) {
                throw IllegalArgumentException("invalid path")
            }
            if (!file.exists()) {
                throw IllegalArgumentException("file missing")
            }
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_ACTIVITY_NEW_TASK,
                )
            }
            startActivity(intent)
            result.success(true)
        } catch (error: Exception) {
            result.error("install_failed", error.message, null)
        }
    }

    // The OCR session is process-scoped. Closing it from onDestroy can race an
    // in-flight inference when the activity is recreated; let the process own it.
}
