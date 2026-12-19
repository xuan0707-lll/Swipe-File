package com.inspirationinbox.inspiration_next

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import android.widget.Toast
import java.util.concurrent.Executors

/**
 * Transparent, UI-less trampoline launched by the tile. Android only grants
 * clipboard access to the focused app, so read exactly once on first focus.
 *
 * The activity stays (invisible and untouchable) until the status is known:
 * Android 13+ suppresses toasts from background apps without notification
 * permission, so the Toast must be shown while this activity is in front.
 */
class CollectActivity : Activity() {
    private var pending = true

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        pending = state == null
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || !pending) return
        pending = false
        // Share sheet (alias .ShareCapture): only the shared text, never the clipboard.
        // Tile and launcher shortcut: the clipboard.
        val text = if (intent?.action == Intent.ACTION_SEND) {
            runCatching { intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString() }.getOrNull()
        } else runCatching {
            val clip = getSystemService(ClipboardManager::class.java)?.primaryClip
            if (clip == null || clip.itemCount == 0) null
            else clip.getItemAt(0).coerceToText(this)?.toString()
        }.getOrNull()
        // Fully transparent + untouchable: taps reach the app underneath
        // (Android 12+ lets touches pass only through alpha-0 windows).
        // A zero-alpha window never gains focus, so apply it only after reading.
        window.attributes = window.attributes.apply { alpha = 0f }
        window.addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
        Capture.run(applicationContext, text) { message ->
            val toast = Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT)
            // Android 13+ suppresses toasts enqueued from the background without
            // notification permission, and the system's own "pasted from your
            // clipboard" toast can be queued ahead of ours. Stay (invisible,
            // untouchable) until ours is on screen, at most 4 s.
            if (Build.VERSION.SDK_INT >= 30) {
                toast.addCallback(object : Toast.Callback() {
                    override fun onToastShown() = close()
                })
                window.decorView.postDelayed(::close, 4_000)
            } else {
                window.decorView.post(::close)
            }
            toast.show()
        }
    }

    private fun close() {
        if (isFinishing) return
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}

/** Never holds on to the clipboard text after extracting the link. */
internal object Capture {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun run(context: Context, text: String?, done: (String) -> Unit) {
        worker.execute {
            val support = context.filesDir
            val message = OneTap.capture(text, support,
                send = { credential, saved -> PendingSync.send(credential, saved, support) }) {
                DeviceCredential(context.noBackupFilesDir).read()
            }
            main.post {
                CaptureSound.playFor(context, message)
                done(message)
            }
        }
    }
}

/** The capture earcon. Silent unless the ringer is NORMAL; the app can turn it off. */
internal object CaptureSound {
    private const val prefs = "capture"
    private const val key = "captureSoundEnabled"

    fun enabled(context: Context) =
        context.getSharedPreferences(prefs, Context.MODE_PRIVATE).getBoolean(key, true)

    fun setEnabled(context: Context, on: Boolean) {
        context.getSharedPreferences(prefs, Context.MODE_PRIVATE).edit().putBoolean(key, on).apply()
    }

    fun playFor(context: Context, message: String) {
        val audio = context.getSystemService(AudioManager::class.java) ?: return
        val normal = audio.ringerMode == AudioManager.RINGER_MODE_NORMAL
        if (!CaptureEarcon.plays(message, enabled(context), normal)) return
        runCatching {
            val attributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            MediaPlayer.create(context, R.raw.capture, attributes, audio.generateAudioSessionId())?.apply {
                setOnCompletionListener { it.release() }
                setOnErrorListener { player, _, _ -> player.release(); true }
                start()
            }
        }
    }
}
