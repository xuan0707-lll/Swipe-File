package com.inspirationinbox.inspiration_next

import android.content.Context

/** Local, per-installation proof. Never infer setup from the computer being online. */
internal object CaptureSetup {
    private const val required = "requireTileAfterPairing"
    private const val confirmed = "tileSetupCompleted"
    private const val beforePairing = "tileAddedBeforePairing"

    private fun preferences(context: Context) =
        context.getSharedPreferences("capture", Context.MODE_PRIVATE)

    private fun paired(context: Context) = DeviceCredential(context.noBackupFilesDir).present

    // Called on the credential worker BEFORE the first key is saved. A phone with
    // a key from a previous release keeps its share/launcher shortcuts during
    // the upgrade, but Flutter must still verify its actual tile.
    fun beforeFirstPairing(context: Context) {
        check(preferences(context).edit().putBoolean(required, true).commit())
    }

    fun confirmTile(context: Context) {
        val prefs = preferences(context)
        if (prefs.getBoolean(confirmed, false)) return
        val key = if (paired(context)) confirmed else beforePairing
        prefs.edit().putBoolean(key, true).apply()
    }

    fun removeTile(context: Context) {
        // A user who has completed setup can remove the button at any time.
        preferences(context).edit().remove(beforePairing).apply()
    }

    fun tileAdded(context: Context): Boolean {
        val prefs = preferences(context)
        if (prefs.getBoolean(confirmed, false)) return true
        if (!prefs.getBoolean(beforePairing, false) || !paired(context)) return false
        prefs.edit().putBoolean(confirmed, true).remove(beforePairing).apply()
        return true
    }

    fun blockedReason(context: Context): String? = blockedReason(
        paired(context), tileAdded(context), preferences(context).getBoolean(required, false)
    )

    fun blockedReason(paired: Boolean, tileAdded: Boolean, requireTile: Boolean): String? = when {
        !paired -> "请先打开灵感库，连接电脑"
        requireTile && !tileAdded -> "请先打开灵感库，添加下拉快捷按钮"
        else -> null
    }
}
