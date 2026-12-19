package com.inspirationinbox.inspiration_next

import java.io.ByteArrayOutputStream
import java.io.InputStream

internal object SelectedImage {
    private const val maxBytes = 8 * 1024 * 1024

    // Providers may omit or misreport their length. Never trust a display name
    // or MIME type: the shared Dart library checks the header and dimensions.
    fun read(input: InputStream): ByteArray? {
        val part = ByteArray(64 * 1024)
        val result = ByteArrayOutputStream(part.size)
        while (true) {
            val remaining = maxBytes - result.size()
            val n = input.read(part, 0, minOf(part.size, remaining + 1))
            if (n == -1) return if (result.size() > 0) result.toByteArray() else null
            if (n <= 0 || n > remaining) return null
            result.write(part, 0, n)
        }
    }
}
