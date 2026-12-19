package com.inspirationinbox.inspiration_next

import java.io.File
import java.nio.file.Files
import java.util.concurrent.Executor
import java.util.concurrent.RejectedExecutionException
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class CaptureRequestsTest {
    private val support = Files.createTempDirectory("quick-captures").toFile()
    private val requests = CaptureRequests()
    private val delayed = mutableListOf<Runnable>()
    private val feedback = mutableListOf<String>()

    @After fun cleanup() { support.deleteRecursively() }

    private fun saved() = File(support, "Inbox").listFiles().orEmpty().map {
        JSONObject(it.readText()).getString("url")
    }.sorted()

    private fun submit(ticket: Long, text: String?, network: Executor = Executor { delayed.add(it) }) {
        OneTap.dispatch(text, support, network, { _, file ->
            if (file.readText().contains("first")) "已入库，正在排队" else "已保存，等待同步"
        }, { "test" }) { message ->
            if (requests.current(ticket)) feedback.add(message)
        }
    }

    @Test fun twoTilesSaveBeforeEitherReplyAndOnlyLatestMayCloseTheWindow() {
        val first = requests.begin(shared = false)
        assertNull(requests.takeClipboard(false))
        submit(requests.takeClipboard(true)!!, "https://b23.tv/first")
        assertNull(requests.takeClipboard(true))
        val next = requests.begin(shared = false)
        assertFalse(requests.current(first))
        assertEquals(next, requests.takeClipboard(true))
        submit(next, "https://b23.tv/second")
        assertEquals(listOf("https://b23.tv/first", "https://b23.tv/second"), saved())
        delayed[1].run()
        delayed[0].run()
        assertEquals(listOf("已保存，等待同步"), feedback)
    }

    @Test fun invalidShareCannotBorrowPreviousSuccessOrReadClipboard() {
        submit(requests.begin(shared = true), "https://b23.tv/first")
        submit(requests.begin(shared = true), "无效文字")
        assertNull(requests.takeClipboard(true))
        delayed.single().run()
        assertEquals(listOf(OneTap.noLink), feedback)
        assertEquals(listOf("https://b23.tv/first"), saved())
    }

    @Test fun successiveSharesKeepTheirOwnTextAndOverflowIsOnlyReportedAsSaved() {
        submit(requests.begin(shared = true), "https://b23.tv/first")
        submit(requests.begin(shared = true), "https://b23.tv/next")
        submit(requests.begin(shared = true), "https://b23.tv/third",
            Executor { throw RejectedExecutionException() })
        delayed.forEach { it.run() }
        assertEquals(listOf("https://b23.tv/first", "https://b23.tv/next", "https://b23.tv/third"), saved())
        assertEquals(listOf("已保存，等待同步"), feedback)
    }
}
