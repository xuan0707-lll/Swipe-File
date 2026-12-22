package com.inspirationinbox.inspiration_next

import java.net.URI

/** Mirror Capture.fromShare in lib/src/capture.dart. Dart revalidates on import. */
internal object ShareLink {
    private val domains = listOf("douyin.com", "iesdouyin.com", "xiaohongshu.com",
        "xhslink.cn", "xhslink.com", "bilibili.com", "b23.tv", "mp.weixin.qq.com")
    private val links = Regex("""(?<![A-Za-z0-9+.-])https?://[^\s<>"'，。；、！？）》】\u300d\u300f“”‘’【（《\u300c\u300e…]+""", RegexOption.IGNORE_CASE)
    private val httpAllowed = Regex("""^http://(xhslink\.(com|cn)|mp\.weixin\.qq\.com)/""", RegexOption.IGNORE_CASE)
    private val wechatShort = Regex("""^/s/[A-Za-z0-9_-]+/?$""")
    private val format = Regex("""^https://[a-z0-9.-]+/[^/\s][^\s]*$""", RegexOption.IGNORE_CASE)

    private fun validWeChat(uri: URI): Boolean {
        val path = uri.rawPath ?: return false
        if (wechatShort.matches(path)) return true
        if (path != "/s" && path != "/s/") return false
        val params = (uri.rawQuery ?: "").split('&').mapNotNull { part ->
            val idx = part.indexOf('=')
            if (idx <= 0 || idx == part.lastIndex) null else part.substring(0, idx)
        }.toSet()
        return params.containsAll(listOf("__biz", "mid", "sn"))
    }

    fun from(text: String): String? {
        if (text.length > 32768 || text.toByteArray().size > 32768) return null
        for (match in links.findAll(text)) {
            val raw = match.value.trimEnd { it in ".,;:!?)]}" }
            val value = if (httpAllowed.containsMatchIn(raw)) "https" + raw.substring(4) else raw
            if (value.toByteArray().size > 4096 || !format.matches(value)) continue
            val uri = runCatching { URI(value) }.getOrNull() ?: continue
            val host = uri.host?.lowercase() ?: continue
            if (!domains.any { host == it || host.endsWith(".$it") }) continue
            if ((host == "mp.weixin.qq.com" || host.endsWith(".mp.weixin.qq.com")) && !validWeChat(uri)) continue
            return value
        }
        return null
    }
}
