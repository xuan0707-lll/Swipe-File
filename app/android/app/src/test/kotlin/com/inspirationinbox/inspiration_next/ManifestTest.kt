package com.inspirationinbox.inspiration_next

import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.File
import java.util.zip.InflaterInputStream
import javax.xml.parsers.DocumentBuilderFactory
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element

/**
 * What a person sees outside the Flutter screens: the quick-settings tile, the
 * launcher shortcut, the share-sheet entry and the launcher icon. Names and the
 * description match the iOS action (app/ios/Runner/SyncPendingIntent.swift).
 * Gradle runs tests from app/android/app.
 */
class ManifestTest {
    private val android = "http://schemas.android.com/apk/res/android"
    private val main = File("src/main")
    private val title = "灵感库"
    private val description = "保存复制的作品链接，并发送到已配对的电脑"

    private fun xml(file: File): Element = DocumentBuilderFactory.newInstance()
        .apply { isNamespaceAware = true }.newDocumentBuilder().parse(file).documentElement

    private fun Element.children(tag: String): List<Element> {
        val nodes = getElementsByTagName(tag)
        return (0 until nodes.length).map { nodes.item(it) as Element }
    }

    private fun Element.attr(name: String): String = getAttributeNS(android, name)

    /** Resolves @string/… from res/values/strings.xml; literals pass through. */
    private fun text(value: String): String {
        if (!value.startsWith("@string/")) return value
        val name = value.removePrefix("@string/")
        return xml(File(main, "res/values/strings.xml")).children("string")
            .single { it.getAttribute("name") == name }.textContent
    }

    private val manifest by lazy { xml(File(main, "AndroidManifest.xml")) }
    private val appIcon by lazy { manifest.children("application").single().attr("icon") }

    private fun component(tag: String, name: String) =
        manifest.children(tag).single { it.attr("name") == name || it.attr("name") == ".$name" }

    @Test fun tileIsNamedLikeTheIosActionAndDescribesIt() {
        val tile = component("service", "CollectTile")
        assertEquals(title, text(tile.attr("label")))
        assertEquals(description, text(tile.attr("description")))
    }

    @Test fun tileAndThemedIconUseOnlyTheSameSevenTransparentBackgroundStrokes() {
        assertEquals("@drawable/ic_collect", component("service", "CollectTile").attr("icon"))
        val adaptive = xml(File(main, "res/mipmap-anydpi-v26/ic_launcher.xml"))
        assertEquals("@drawable/ic_collect_monochrome", adaptive.children("monochrome").single().attr("drawable"))
        fun strokes(name: String): List<String> {
            val icon = xml(File(main, "res/drawable/$name.xml"))
            assertEquals("vector", icon.tagName)
            val paths = icon.children("path")
            assertEquals(7, paths.size)
            assertTrue(paths.all { it.attr("fillColor") == "#FFFFFFFF" })
            return paths.map { it.attr("pathData") }
        }
        assertEquals(strokes("ic_collect"), strokes("ic_collect_monochrome"))
    }

    @Test fun launcherShortcutCapturesTheClipboardUnderTheSameName() {
        val launcher = component("activity", "MainActivity")
        val meta = launcher.children("meta-data").single { it.attr("name") == "android.app.shortcuts" }
        val shortcuts = xml(File(main, "res/xml/" + meta.attr("resource").removePrefix("@xml/") + ".xml"))
        val shortcut = shortcuts.children("shortcut").single()
        assertEquals(title, text(shortcut.attr("shortcutShortLabel")))
        assertEquals(title, text(shortcut.attr("shortcutLongLabel")))
        assertEquals(appIcon, shortcut.attr("icon"))
        val intent = shortcut.children("intent").single()
        assertEquals("com.inspirationinbox.inspiration_next", intent.attr("targetPackage"))
        assertEquals("com.inspirationinbox.inspiration_next.CollectActivity", intent.attr("targetClass"))
    }

    @Test fun shareSheetOffersTheSameCaptureForSharedText() {
        val entries = (manifest.children("activity") + manifest.children("activity-alias")).filter { entry ->
            entry.children("intent-filter").any { filter ->
                filter.children("action").any { it.attr("name") == "android.intent.action.SEND" } &&
                    filter.children("data").any { it.attr("mimeType") == "text/plain" }
            }
        }
        val share = entries.single()
        assertEquals(appIcon, share.attr("icon"))
        assertEquals(title, text(share.attr("label")))
        assertEquals(".CollectActivity", share.attr("targetActivity"))
        assertEquals("true", share.attr("exported"))
    }

