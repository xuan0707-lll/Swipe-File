package com.inspirationinbox.inspiration_next

import java.io.File
import java.nio.file.Files
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Mirrors app/ios/RunnerTests.swift. Each test uses a new private directory. */
class OneTapTest {
    private val support: File = Files.createTempDirectory("onetap").toFile()

    @After fun cleanUp() { support.deleteRecursively() }

    private fun saved() = File(support, "Inbox").listFiles { f -> f.name.endsWith(".json") }.orEmpty().toList()

    @Test fun unpairedSaveKeepsOnlyTheSupportedLinkInTheIosEnvelope() {
        val status = OneTap.capture("无关的正文 http://xhslink.com/a/Example 复制后打开", support) {
            assertEquals("the entry is written before reading the credential", 1, saved().size)
            null
        }
        assertEquals("已保存，请先扫码配对", status)
        val file = saved().single()
        val raw = file.readText()
        assertFalse(raw.contains("无关的正文"))
        assertTrue("keys are sorted like Capture.encoded()", raw.startsWith("{\"createdAt\":"))
        assertTrue("slashes are not escaped", raw.contains("\"url\":\"https://xhslink.com/a/Example\""))
        val entry = JSONObject(raw)
        assertEquals(setOf("createdAt", "id", "note", "url", "version"), entry.keys().asSequence().toSet())
        assertEquals(1, entry.getInt("version"))
        assertEquals("https://xhslink.com/a/Example", entry.getString("url"))
        assertEquals("", entry.getString("note"))
        assertEquals(file.name, entry.getString("id") + ".json")
        assertTrue(Regex("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
            .matches(entry.getString("id")))
        assertTrue(Regex("""^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$""").matches(entry.getString("createdAt")))
        assertFalse(File(support, "InboxReceipts").exists())
    }

    /** Same text as SaveAndSendInspirationIntent.save and CaptureError on iOS, without the full stop. */
    @Test fun clipboardWithoutAWorkLinkSavesNothingAndNeverReadsTheCredential() {
        val cases = listOf(
            null to "剪贴板里没有文字，请先复制作品链接",
            "" to "剪贴板里没有文字，请先复制作品链接",
            "   \n" to "剪贴板里没有文字，请先复制作品链接",
            "https://b23.tv.example.com/invalid" to "请复制抖音、B 站或小红书的 HTTPS 分享链接",
            "今天天气不错" to "请复制抖音、B 站或小红书的 HTTPS 分享链接",
            "https://b23.tv/Example " + "长".repeat(11_000) to "分享内容太长，请只复制链接",
        )
        for ((text, expected) in cases) {
            val status = OneTap.capture(text, support) { fail("must not read credentials"); null }
            assertEquals(expected, status)
            assertFalse(expected, CaptureEarcon.plays(status, enabled = true, ringerNormal = true))
        }
        assertTrue(support.list()!!.isEmpty())
    }

    @Test fun everyStatusTheTileCanShowIsInTheSharedSoundTable() {
        val known = earconCases("plays") + earconCases("silent")
        val statuses = listOf(null, "今天天气不错", "https://b23.tv/Example " + "长".repeat(11_000))
            .map { OneTap.capture(it, support) { null } } +
            OneTap.capture("https://b23.tv/Example", support) { null } +
            OneTap.capture("https://b23.tv/Example", support) { throw IllegalStateException("locked") }
        File(support, "Inbox").deleteRecursively()
        File(support, "Inbox").writeText("blocked")
        val failed = OneTap.capture("https://b23.tv/Example", support) { null }
        for (status in statuses + failed) assertTrue(status, status in known)
    }

    @Test fun separateCapturesStayAvailableAfterAKeystoreError() {
        for (link in listOf("https://b23.tv/Example", "https://v.douyin.com/Example/")) {
            val status = OneTap.capture(link, support) { throw IllegalStateException("locked") }
            assertEquals("已保存，请解锁后同步", status)
        }
        assertEquals(2, saved().map { it.name }.toSet().size)
    }

    @Test fun failedSaveNeverStartsDeliveryAndKeepsTheBlockingFile() {
        val blocked = File(support, "Inbox")
        blocked.writeText("existing file")
        val status = OneTap.capture("https://b23.tv/Example", support) { fail("nothing may be sent"); null }
        assertEquals("未能保存到本机，请检查存储空间后重试", status)
        assertArrayEquals("existing file".toByteArray(), blocked.readBytes())
    }

    /** Same table as apple/Tests (design/sounds/earcon-cases.json). Gradle runs tests from app/android/app. */
    private fun earconCases(kind: String): List<String> {
        val table = JSONObject(File("../../../design/sounds/earcon-cases.json").readText())
        val list = table.getJSONArray(kind)
        return (0 until list.length()).map { list.getString(it) }
    }

    @Test fun earconPlaysOnlyForStoredLinksWithSoundOnAndNormalRinger() {
        val plays = earconCases("plays")
        val silent = earconCases("silent")
        assertTrue(plays.isNotEmpty() && silent.isNotEmpty())
        for (message in plays) {
            assertTrue(message, CaptureEarcon.plays(message, enabled = true, ringerNormal = true))
            assertFalse(message, CaptureEarcon.plays(message, enabled = false, ringerNormal = true))
            assertFalse(message, CaptureEarcon.plays(message, enabled = true, ringerNormal = false))
        }
        for (message in silent) {
            assertFalse(message, CaptureEarcon.plays(message, enabled = true, ringerNormal = true))
        }
    }

    @Test fun earconResourceIsTheKenneySourceFile() {
        assertArrayEquals(
            File("../../../design/sounds/kenney-cc0/confirmation_002.wav").readBytes(),
            File("src/main/res/raw/capture.wav").readBytes(),
        )
    }

    @Test fun statusTextHasNoFullStop() {
        val status = OneTap.capture("https://b23.tv/Example", support) { null }
        assertFalse(status.endsWith("。"))
    }
}
