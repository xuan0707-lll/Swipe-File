package com.inspirationinbox.inspiration_next

import java.net.URI

/** Mirror Capture.fromShare in lib/src/capture.dart. Dart revalidates on import. */
internal object ShareLink {
    private val domains = listOf("douyin.com", "iesdouyin.com", "xiaohongshu.com",
        "xhslink.cn", "xhslink.com", "bilibili.com", "b23.tv")
    private val links = Regex("""(?<![A-Za-z0-9+.-])https?://[^\s<>"'，。；、！？）》】\u300d\u300f“”‘’【（《\u300c\u300e…]+""", RegexOption.IGNORE_CASE)
    private val httpXhs = Regex("""^http://xhslink\.(com|cn)/""", RegexOption.IGNORE_CASE)
    private val format = Regex("""^https://[a-z0-9.-]+/[^/\s][^\s]*$""", RegexOption.IGNORE_CASE)

    fun from(text: String): String? {
        if (text.length > 32768 || text.toByteArray().size > 32768) return null
        for (match in links.findAll(text)) {
            val raw = match.value.trimEnd { it in ".,;:!?)]}" }
            val value = if (httpXhs.containsMatchIn(raw)) "https" + raw.substring(4) else raw
            if (value.toByteArray().size > 4096 || !format.matches(value)) continue
            val host = runCatching { URI(value).host }.getOrNull()?.lowercase() ?: continue
            if (domains.any { host == it || host.endsWith(".$it") }) return value
        }
        return null
    }
}
