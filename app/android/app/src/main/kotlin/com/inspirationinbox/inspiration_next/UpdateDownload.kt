package com.inspirationinbox.inspiration_next

import android.app.DownloadManager
import android.content.Context
import android.net.Uri
import android.os.Build
import java.io.File
import java.net.URI
import java.nio.file.Files

/**
 * Delegates Android APK updates to the system DownloadManager so downloads keep
 * running when the screen turns off or the app is closed, with progress shown
 * in the system notification shade. Dart still verifies the file SHA-256 and
 * UpdateInstall verifies package name and signing certificates before launch.
 */
internal object UpdateDownload {
    private const val prefsName = "swipe_update_download"
    private const val keyId = "id"
    private const val keyUrl = "url"
    private const val keySha = "sha256"
    private const val keyVersion = "version"
    private const val keyPath = "path"
    private const val allowedPrefix = "/xuan0707-lll/Swipe-File/releases/download/"
    private val shaPattern = Regex("^[a-f0-9]{64}$")
    private val versionPattern = Regex("^[vV]?\\d+\\.\\d+\\.\\d+([-+][0-9A-Za-z.-]+)?$")

    fun isAllowedRequest(url: String, sha256: String): Boolean {
        if (!shaPattern.matches(sha256)) return false
        val uri = runCatching { URI(url) }.getOrNull() ?: return false
        if (!uri.scheme.equals("https", true)) return false
        if (!uri.host.equals("github.com", true)) return false
        if (uri.userInfo != null || uri.query != null || uri.fragment != null) return false
        val path = uri.path ?: return false
        if (!path.startsWith(allowedPrefix) || !path.endsWith(".apk") || ".." in path) return false
        return true
    }

    fun start(context: Context, url: String, sha256: String, version: String): Map<String, Any?> {
        require(isAllowedRequest(url, sha256)) { "invalid" }
        val cleanVersion = if (versionPattern.matches(version)) version.removePrefix("v").removePrefix("V") else "新版"
        val dm = context.getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager
            ?: throw IllegalStateException("unavailable")
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)

        // Reuse an in-progress or finished download for the exact same package.
        val existingId = prefs.getLong(keyId, -1L)
        if (existingId > 0L && prefs.getString(keyUrl, null) == url && prefs.getString(keySha, null) == sha256) {
            val current = query(context, dm, existingId, prefs.getString(keyUrl, "") ?: "",
                prefs.getString(keySha, "") ?: "", prefs.getString(keyVersion, "") ?: "",
                prefs.getString(keyPath, null))
            val state = current["state"]
            if (state == "running" || state == "successful") {
                return current
            }
            runCatching { dm.remove(existingId) }
        } else if (existingId > 0L) {
            runCatching { dm.remove(existingId) }
        }
        prefs.getString(keyPath, null)?.let { oldPath ->
            runCatching { File(oldPath).delete() }
        }

        val root = context.getExternalFilesDir(null) ?: throw IllegalStateException("unavailable")
        val dir = File(root, "updates")
        if (isSymlink(dir) || (!dir.exists() && !dir.mkdirs()) || !dir.isDirectory) {
            throw IllegalStateException("unavailable")
        }
        val dest = File(dir, "update.apk")
        if (isSymlink(dest)) {
            throw IllegalStateException("unavailable")
        }
        if (dest.exists()) {
            dest.delete()
        }

        val request = DownloadManager.Request(Uri.parse(url))
            .setTitle("灵感库 $cleanVersion")
            .setDescription("后台下载更新安装包，锁屏也会继续")
            .setMimeType("application/vnd.android.package-archive")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
            .setAllowedOverMetered(true)
            .setAllowedOverRoaming(true)
            .setDestinationUri(Uri.fromFile(dest))

        val id = try {
            dm.enqueue(request)
        } catch (_: SecurityException) {
            throw IllegalStateException("unavailable")
        } catch (_: IllegalArgumentException) {
            throw IllegalStateException("unavailable")
        }

        prefs.edit()
            .putLong(keyId, id)
            .putString(keyUrl, url)
            .putString(keySha, sha256)
            .putString(keyVersion, cleanVersion)
            .putString(keyPath, dest.absolutePath)
            .apply()

