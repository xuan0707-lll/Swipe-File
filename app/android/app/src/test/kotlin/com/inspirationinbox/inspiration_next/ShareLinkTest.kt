package com.inspirationinbox.inspiration_next

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ShareLinkTest {
    @Test fun extractsOnlySupportedLinks() {
        assertEquals("https://xhslink.com/a/abc123",
            ShareLink.from("复制 http://xhslink.com/a/abc123。"))
        assertEquals("https://b23.tv/abc?t=1&p=2",
            ShareLink.from("其他 https://example.org/test 【https://b23.tv/abc?t=1&p=2】"))
        assertEquals("https://v.douyin.com/abc/",
            ShareLink.from("https://v.douyin.com/abc/!"))
        assertEquals("https://mp.weixin.qq.com/s/Abc_123",
            ShareLink.from("公众号 http://mp.weixin.qq.com/s/Abc_123。"))
        assertEquals("https://mp.weixin.qq.com/s?__biz=MzA=&mid=1&idx=1&sn=abc",
            ShareLink.from("https://mp.weixin.qq.com/s?__biz=MzA=&mid=1&idx=1&sn=abc"))
    }

    @Test fun rejectsInvalidOrOversizedInput() {
        for (text in listOf("http://b23.tv/abc", "https://b23.tv.example.org/abc",
            "https://b23.tv:443/abc", "https://a@b23.tv/abc", "https://b23.tv//abc",
            "https://b23.tv/", "https://b23.tv/" + "好".repeat(1500),
            "好".repeat(12000) + " https://b23.tv/a",
            "https://mp.weixin.qq.com/s",
            "https://mp.weixin.qq.com/mp/profile_ext?action=home",
            "https://mp.weixin.qq.com.evil.test/s/Abc123")) {
            assertNull(ShareLink.from(text))
        }
    }
}
