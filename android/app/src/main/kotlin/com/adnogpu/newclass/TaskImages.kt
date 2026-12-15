package com.adnogpu.newclass

import android.app.Activity
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

internal class TaskImages {
    private var pending: MethodChannel.Result? = null

    fun pick(activity: Activity, result: MethodChannel.Result) {
        if (pending != null) return result.error("busy", "正在选择图片", null)
        pending = result
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
            }, REQUEST)
        } catch (_: Exception) {
            pending = null
            result.error("picker", "无法打开系统图片选择器", null)
        }
    }

    fun finish(activity: Activity, uri: Uri?) {
        val result = pending ?: return
        pending = null
        if (uri == null) return result.success(null)
        val context = activity.applicationContext
        Thread {
            val folder = File(context.filesDir, "task_images")
            val id = UUID.randomUUID().toString()
            val temp = File(folder, "$id.part")
            val file = runCatching {
                require(uri.scheme == "content")
                check(folder.isDirectory || folder.mkdirs())
                context.contentResolver.openInputStream(uri)!!.use { input ->
                    temp.outputStream().buffered().use { output ->
                        val buffer = ByteArray(32 * 1024)
                        var total = 0
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            total += n
                            require(total <= 20 * 1024 * 1024)
                            output.write(buffer, 0, n)
                        }
                    }
                }
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(temp.path, bounds)
                require(bounds.outWidth > 0 && bounds.outHeight > 0 &&
                    bounds.outWidth.toLong() * bounds.outHeight <= 64_000_000)
                val ext = when (bounds.outMimeType) {
                    "image/jpeg" -> "jpg"
                    "image/png" -> "png"
                    "image/webp" -> "webp"
                    "image/gif" -> "gif"
                    "image/heif", "image/heic" -> "heic"
                    else -> error("unsupported image")
                }
                File(folder, "$id.$ext").also { check(temp.renameTo(it)) }
            }.getOrNull()
            if (file == null) temp.delete()
            activity.runOnUiThread {
                if (activity.isDestroyed) file?.delete()
                else if (file == null) result.error("image", "图片无法读取或过大，请选择 20 MB 以内的常用图片", null)
                else result.success(file.absolutePath)
            }
        }.start()
    }

    companion object { const val REQUEST = 2005 }
}
