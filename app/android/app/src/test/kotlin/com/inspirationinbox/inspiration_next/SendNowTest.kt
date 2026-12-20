package com.inspirationinbox.inspiration_next

import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.net.InetAddress
import java.net.ServerSocket
import kotlin.concurrent.thread
import java.nio.file.Files
import java.security.KeyStore
import java.security.MessageDigest
import java.util.concurrent.CopyOnWriteArrayList
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import org.json.JSONObject
import org.junit.After
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.BeforeClass
import org.junit.Test

/**
 * One tap → saved file → pinned HTTPS submit, against a real local TLS server.
 * Status strings are copied from app/ios/RunnerTests and SyncPendingIntent.swift.
 */
class SendNowTest {
    private val support: File = Files.createTempDirectory("sendnow").toFile()
    private val requests = CopyOnWriteArrayList<Pair<String?, JSONObject>>()
    private var status = 200
    private var reply: (JSONObject) -> String = { entry -> """{"id":"${entry.getString("id")}","phase":"queued"}""" }
    /** Minimal HTTP/1.1 over TLS: one request per connection, like the desktop receiver. */
    private val server = tls.serverSocketFactory.createServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
        .apply { soTimeout = 0 }
    private val serving = thread(isDaemon = true) {
        while (!server.isClosed) {
            val socket = runCatching { server.accept() }.getOrNull() ?: break
            runCatching {
                socket.use {
                    val input = BufferedInputStream(it.getInputStream())
                    val headers = mutableMapOf<String, String>()
                    val path = readLine(input).split(" ")[1]
                    while (true) {
                        val line = readLine(input)
                        if (line.isEmpty()) break
                        val (name, value) = line.split(":", limit = 2)
                        headers[name.trim().lowercase()] = value.trim()
                    }
                    val body = ByteArray(headers.getValue("content-length").toInt())
                    var read = 0
                    while (read < body.size) read += input.read(body, read, body.size - read)
                    check(path == "/sync" && headers["content-type"] == "application/json")
                    val json = JSONObject(String(body, Charsets.UTF_8))
                    requests += headers["authorization"] to json
                    val bytes = reply(json.optJSONObject("entry") ?: json).toByteArray()
                    it.getOutputStream().apply {
                        write(("HTTP/1.1 $status X\r\nContent-Type: application/json\r\n" +
                            "Content-Length: ${bytes.size}\r\nConnection: close\r\n\r\n").toByteArray())
                        write(bytes)
                        flush()
                    }
                }
            }
        }
    }

    private fun readLine(input: BufferedInputStream): String {
        val out = StringBuilder()
        while (true) {
            val c = input.read()
            if (c == -1 || c == '\n'.code) return out.toString().trimEnd('\r')
            out.append(c.toChar())
        }
    }

    @After fun cleanUp() {
        server.close()
        serving.join(1000)
        support.deleteRecursively()
    }

    private val id = "0123456789abcdef0123456789abcdef"
    private val key = "ab".repeat(32)

    private fun credential(sha256: String = pin, port: Int = server.localPort, host: String = "127.0.0.1") =
        """{"v":1,"host":"$host","port":$port,"sha256":"$sha256","id":"$id","key":"$key"}"""

    private fun tap(text: String = "复制打开 https://b23.tv/Example 看看", credential: String = credential()) =
        OneTap.capture(text, support, send = { c, saved -> PendingSync.send(c, saved, support, loopback = true) }) {
            credential
        }

    private fun inbox() = File(support, "Inbox").listFiles { f -> f.name.endsWith(".json") }.orEmpty().toList()

