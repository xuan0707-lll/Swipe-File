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
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * Transparent, UI-less trampoline launched by the tile. Android only grants
 * clipboard access to the focused app, so read exactly once on first focus.
 *
 * The activity stays (invisible and untouchable) until the status is known:
 * Android 13+ suppresses toasts from background apps without notification
 * permission, so the Toast must be shown while this activity is in front.
 */
class CollectActivity : Activity() {
    private val requests = CaptureRequests()
    private var status: Toast? = null
    private var resumed = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (state == null || state.getBoolean("awaitingFocus")) begin(intent) else finish()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean("awaitingFocus", requests.awaitingFocus)
        super.onSaveInstanceState(outState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        begin(intent)
    }

    private fun begin(request: Intent) {
        val shared = request.action == Intent.ACTION_SEND
        // Gate every entry point before touching shared text or the clipboard.
        val blocked = CaptureSetup.blockedReason(this)
        val ticket = requests.begin(shared, blocked = blocked != null)
        status?.cancel()
        status = null
        if (blocked != null) {
            hideWindow()
            showStatus(ticket, blocked)
            return
        }
        if (shared) {
            // Never substitute clipboard contents for missing shared text.
            val text = runCatching { request.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString() }.getOrNull()
            submit(ticket, text)
        } else {
            // The previous submission hid this same window. Restore its
            // ability to gain focus before requesting the next clipboard.
            window.clearFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
            window.attributes = window.attributes.apply { alpha = 1f }
            readClipboard(hasWindowFocus())
        }
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        readClipboard(hasWindowFocus())
    }

    override fun onPause() {
        resumed = false
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        readClipboard(hasFocus)
    }

    private fun readClipboard(focused: Boolean) {
        val ticket = requests.takeClipboard(resumed && focused) ?: return
        val text = runCatching {
            val clip = getSystemService(ClipboardManager::class.java)?.primaryClip
            if (clip == null || clip.itemCount == 0) null
            else clip.getItemAt(0).coerceToText(this)?.toString()
        }.getOrNull()
        submit(ticket, text)
    }

    private fun hideWindow() {
        // Fully transparent + untouchable: taps reach the app underneath
        // (Android 12+ lets touches pass only through alpha-0 windows).
        // A zero-alpha window never gains focus, so apply it only after reading.
        window.attributes = window.attributes.apply { alpha = 0f }
        window.addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
    }

    private fun submit(ticket: Long, text: String?) {
        hideWindow()
        Capture.run(applicationContext, text) { message -> showStatus(ticket, message) }
    }

    private fun showStatus(ticket: Long, message: String) {
        if (!active(ticket)) return
        CaptureSound.playFor(applicationContext, message)
        val toast = Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT)
        status = toast
        // Android 13+ suppresses toasts enqueued from the background without
        // notification permission, and the system's own "pasted from your
        // clipboard" toast can be queued ahead of ours. Stay (invisible,
        // untouchable) until ours is on screen, at most 4 s.
        if (Build.VERSION.SDK_INT >= 30) {
            toast.addCallback(object : Toast.Callback() {
                override fun onToastShown() = close(ticket)
            })
            window.decorView.postDelayed({ close(ticket) }, 4_000)
        } else {
            window.decorView.post { close(ticket) }
        }
        toast.show()
    }

    private fun active(ticket: Long) = !isFinishing && !isDestroyed && requests.current(ticket)

    private fun close(ticket: Long) {
        if (!active(ticket)) return
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}

/** Never holds on to the clipboard text after extracting the link. */
internal object Capture {
    private val worker = Executors.newSingleThreadExecutor()
    // Above two concurrent sends, the app will sync the saved file on resume.
    private val delivery = ThreadPoolExecutor(0, 2, 15, TimeUnit.SECONDS, SynchronousQueue())
    private val main = Handler(Looper.getMainLooper())

    fun run(context: Context, text: String?, done: (String) -> Unit) {
        worker.execute {
            val support = context.filesDir
            OneTap.dispatch(text, support, delivery,
                send = { credential, saved -> PendingSync.send(credential, saved, support) },
                readCredential = { DeviceCredential(context.noBackupFilesDir).read() }) { message ->
                main.post { done(message) }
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
