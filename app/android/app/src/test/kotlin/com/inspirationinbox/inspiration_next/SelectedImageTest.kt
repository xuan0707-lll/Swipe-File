package com.inspirationinbox.inspiration_next

import java.io.ByteArrayInputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SelectedImageTest {
    @Test fun acceptsShortReadsAndTheExactLimit() {
        val input = ByteArray(8 * 1024 * 1024) { (it % 253).toByte() }
        val source = object : ByteArrayInputStream(input) {
            override fun read(data: ByteArray, off: Int, len: Int): Int =
                super.read(data, off, minOf(len, 1031))
        }
        assertArrayEquals(input, SelectedImage.read(source))
    }

    @Test fun rejectsEmptyAndOversizedStreamsWithoutReadingTheRest() {
        assertNull(SelectedImage.read(ByteArrayInputStream(byteArrayOf())))
        val input = ByteArrayInputStream(ByteArray(8 * 1024 * 1024 + 100))
        assertNull(SelectedImage.read(input))
        assertEquals(99, input.available())
    }
}