    @Test fun receiverStatesMapToTheSameTextAsIos() {
        fun feedback(state: String) = PendingSync.message(JSONObject("""{"id":"job",$state}"""))
        assertEquals("已入库，正在排队", feedback(""""phase":"queued""""))
        assertEquals("已入库，正在排队", feedback(""""phase":"queued","progress":" """"))
        assertEquals("已入库，正在转写", feedback(""""phase":"queued","progress":"正在读取作品信息""""))
        assertEquals("已入库，文案已生成", feedback(""""phase":"ready""""))
        assertEquals("已入库，等待重试", feedback(""""phase":"retry""""))
        assertEquals("已入库，请查看“待处理”", feedback(""""phase":"retry","exhausted":true"""))
    }

    @Test fun pairedAndOnlineSubmitsTheSavedEntryAndShowsTheReceiverState() {
        reply = { e -> """{"id":"${e.getString("id")}","phase":"queued","progress":"正在读取作品信息"}""" }
        assertEquals("已入库，正在转写", tap())
        val (auth, body) = requests.single()
        assertEquals("Bearer $id.$key", auth)
        assertEquals(1, body.getInt("v"))
        assertEquals("submit", body.getString("op"))
        val saved = inbox().single()
        val entry = body.getJSONObject("entry")
        assertEquals(JSONObject(saved.readText()).toString(), entry.toString())
        assertEquals("https://b23.tv/Example", entry.getString("url"))
        // A receipt lets later batch runs skip this entry; the file itself stays for the app to import.
        assertTrue(File(support, "InboxReceipts/${entry.getString("id")}.ack").isFile)
        assertTrue(saved.isFile)
    }

    @Test fun statusUsesOnlyTheReceiptAndNeverSubmitsAnotherLink() {
        reply = { """{"id":"job","phase":"ready"}""" }
        assertEquals("已入库，文案已生成", PendingSync.status(credential(), "job", true))
        val (auth, body) = requests.single()
        assertEquals("Bearer $id.$key", auth)
        assertEquals("status", body.getString("op"))
        assertEquals("job", body.getString("id"))
        assertEquals(3, body.length())
        assertTrue(inbox().isEmpty())
    }

    @Test fun queuedWithoutProgressIsQueued() {
        assertEquals("已入库，正在排队", tap())
    }

    @Test fun offlineKeepsTheEntryWithinEightSeconds() {
        val closed = ServerSocket(0).use { it.localPort }
        val started = System.nanoTime()
        assertEquals("已保存，等待同步", tap(credential = credential(port = closed)))
        assertTrue((System.nanoTime() - started) / 1_000_000 < 8_000)
        assertEquals(1, inbox().size)
        assertFalse(File(support, "InboxReceipts").list().orEmpty().any())
    }

    @Test fun silentComputerTimesOutWithinEightSeconds() {
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { silent ->
            val started = System.nanoTime()
            assertEquals("已保存，等待同步", tap(credential = credential(port = silent.localPort)))
            assertTrue((System.nanoTime() - started) / 1_000_000 <= 8_500)
        }
        assertEquals(1, inbox().size)
    }

    @Test fun wrongCertificateFingerprintIsRefusedBeforeSendingTheCredential() {
        assertEquals("已保存，请检查配对", tap(credential = credential(sha256 = "0".repeat(64))))
        assertTrue("the bearer token never reaches an impostor", requests.isEmpty())
        assertEquals(1, inbox().size)
    }

    @Test fun revokedPairingAsksToCheckThePairing() {
        status = 401
        reply = { """{"error":401}""" }
        assertEquals("已保存，请检查配对", tap())
    }

    @Test fun replyForAnotherEntryIsNotAConfirmation() {
        reply = { """{"id":"someone-else","phase":"queued"}""" }
        assertEquals("已保存，电脑没有确认接收", tap())
        assertFalse(File(support, "InboxReceipts").list().orEmpty().any())
    }

    @Test fun invalidOrPublicCredentialIsAPairingProblem() {
        assertEquals("已保存，请检查配对", tap(credential = "{}"))
        assertEquals("已保存，请检查配对", tap(credential = credential(host = "8.8.8.8")))
        assertTrue(requests.isEmpty())
    }

    @Test fun phonesNeverTalkToLoopbackOutsideTests() {
        val status = OneTap.capture("https://b23.tv/Example", support,
            send = { c, saved -> PendingSync.send(c, saved, support) }) { credential() }
        assertEquals("已保存，请检查配对", status)
        assertTrue(requests.isEmpty())
    }

    /** iOS PendingSync.run(only:) refuses a symlinked receipt folder before sending (Failure.localStorage). */
    @Test fun symlinkedReceiptFolderAsksToCheckPhoneStorageWithoutSending() {
        val elsewhere = Files.createTempDirectory("receipts").toFile()
        try {
            Files.createSymbolicLink(File(support, "InboxReceipts").toPath(), elsewhere.toPath())
            assertEquals("已保存，请检查手机可用空间", tap())
            assertTrue(requests.isEmpty())
            assertEquals(1, inbox().size)
            assertTrue(elsewhere.list().orEmpty().isEmpty())
        } finally {
            elsewhere.deleteRecursively()
        }
    }

    @Test fun alreadyAcknowledgedEntryIsNotSentTwice() {
        assertEquals("已入库，正在排队", tap())
        val saved = inbox().single()
        assertEquals("已入库", PendingSync.send(credential(), saved, support, loopback = true))
        assertEquals(1, requests.size)
    }

    companion object {
        private lateinit var tls: SSLContext
        private lateinit var pin: String
        private lateinit var dir: File

        @BeforeClass @JvmStatic fun certificate() {
            dir = Files.createTempDirectory("tls").toFile()
            val store = File(dir, "server.p12")
            val keytool = File(System.getProperty("java.home"), "bin/keytool").path
            val process = ProcessBuilder(keytool, "-genkeypair", "-alias", "inbox", "-keyalg", "EC",
                "-groupname", "secp256r1", "-validity", "2", "-dname", "CN=InspirationInbox",
                "-keystore", store.path, "-storetype", "PKCS12", "-storepass", "testpass", "-keypass", "testpass")
                .redirectErrorStream(true).start()
            process.inputStream.readBytes()
            check(process.waitFor() == 0)
            val keys = KeyStore.getInstance("PKCS12").apply {
                FileInputStream(store).use { load(it, "testpass".toCharArray()) }
            }
            val der = keys.getCertificate("inbox").encoded
            pin = MessageDigest.getInstance("SHA-256").digest(der).joinToString("") { "%02x".format(it) }
            val factory = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
                .apply { init(keys, "testpass".toCharArray()) }
            tls = SSLContext.getInstance("TLS").apply { init(factory.keyManagers, null, null) }
        }

        @AfterClass @JvmStatic fun removeCertificate() { dir.deleteRecursively() }
    }
}
