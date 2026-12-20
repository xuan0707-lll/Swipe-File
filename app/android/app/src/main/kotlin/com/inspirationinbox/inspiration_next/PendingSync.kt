package com.inspirationinbox.inspiration_next

import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.Proxy
import java.net.URL
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.Date
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLException
import javax.net.ssl.X509TrustManager
import org.json.JSONObject

/**
 * Kotlin port of app/ios/Runner/PendingSync.swift (single-entry `run(only:)` path)
 * plus the status mapping of SaveAndSendInspirationIntent.captureAndSend.
 *
 * The saved file is never deleted: the app still imports it on the next resume
 * and re-submits the same ID, which the computer treats as the same job.
 */
internal object PendingSync {
    /** Whole submit, including connect and TLS handshake. */
    private const val deadlineMs = 7_000L
    private const val stepMs = 3_000
    private const val maxReply = 8192

    private enum class Failure { InvalidDevice, Rejected, Unconfirmed, Offline, ChangedIdentity, LocalStorage }
    private class Failed(val failure: Failure) : Exception()

    private class Device(val id: String, val key: String, val host: String, val port: Int, val sha256: String)

    /** Same wording as SyncPendingIntent.swift `PendingSync.Reply.message`. */
    fun message(reply: JSONObject): String = when (reply.optString("phase")) {
        "queued" -> if (reply.optString("progress").isNotBlank()) "已入库，正在转写" else "已入库，正在排队"
        "ready" -> "已入库，文案已生成"
        "retry" -> if (reply.optBoolean("exhausted")) "已入库，请查看“待处理”" else "已入库，等待重试"
        else -> throw Failed(Failure.Unconfirmed)
    }

    /**
     * Submit exactly [saved] and return the status to show. [loopback] is for
     * JVM tests only: a phone must never pin a credential to 127.0.0.1.
     */
    fun send(credential: String, saved: File, support: File, loopback: Boolean = false): String = try {
        val device = parse(credential, loopback)
        submitOne(device, saved, support)
    } catch (e: Failed) {
        when (e.failure) {
            Failure.InvalidDevice, Failure.ChangedIdentity, Failure.Rejected -> "已保存，请检查配对"
            Failure.Offline -> "已保存，等待同步"
            Failure.Unconfirmed -> "已保存，电脑没有确认接收"
            Failure.LocalStorage -> "已保存，请检查手机可用空间"
        }
    } catch (_: Exception) {
        "已保存，等待同步"
    }

    // Poll an existing receipt by ID through the same authenticated connection.
    // Only display local strings, never text supplied by another device.
    fun status(credential: String, id: String, loopback: Boolean = false): String? {
        val packet = JSONObject().put("v", 1).put("op", "status").put("id", id)
        val reply = withDeadline(post(parse(credential, loopback), packet.toString().toByteArray()))
        if (reply.optString("id") != id) throw Failed(Failure.Unconfirmed)
        if (reply.optBoolean("discarded")) return null
        return message(reply)
    }

    private fun submitOne(device: Device, saved: File, support: File): String {
        val inbox = File(support, "Inbox")
        if (saved.parentFile?.canonicalFile != inbox.canonicalFile || !saved.name.endsWith(".json") ||
            !saved.isFile || saved.length() > 65536) throw Failed(Failure.Unconfirmed)
        val raw = saved.readBytes()
        val entry = runCatching { JSONObject(String(raw, Charsets.UTF_8)) }.getOrNull()
            ?: throw Failed(Failure.Unconfirmed)
        val id = entry.optString("id")
        if (entry.optInt("version") != 1 || saved.name != "$id.json" ||
            !entry.optString("url").startsWith("https://")) throw Failed(Failure.Unconfirmed)

        val receipts = File(support, "InboxReceipts")
        // As PendingSync.run(only:) on iOS: never follow a symlinked receipt folder.
        // (java.nio.file needs API 26; compare canonical paths like OneTap.save.)
        if (receipts.exists() && receipts.canonicalPath != File(support.canonicalFile, receipts.name).path)
            throw Failed(Failure.LocalStorage)
        val receipt = File(receipts, "$id.ack")
        val marker = "${device.id}.${device.sha256}.${hex(sha256(raw))}".toByteArray()
        if (receipt.isFile && receipt.readBytes().contentEquals(marker)) return "已入库"

        val packet = JSONObject().put("v", 1).put("op", "submit").put("entry", entry)
        val reply = withDeadline(post(device, packet.toString().toByteArray()))
        if (reply.optString("id") != id) throw Failed(Failure.Unconfirmed)
        val status = message(reply)
        // The computer has already committed this ID. A lost receipt only
        // causes a safe re-submit of the same ID later.
        runCatching {
            check(receipts.isDirectory || receipts.mkdirs())
            val staging = File(receipts, ".$id.tmp")
            staging.writeBytes(marker)
            check(staging.renameTo(receipt))
        }
        return status
    }

    private val pool = Executors.newCachedThreadPool { r -> Thread(r, "inspiration-send").apply { isDaemon = true } }

    private fun <T> withDeadline(work: (MutableList<HttpURLConnection>) -> T): T {
        val open = java.util.Collections.synchronizedList(mutableListOf<HttpURLConnection>())
        val task = pool.submit<T> { work(open) }
        try {
            return task.get(deadlineMs, TimeUnit.MILLISECONDS)
        } catch (_: TimeoutException) {
            synchronized(open) { open.forEach { runCatching { it.disconnect() } } }
            task.cancel(true)
            throw Failed(Failure.Offline)
        } catch (e: java.util.concurrent.ExecutionException) {
            throw e.cause ?: e
        }
    }

