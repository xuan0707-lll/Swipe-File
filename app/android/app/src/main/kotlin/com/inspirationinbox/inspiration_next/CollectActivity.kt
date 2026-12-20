package com.inspirationinbox.inspiration_next

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.widget.TextView
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import java.util.concurrent.Executors
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** Read the clipboard exactly once on focus, then keep only a brief
 * non-modal status strip. No overlay permission or system toast required. */
class CollectActivity : Activity() {
    private val requests = CaptureRequests()
    private lateinit var status: TextView
    private var resumed = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
        status = TextView(this).apply {
            textSize = 16f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setPadding(dp(20), dp(14), dp(20), dp(14))
            background = GradientDrawable().apply {
                cornerRadius = dp(19).toFloat()
                setColor(Color.rgb(33, 37, 45))
            }
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        setContentView(status)
        window.addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL)
        window.setGravity(Gravity.TOP or Gravity.CENTER_HORIZONTAL)
        window.attributes = window.attributes.apply {
            width = minOf(resources.displayMetrics.widthPixels - dp(32), dp(360))
            height = WindowManager.LayoutParams.WRAP_CONTENT
            y = dp(54)
        }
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
        window.clearFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE)
        status.text = "灵感库 · 正在读取链接…"
        if (blocked != null) {
            showStatus(ticket, blocked)
            return
        }
        if (shared) {
            // Never substitute clipboard contents for missing shared text.
            val text = runCatching { request.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString() }.getOrNull()
            submit(ticket, text)
        } else {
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

    private fun submit(ticket: Long, text: String?) {
        window.addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE)
        status.text = "灵感库 · 正在保存…"
        Capture.run(applicationContext, text) { message -> showStatus(ticket, message) }
    }

    private fun showStatus(ticket: Long, message: String) {
        if (!active(ticket)) return
        CaptureSound.playFor(applicationContext, message)
        status.text = "灵感库 · " + CaptureAlerts.label(message)
        window.decorView.postDelayed({ close(ticket) }, 2400)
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
            var id: String? = null
            OneTap.dispatch(text, support, delivery,
                send = { credential, saved ->
                    id = saved.nameWithoutExtension
                    PendingSync.send(credential, saved, support)
                },
                readCredential = { DeviceCredential(context.noBackupFilesDir).read() }) { message ->
                main.post {
                    done(message)
                    if (id != null) runCatching { CaptureAlerts.show(context, id!!, message) }
                }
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