    @Test fun nativeTextUsesNoCornerBrackets() {
        // Corner brackets as escapes, so app/test/no_corner_brackets_test.dart does not flag this file.
        val corner = Regex("[\u300c\u300d\u300e\u300f]")
        val files = main.walkTopDown().filter { it.isFile && it.extension in setOf("kt", "xml") }.toList()
        assertTrue(files.size > 10)
        for (file in files) {
            assertTrue("${file.path} uses corner brackets", !corner.containsMatchIn(file.readText()))
        }
    }

    @Test fun launcherIconIsTheRedArtworkOnTheAdaptiveCanvas() {
        assertEquals("@mipmap/ic_launcher", appIcon)
        val adaptive = xml(File(main, "res/mipmap-anydpi-v26/ic_launcher.xml"))
        assertEquals("@color/ic_launcher_background", adaptive.children("background").single().attr("drawable"))
        assertEquals("@mipmap/ic_launcher_foreground", adaptive.children("foreground").single().attr("drawable"))
        val background = xml(File(main, "res/values/ic_launcher_background.xml")).children("color")
            .single { it.getAttribute("name") == "ic_launcher_background" }.textContent
        assertEquals("#FBFBFA", background)

        // The first red bar sits at (290, 510) of 1024 in the artwork; tool/android/icons.py
        // centres the artwork on a 1413 px canvas for the adaptive foreground.
        fun checkArtwork(file: File, canvas: Int = 1024, inset: Int = 0) {
            val image = Rgba.read(file)
            fun sample(x: Int, y: Int) = image.pixel((x + inset) * image.width / canvas, (y + inset) * image.height / canvas)
            val (r, g, b) = sample(290, 510)
            assertTrue("${file.path} red waveform", r > 200 && r - b > 120 && r - g > 100)
            assertTrue("${file.path} ink", sample(638, 510).toList().all { it < 70 })
            assertTrue("${file.path} white background", sample(511, 148).toList().all { it > 240 })
        }
        checkArtwork(File("../../assets/icon.png"))
        for (density in listOf("mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi")) {
            val folder = File(main, "res/mipmap-$density")
            checkArtwork(File(folder, "ic_launcher.png"))
            checkArtwork(File(folder, "ic_launcher_foreground.png"), canvas = 1413, inset = 194)
        }
    }
}

/** 8-bit RGBA, non-interlaced PNG (what tool/android/icons.py writes). android.jar has no ImageIO. */
private class Rgba(val width: Int, val height: Int, private val rows: Array<ByteArray>) {
    fun pixel(x: Int, y: Int): Triple<Int, Int, Int> =
        Triple(rows[y][4 * x].toInt() and 255, rows[y][4 * x + 1].toInt() and 255, rows[y][4 * x + 2].toInt() and 255)

    companion object {
        fun read(file: File): Rgba {
            val input = DataInputStream(file.inputStream().buffered())
            input.skipBytes(8)
            var width = 0
            var height = 0
            val data = ByteArrayOutputStream()
            input.use {
                while (true) {
                    val length = it.readInt()
                    val type = String(ByteArray(4).also { t -> it.readFully(t) }, Charsets.US_ASCII)
                    val body = ByteArray(length).also { b -> it.readFully(b) }
                    it.readInt()
                    when (type) {
                        "IHDR" -> {
                            val header = DataInputStream(body.inputStream())
                            width = header.readInt()
                            height = header.readInt()
                            check(header.readByte().toInt() == 8 && header.readByte().toInt() == 6) { "not RGBA8" }
                            header.skipBytes(2)
                            check(header.readByte().toInt() == 0) { "interlaced" }
                        }
                        "IDAT" -> data.write(body)
                        "IEND" -> break
                    }
                }
            }
            val raw = InflaterInputStream(data.toByteArray().inputStream()).readBytes()
            val stride = 4 * width
            val rows = Array(height) { ByteArray(stride) }
            for (y in 0 until height) {
                val filter = raw[y * (stride + 1)].toInt()
                val row = rows[y]
                val above = if (y > 0) rows[y - 1] else ByteArray(stride)
                for (i in 0 until stride) {
                    val value = raw[y * (stride + 1) + 1 + i].toInt() and 255
                    val a = if (i >= 4) row[i - 4].toInt() and 255 else 0
                    val b = above[i].toInt() and 255
                    val c = if (i >= 4) above[i - 4].toInt() and 255 else 0
                    val predictor = when (filter) {
                        0 -> 0
                        1 -> a
                        2 -> b
                        3 -> (a + b) / 2
                        4 -> {
                            val p = a + b - c
                            val pa = abs(p - a)
                            val pb = abs(p - b)
                            val pc = abs(p - c)
                            if (pa <= pb && pa <= pc) a else if (pb <= pc) b else c
                        }
                        else -> error("filter $filter")
                    }
                    row[i] = (value + predictor).toByte()
                }
            }
            return Rgba(width, height, rows)
        }
    }
}
