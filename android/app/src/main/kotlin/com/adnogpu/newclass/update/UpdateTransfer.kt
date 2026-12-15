package com.adnogpu.newclass.update

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

internal data class UpdatePackage(
    val code: Long, val name: String, val size: Long, val sha: String, val route: String,
) {
    init {
        require(code in 1..Int.MAX_VALUE && name.isNotBlank() && name.length <= 100)
        require(size in 4..1073741824L && sha.matches(Regex("[0-9a-f]{64}")))
        require(route.isEmpty() || route in HOSTS)
    }

    val hosts get() = if (route.isEmpty()) HOSTS else listOf(route)
    val key get() = "$code-$size-$sha"

    companion object {
        val HOSTS = listOf("v4.gh-proxy.org", "gh-proxy.org", "v6.gh-proxy.org", "cdn.gh-proxy.org")
    }
}

internal data class ApkIdentity(val id: String, val code: Long, val name: String?, val signers: Set<String>)

internal fun UpdatePackage.accepts(current: ApkIdentity, candidate: ApkIdentity): Boolean =
    current.id == candidate.id && candidate.code == code && code > current.code && candidate.name == name &&
        current.signers.isNotEmpty() && current.signers == candidate.signers

internal fun UpdatePackage.matches(file: File, check: () -> Unit = {}): Boolean {
    if (!file.isFile || file.length() != size) return false
    val digest = MessageDigest.getInstance("SHA-256")
    file.inputStream().use { input ->
        val buffer = ByteArray(65536)
        while (true) {
            check()
            val length = input.read(buffer)
            if (length < 0) break
            digest.update(buffer, 0, length)
        }
    }
    return digest.digest().joinToString("") { "%02x".format(it) } == sha
}

/** Files are private to one (versionCode, length, SHA-256) tuple. A strong
 * validator also protects resumes against a replacement at the mutable latest URL. */
internal class UpdateTransfer(
    private val spec: UpdatePackage,
    directory: File,
    private val check: () -> Unit,
    private val progress: (String, Long, Boolean) -> Unit,
    private val connect: (URL) -> HttpURLConnection = { it.openConnection() as HttpURLConnection },
) {
    private val part = File(directory, "${spec.key}.part")
    private val validator = File(directory, "${spec.key}.etag")
    val apk = File(directory, "${spec.key}.apk")
    @Volatile private var connection: HttpURLConnection? = null

    fun stop() = connection?.disconnect()

    private fun reset() {
        if (part.exists() && !part.delete()) throw IOException("无法重置下载")
        validator.delete()
    }

    fun download(): File {
        if (apk.exists()) {
            if (spec.matches(apk, check)) return apk
            apk.delete()
        }
        var failure: IOException? = null
        for (host in spec.hosts) {
            check()
            try {
                if (part.length() > spec.size) reset()
                if (part.length() == spec.size && finish(host)) return apk
                progress(host, part.length(), false)
                // At most one fresh GET per host after an unsatisfiable/stale range.
                if (!request(host)) {
                    if (part.length() == spec.size && finish(host)) return apk
                    reset()
                    if (!request(host)) throw IOException("分段范围无效")
                }
                if (part.length() != spec.size) throw IOException("下载中断，已保留进度")
                if (!finish(host)) throw IOException("安装包校验失败")
                return apk
            } catch (error: IOException) {
                check()
                failure = error
            }
        }
        throw failure ?: IOException("无法连接更新线路")
    }

    private fun finish(host: String): Boolean {
        progress(host, spec.size, true)
        if (!spec.matches(part, check)) {
            reset()
            return false
        }
        check()
        if (!part.renameTo(apk)) throw IOException("无法保存安装包")
        validator.delete()
        return true
    }

    private fun request(host: String): Boolean {
        check()
        val offset = part.length()
        val oldTag = validator.takeIf { it.isFile }?.readText()?.takeIf { strongTag(it) }
        val url = URL("https://$host/https://github.com/adnogpu/newclass/releases/download/latest/newclass.apk?_t=${System.currentTimeMillis()}")
        val http = connect(url)
        connection = http
        try {
            http.instanceFollowRedirects = false
            http.useCaches = false
            http.connectTimeout = 12000
            http.readTimeout = 20000
            http.setRequestProperty("Accept-Encoding", "identity")
            if (offset > 0) {
                http.setRequestProperty("Range", "bytes=$offset-")
                if (oldTag != null) http.setRequestProperty("If-Range", oldTag)
            }
            check()
            val status = http.responseCode
            if (status == 416) return false
            if (status != 200 && status != 206) throw IOException("更新线路响应异常")
            val type = http.contentType?.substringBefore(';')?.trim()?.lowercase()
            if (type?.startsWith("text/") == true || type?.contains("json") == true ||
                type?.contains("xml") == true || !http.contentEncoding.orEmpty().lowercase().let { it == "" || it == "identity" }) {
                throw IOException("无效的安装包响应")
            }
            val tag = http.getHeaderField("ETag")?.takeIf { strongTag(it) }
            val start = if (status == 206) offset else 0L
            val range = http.getHeaderField("Content-Range")
            val length = if (status == 206) {
                val fields = range?.let { RANGE.matchEntire(it)?.groupValues }
                val end = fields?.get(2)?.toLongOrNull()
                if (fields == null || fields[1].toLongOrNull() != start || end == null ||
                    end !in start until spec.size || fields[3].toLongOrNull() != spec.size) {
                    throw IOException("服务器返回的分段与版本不匹配")
                }
                if (start > 0 && oldTag != null && oldTag != tag) return false
                end - start + 1
            } else {
                if (range != null) throw IOException("完整响应含分段信息")
                spec.size
            }
            if (http.contentLengthLong >= 0 && http.contentLengthLong != length) throw IOException("响应长度异常")
            http.inputStream.buffered().use { input ->
                if (start == 0L) {
                    input.mark(4)
                    if (!MAGIC.all { input.read() == it }) throw IOException("安装包格式异常")
                    input.reset()
                    check()
                    reset()
                    if (tag != null) validator.writeText(tag)
                }
                copy(input, host, start, length)
            }
            return true
        } finally {
            http.disconnect()
            connection = null
        }
    }

    private fun copy(input: InputStream, host: String, start: Long, length: Long) {
        var count = 0L
        part.outputStreamFor(start).use { output ->
            val buffer = ByteArray(65536)
            while (true) {
                check()
                val n = input.read(buffer)
                if (n < 0) break
                check()
                if (count + n > length) throw IOException("分段超出范围")
                output.write(buffer, 0, n)
                count += n
                progress(host, start + count, false)
            }
        }
        if (count != length) throw IOException("下载中断，已保留进度")
    }

    private fun File.outputStreamFor(offset: Long): java.io.FileOutputStream {
        if (length() != offset) throw IOException("本地分段已变化")
        return java.io.FileOutputStream(this, offset > 0)
    }

    private companion object {
        val MAGIC = intArrayOf(80, 75, 3, 4)
        val RANGE = Regex("bytes ([0-9]+)-([0-9]+)/([0-9]+)", RegexOption.IGNORE_CASE)
        fun strongTag(tag: String) = tag.length in 2..256 && tag.first() == '"' && tag.last() == '"' &&
            tag.all { it.code in 33..126 }
    }
}