    private fun post(device: Device, body: ByteArray): (MutableList<HttpURLConnection>) -> JSONObject = { open ->
        val host = if (':' in device.host) "[${device.host}]" else device.host
        val connection = URL("https", host, device.port, "/sync").openConnection(Proxy.NO_PROXY) as HttpsURLConnection
        open += connection
        try {
            val pinned = PinnedPeer(device.sha256)
            connection.sslSocketFactory = SSLContext.getInstance("TLS")
                .apply { init(null, arrayOf(pinned), null) }.socketFactory
            // The pin replaces name checks: the certificate names the desktop, not its LAN IP.
            connection.hostnameVerifier = javax.net.ssl.HostnameVerifier { _, _ -> pinned.verified }
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = stepMs
            connection.readTimeout = stepMs
            connection.requestMethod = "POST"
            connection.doOutput = true
            connection.setFixedLengthStreamingMode(body.size)
            connection.setRequestProperty("Content-Type", "application/json")
            connection.setRequestProperty("Authorization", "Bearer ${device.id}.${device.key}")
            connection.setRequestProperty("Connection", "close")
            try {
                connection.connect()
            } catch (e: SSLException) {
                throw if (certFailure(e, pinned.verified)) Failed(Failure.ChangedIdentity) else Failed(Failure.Offline)
            }
            if (!pinned.verified) throw Failed(Failure.ChangedIdentity)
            connection.outputStream.use { it.write(body) }
            val code = connection.responseCode
            if (code == 401 || code == 403) throw Failed(Failure.Rejected)
            if (code != 200) throw Failed(Failure.Unconfirmed)
            val bytes = connection.inputStream.use { input ->
                val buffer = java.io.ByteArrayOutputStream()
                val chunk = ByteArray(1024)
                while (true) {
                    val n = input.read(chunk)
                    if (n < 0) break
                    buffer.write(chunk, 0, n)
                    if (buffer.size() > maxReply) throw Failed(Failure.Unconfirmed)
                }
                buffer.toByteArray()
            }
            runCatching { JSONObject(String(bytes, Charsets.UTF_8)) }.getOrNull()
                ?: throw Failed(Failure.Unconfirmed)
        } catch (e: Failed) {
            throw e
        } catch (e: SSLException) {
            throw if (certFailure(e, pinned.verified)) Failed(Failure.ChangedIdentity) else Failed(Failure.Offline)
        } catch (e: IOException) {
            throw Failed(Failure.Offline)
        } finally {
            connection.disconnect()
        }
    }

    private fun certFailure(error: Throwable, verified: Boolean): Boolean {
        if (verified) return false
        var cause: Throwable? = error
        while (cause != null) {
            if (cause is CertificateException) return true
            cause = cause.cause
        }
        return false
    }

    /**
     * Trusts exactly the leaf certificate recorded at pairing time (self-signed,
     * so the platform trust store cannot help). Never updates the pin.
     */
    @android.annotation.SuppressLint("CustomX509TrustManager")
    private class PinnedPeer(private val sha256: String) : X509TrustManager {
        @Volatile var verified = false
            private set

        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
            val leaf = chain?.firstOrNull() ?: throw CertificateException("no certificate")
            if (!MessageDigest.isEqual(hex(sha256(leaf.encoded)).toByteArray(), sha256.toByteArray())) {
                throw CertificateException("pin mismatch")
            }
            leaf.checkValidity(Date())
            verified = true
        }

        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) =
            throw CertificateException("client certificates are not accepted")

        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    private fun parse(credential: String, loopback: Boolean): Device {
        if (credential.toByteArray().size > 4096) throw Failed(Failure.InvalidDevice)
        val json = runCatching { JSONObject(credential) }.getOrNull() ?: throw Failed(Failure.InvalidDevice)
        val port = json.opt("port")
        val device = Device(json.optString("id"), json.optString("key"), json.optString("host"),
            (port as? Int) ?: -1, json.optString("sha256"))
        if (json.opt("v") != 1 || device.port !in 1..65535 || !hex(device.id, 32) ||
            !hex(device.key, 64) || !hex(device.sha256, 64) || !isPrivate(device.host, loopback)) {
            throw Failed(Failure.InvalidDevice)
        }
        return device
    }

    private fun hex(value: String, count: Int) =
        value.length == count && value.all { it in '0'..'9' || it in 'a'..'f' }

    /** Same ranges as PendingSync.Device.isPrivate on iOS. Literal addresses only, no DNS. */
    private fun isPrivate(host: String, loopback: Boolean): Boolean {
        val v4 = Regex("""^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$""").matchEntire(host)
        if (v4 != null) {
            val b = v4.groupValues.drop(1).map { it.toInt() }
            if (b.any { it > 255 }) return false
            if (loopback && host == "127.0.0.1") return true
            return b[0] == 10 || (b[0] == 172 && b[1] in 16..31) || (b[0] == 192 && b[1] == 168)
        }
        if (':' !in host || !host.all { it.isLetterOrDigit() || it == ':' } ) return false
        val raw = runCatching { InetAddress.getByName(host).address }.getOrNull() ?: return false
        return raw.size == 16 && (raw[0].toInt() and 0xfe) == 0xfc
    }

    private fun sha256(data: ByteArray) = MessageDigest.getInstance("SHA-256").digest(data)
    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }
}
