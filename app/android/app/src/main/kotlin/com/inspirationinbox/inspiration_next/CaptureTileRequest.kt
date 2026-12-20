package com.inspirationinbox.inspiration_next

import android.app.Activity
import android.app.StatusBarManager
import android.content.ComponentName
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper

/** One system confirmation at a time. Android has no query for installed tiles. */
internal class CaptureTileRequest {
    private val handler = Handler(Looper.getMainLooper())
    private var pending: ((String) -> Unit)? = null
    private var sequence = 0L
    private val timeout = Runnable { finish("manual") }

    fun request(activity: Activity, done: (String) -> Unit) {
        if (pending != null) return done("busy")
        if (Build.VERSION.SDK_INT < 33) return done("manual")
        val context = activity.applicationContext
        val ticket = ++sequence
        pending = done
        // Some devices never deliver a callback. Let the person add it from
        // Quick Settings instead, without treating the timeout as a success.
        handler.postDelayed(timeout, 60_000L)
        try {
            val manager = activity.getSystemService(StatusBarManager::class.java)
                ?: return finish("manual")
            manager.requestAddTileService(
                ComponentName(context, CollectTile::class.java),
                context.getString(R.string.capture_title),
                Icon.createWithResource(context, R.drawable.ic_collect),
                activity.mainExecutor
            ) { result ->
                val status = tileRequestResult(result)
                if (status == "added" || status == "alreadyAdded") {
                    CaptureSetup.confirmTile(context)
                }
                if (ticket == sequence) finish(status)
            }
        } catch (_: UnsupportedOperationException) {
            finish("manual")
        } catch (_: RuntimeException) {
            finish("failed")
        }
    }

    private fun finish(status: String) {
        val done = pending ?: return
        pending = null
        handler.removeCallbacks(timeout)
        done(status)
    }

    fun close() = finish("failed")
}

internal fun tileRequestResult(code: Int): String = when (code) {
    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED -> "added"
    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED -> "alreadyAdded"
    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_NOT_ADDED -> "declined"
    StatusBarManager.TILE_ADD_REQUEST_ERROR_REQUEST_IN_PROGRESS -> "busy"
    StatusBarManager.TILE_ADD_REQUEST_ERROR_NO_STATUS_BAR_SERVICE -> "manual"
    else -> "failed"
}
