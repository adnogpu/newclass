package com.adnogpu.newclass.update

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkInfo
import androidx.work.WorkManager
import com.adnogpu.newclass.reminders.SilentNotifications
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

internal object UpdateJobs {
    private const val JOB = "newclass.update.apk"
    private const val TTL = 7 * 86400000L
    private val executor = Executors.newSingleThreadExecutor()
    private val active = setOf("queued", "downloading", "retrying", "verifying")
    private val legacy = Regex("newclass-[0-9]+\\.apk")
    private val artifact = Regex("[0-9]+-[0-9]+-[a-f0-9]{64}\\.(part|etag|apk)")
    private fun prefs(context: Context) = context.getSharedPreferences(JOB, Context.MODE_PRIVATE)
    fun directory(context: Context): File = File(context.cacheDir, "updates").also {
        check(it.canonicalFile.parentFile == context.cacheDir.canonicalFile && (it.isDirectory || it.mkdirs())) {
            "更新缓存不可用"
        }
    }

    private fun SharedPreferences.spec(): UpdatePackage? {
        val sha = getString("sha256", null) ?: return null
        return UpdatePackage(getLong("versionCode", 0), getString("versionName", null).orEmpty(),
            getLong("size", 0), sha, getString("route", null).orEmpty())
    }

    private fun SharedPreferences.active() = getString("state", null) in active
    private fun SharedPreferences.owns(id: UUID) = getString("id", null) == id.toString() && active()

    @Synchronized fun current(context: Context, id: UUID): UpdatePackage? =
        prefs(context).takeIf { it.owns(id) }?.spec()

    @Synchronized fun report(context: Context, id: UUID, state: String, host: String,
        speed: Long = 0, error: String = "") {
        val store = prefs(context)
        if (!store.owns(id)) return
        store.edit().putString("state", state).putString("host", host).putLong("speed", speed)
            .putString("error", error).putLong("updated", System.currentTimeMillis()).commit()
        if (state == "ready") {
            SilentNotifications.post(context, JOB, Uri.parse("newclass://update"),
                "新版本 ${store.spec()!!.name} 已下载", "点按查看更新并确认安装", TTL)
        }
    }

    private fun clear(context: Context, keep: String? = null) {
        val dir = directory(context)
        for (file in dir.listFiles().orEmpty()) {
            if (artifact.matches(file.name) && (keep == null || !file.name.startsWith("$keep."))) {
                check(file.delete() || !file.exists()) { "无法删除更新缓存" }
            }
        }
        context.cacheDir.listFiles()?.filter { legacy.matches(it.name) }?.forEach { it.delete() }
        SilentNotifications.cancel(context, JOB)
        prefs(context).edit().clear().commit()
    }

    private fun start(context: Context, call: MethodCall) {
        val store = prefs(context)
        check(!store.active()) { "已有下载任务，请先取消" }
        require(call.argument<String>("apk") == "newclass.apk")
        val spec = UpdatePackage(call.argument<Number>("versionCode")!!.toLong(),
            call.argument<String>("versionName")!!, call.argument<Number>("size")!!.toLong(),
            call.argument<String>("sha256")!!, call.argument<String>("route")!!)
        check(spec.code > installed(context).code) { "此版本无需安装" }
        val request = OneTimeWorkRequest.Builder(UpdateWorker::class.java)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setBackoffCriteria(BackoffPolicy.LINEAR, 15, TimeUnit.SECONDS).build()
        clear(context, spec.key)
        check(store.edit().putLong("versionCode", spec.code).putString("versionName", spec.name)
            .putLong("size", spec.size).putString("sha256", spec.sha).putString("apk", "newclass.apk")
            .putString("route", spec.route).putString("id", request.id.toString())
            .putLong("updated", System.currentTimeMillis()).putString("state", "queued").commit())
        WorkManager.getInstance(context).enqueueUniqueWork(JOB, ExistingWorkPolicy.REPLACE, request).result.get()
    }