        return mapOf(
            "state" to "running",
            "id" to id,
            "received" to 0L,
            "total" to -1L,
            "paused" to false,
            "url" to url,
            "sha256" to sha256,
            "version" to cleanVersion,
            "path" to dest.absolutePath,
        )
    }

    fun status(context: Context): Map<String, Any?> {
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        val id = prefs.getLong(keyId, -1L)
        if (id <= 0L) return mapOf("state" to "none")
        val dm = context.getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager
            ?: return mapOf("state" to "none")
        val url = prefs.getString(keyUrl, "") ?: ""
        val sha = prefs.getString(keySha, "") ?: ""
        val version = prefs.getString(keyVersion, "") ?: ""
        val fallbackPath = prefs.getString(keyPath, null)
        val result = query(context, dm, id, url, sha, version, fallbackPath)
        if (result["state"] == "none") {
            clear(context)
        }
        return result
    }

    fun cancel(context: Context, removeFile: Boolean = true) {
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        val id = prefs.getLong(keyId, -1L)
        val path = prefs.getString(keyPath, null)
        val dm = context.getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager
        if (id > 0L) {
            runCatching { dm?.remove(id) }
        }
        if (removeFile && path != null) {
            runCatching { File(path).delete() }
        }
        clear(context)
    }

    fun clear(context: Context) {
        context.getSharedPreferences(prefsName, Context.MODE_PRIVATE).edit().clear().apply()
    }

    private fun query(
        context: Context,
        dm: DownloadManager,
        id: Long,
        url: String,
        sha256: String,
        version: String,
        fallbackPath: String?,
    ): Map<String, Any?> {
        val cursor = try {
            dm.query(DownloadManager.Query().setFilterById(id))
        } catch (_: Exception) {
            return mapOf("state" to "none")
        }
        cursor?.use { c ->
            if (!c.moveToFirst()) return mapOf("state" to "none")
            val statusIdx = c.getColumnIndex(DownloadManager.COLUMN_STATUS)
            val gotIdx = c.getColumnIndex(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)
            val totalIdx = c.getColumnIndex(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)
            val reasonIdx = c.getColumnIndex(DownloadManager.COLUMN_REASON)
            val localUriIdx = c.getColumnIndex(DownloadManager.COLUMN_LOCAL_URI)

            val rawStatus = if (statusIdx >= 0) c.getInt(statusIdx) else 0
            val received = if (gotIdx >= 0) c.getLong(gotIdx).coerceAtLeast(0L) else 0L
            val total = if (totalIdx >= 0) c.getLong(totalIdx) else -1L
            val reason = if (reasonIdx >= 0) c.getInt(reasonIdx) else 0
            val localPath = if (localUriIdx >= 0) {
                val rawUri = c.getString(localUriIdx)
                if (!rawUri.isNullOrEmpty()) runCatching { Uri.parse(rawUri).path }.getOrNull() else null
            } else null

            val resolvedPath = resolveInsideUpdates(context, localPath ?: fallbackPath)
            return when (rawStatus) {
                DownloadManager.STATUS_PENDING,
                DownloadManager.STATUS_RUNNING -> mapOf(
                    "state" to "running",
                    "id" to id,
                    "received" to received,
                    "total" to total,
                    "paused" to false,
                    "url" to url,
                    "sha256" to sha256,
                    "version" to version,
                    "path" to resolvedPath,
                )
                DownloadManager.STATUS_PAUSED -> mapOf(
                    "state" to "running",
                    "id" to id,
                    "received" to received,
                    "total" to total,
                    "paused" to true,
                    "reason" to reason,
                    "url" to url,
                    "sha256" to sha256,
                    "version" to version,
                    "path" to resolvedPath,
                )
                DownloadManager.STATUS_SUCCESSFUL -> {
                    val file = resolvedPath?.let(::File)
                    if (file == null || !file.isFile || isSymlink(file)) {
                        mapOf("state" to "failed", "reason" to reason, "url" to url, "sha256" to sha256, "version" to version)
                    } else {
                        mapOf(
                            "state" to "successful",
                            "id" to id,
                            "received" to file.length(),
                            "total" to file.length(),
                            "paused" to false,
                            "url" to url,
                            "sha256" to sha256,
                            "version" to version,
                            "path" to file.absolutePath,
                        )
                    }
                }
                DownloadManager.STATUS_FAILED -> mapOf(
                    "state" to "failed",
                    "id" to id,
                    "received" to received,
                    "total" to total,
                    "reason" to reason,
                    "url" to url,
                    "sha256" to sha256,
                    "version" to version,
                )
                else -> mapOf("state" to "none")
            }
        }
        return mapOf("state" to "none")
    }

    private fun isSymlink(file: File): Boolean = runCatching {
        if (Build.VERSION.SDK_INT >= 26) {
            Files.isSymbolicLink(file.toPath())
        } else {
            val parent = file.parentFile?.canonicalFile ?: return true
            val entry = File(parent, file.name)
            val real = entry.canonicalFile
            real.parentFile != parent || real.name != file.name
        }
    }.getOrDefault(true)

    private fun resolveInsideUpdates(context: Context, candidate: String?): String? {
        if (candidate.isNullOrEmpty()) return null
        val root = context.getExternalFilesDir(null) ?: return null
        val allowedDir = runCatching { File(root, "updates").canonicalFile }.getOrNull() ?: return null
        val file = runCatching { File(candidate).canonicalFile }.getOrNull() ?: return null
        return if (file.parentFile == allowedDir && file.name.endsWith(".apk")) file.absolutePath else null
    }
}
