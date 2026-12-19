package com.inspirationinbox.inspiration_next

import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.Executor
import java.util.concurrent.RejectedExecutionException

/**
 * One tap on the tile: save the link, then report a short status (no full stop).
 * Mirrors SaveAndSendInspirationIntent.captureAndSend on iOS. Pure JVM, no Android types.
 */
internal object OneTap {
    // Same text as SaveAndSendInspirationIntent.save / CaptureError on iOS, without the full stop.
    const val noText = "剪贴板里没有文字，请先复制作品链接"
    const val noLink = "请复制抖音、B 站或小红书的 HTTPS 分享链接"
    const val tooLong = "分享内容太长，请只复制链接"
    const val cannotSave = "未能保存到本机，请检查存储空间后重试"

    /**
     * [readCredential] runs only after the entry is safely on disk. [send] submits
     * exactly that saved file and returns the status to show.
     */
    fun capture(
        text: String?,
        support: File,
        send: (credential: String, saved: File) -> String = { _, _ -> "已保存，等待同步" },
        readCredential: () -> String?,
    ): String {
        var result: String? = null
        dispatch(text, support, Executor { it.run() }, send, readCredential) { result = it }
        return checkNotNull(result)
    }

    /** Save in tap order. A slow network request must never block the next write. */
    fun dispatch(
        text: String?,
        support: File,
        delivery: Executor,
        send: (String, File) -> String,
        readCredential: () -> String?,
        done: (String) -> Unit,
    ) {
        if (text.isNullOrBlank()) return done(noText)
        if (text.toByteArray(Charsets.UTF_8).size > 32768) return done(tooLong)
        val url = ShareLink.from(text) ?: return done(noLink)
        val saved = try {
            save(url, File(support, "Inbox"))
        } catch (_: Exception) {
            return done(cannotSave)
        }
        val credential = try {
            readCredential()
        } catch (_: Exception) {
            return done("已保存，请解锁后同步")
        } ?: return done("已保存，请先扫码配对")
        try {
            delivery.execute {
                val message = try {
                    send(credential, saved)
                } catch (_: Exception) {
                    "已保存，等待同步"
                }
                done(message)
            }
        } catch (_: RejectedExecutionException) {
            done("已保存，等待同步")
        }
    }

    /** Same envelope as InspirationCapture.Capture.encoded(): sorted keys, unescaped slashes. */
    fun save(url: String, inbox: File, note: String = ""): File {
        check(inbox.isDirectory || inbox.mkdirs())
        // Refuse a symlinked inbox, as Capture.save does.
        val parent = requireNotNull(inbox.absoluteFile.parentFile).canonicalFile
        check(inbox.canonicalPath == File(parent, inbox.name).path)
        val id = UUID.randomUUID().toString()
        val stamp = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
            .apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date())
        val bytes = ("{\"createdAt\":${quote(stamp)},\"id\":${quote(id)},\"note\":${quote(note)}," +
            "\"url\":${quote(url)},\"version\":1}").toByteArray(Charsets.UTF_8)
        val output = File(inbox, "$id.json")
        val staging = File(inbox, ".$id.tmp")
        try {
            FileOutputStream(staging).use { it.write(bytes); it.fd.sync() }
            check(staging.renameTo(output))
        } finally {
            staging.delete()
        }
        return output
    }

    private fun quote(value: String): String {
        val out = StringBuilder(value.length + 2).append('"')
        for (c in value) {
            when {
                c == '"' -> out.append("\\\"")
                c == '\\' -> out.append("\\\\")
                c == '\n' -> out.append("\\n")
                c == '\r' -> out.append("\\r")
                c == '\t' -> out.append("\\t")
                c < ' ' -> out.append(String.format(Locale.US, "\\u%04x", c.code))
                else -> out.append(c)
            }
        }
        return out.append('"').toString()
    }
}

/** Same rule as apple/Sources/InspirationCapture/CaptureEarcon.swift. */
internal object CaptureEarcon {
    fun plays(message: String, enabled: Boolean, ringerNormal: Boolean): Boolean =
        enabled && ringerNormal && (message.startsWith("已入库") || message.startsWith("已保存"))
}