    private fun status(context: Context): Map<String, *>? {
        val store = prefs(context)
        val spec = store.spec()
        if (spec == null) {
            clear(context)
            return null
        }
        val manager = WorkManager.getInstance(context)
        val id = UUID.fromString(store.getString("id", null))
        val age = System.currentTimeMillis() - store.getLong("updated", 0)
        if (spec.code <= installed(context).code || age > TTL) {
            manager.cancelWorkById(id)
            clear(context)
            return null
        }
        val dir = directory(context)
        val apk = File(dir, "${spec.key}.apk")
        val work = if (store.active()) manager.getWorkInfoById(id).get()?.state else null
        if ((store.active() && (work == null || work.isFinished)) ||
            (store.getString("state", null) == "ready" && apk.length() != spec.size)) {
            store.edit().putString("state", "failed").putString("error", "下载中断或缓存已清理，请重试").commit()
        }
        val result = store.all.toMutableMap<String, Any?>()
        result["received"] = maxOf(apk.length(), File(dir, "${spec.key}.part").length())
        if (work == WorkInfo.State.ENQUEUED && result["state"] != "retrying") result["state"] = "queued"
        if (work != WorkInfo.State.RUNNING || age > 4000) result["speed"] = 0L
        return result
    }

    @Suppress("DEPRECATION")
    private fun flags() = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES

    @Suppress("DEPRECATION")
    private fun PackageInfo.identity(): ApkIdentity {
        val signers = if (Build.VERSION.SDK_INT >= 28) signingInfo?.apkContentsSigners else signatures
        val code = if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong()
        return ApkIdentity(packageName, code, versionName, signers.orEmpty().map { it.toCharsString() }.toSet())
    }

    private fun installed(context: Context) = context.packageManager.getPackageInfo(context.packageName, flags()).identity()

    fun validArchive(context: Context, spec: UpdatePackage, file: File): Boolean {
        val expected = File(directory(context), "${spec.key}.apk")
        if (file.canonicalFile != expected.absoluteFile || file.length() != spec.size) return false
        val candidate = context.packageManager.getPackageArchiveInfo(file.path, flags()) ?: return false
        return spec.accepts(installed(context), candidate.identity())
    }

    private fun install(activity: Activity, sha: String?): Intent {
        val store = prefs(activity)
        val spec = store.spec()
        check(spec != null && sha == spec.sha && store.getString("state", null) == "ready") { "安装包尚未就绪" }
        val file = File(directory(activity), "${spec.key}.apk")
        if (!spec.matches(file) || !validArchive(activity, spec, file)) {
            file.delete()
            SilentNotifications.cancel(activity, JOB)
            store.edit().putString("state", "failed").putString("error", "安装包校验失败，请重新下载").commit()
            error("安装包、版本或签名校验失败")
        }
        if (!activity.packageManager.canRequestPackageInstalls()) {
            return Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}"))
        }
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", file)
        return Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }

    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        executor.execute {
            val context = activity.applicationContext
            try {
                val value = synchronized(this) {
                    when (call.method) {
                        "updateStatus" -> status(context)
                        "startUpdate" -> start(context, call)
                        "cancelUpdate" -> {
                            val store = prefs(context)
                            if (store.active() && store.spec()?.sha == call.argument<String>("sha256")) {
                                val id = UUID.fromString(store.getString("id", null))
                                report(context, id, "cancelled", store.getString("host", null).orEmpty())
                                WorkManager.getInstance(context).cancelWorkById(id)
                            }
                            Unit
                        }
                        "clearUpdate" -> {
                            check(!prefs(context).active()) { "请先取消下载" }
                            clear(context)
                        }
                        "installApk" -> install(activity, call.argument("sha256"))
                        else -> error("未知更新操作")
                    }
                }
                activity.runOnUiThread {
                    if (value is Intent) {
                        try {
                            check(!activity.isFinishing && !activity.isDestroyed)
                            activity.startActivity(value)
                            if (value.action == Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES) {
                                result.error("permission", "允许安装此来源的应用后，请再次点按安装", null)
                            } else result.success(null)
                        } catch (_: Exception) {
                            result.error("install", "无法打开系统安装界面", null)
                        }
                    } else result.success(value as? Map<*, *>)
                }
            } catch (e: Exception) {
                activity.runOnUiThread {
                    result.error("update", if (e is IllegalStateException) e.message else "更新操作失败，请重试", null)
                }
            }
        }
    }
}
