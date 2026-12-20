package com.inspirationinbox.inspiration_next

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

class CollectTile : TileService() {
    override fun onTileAdded() {
        super.onTileAdded()
        CaptureSetup.confirmTile(this)
    }

    override fun onTileRemoved() {
        CaptureSetup.removeTile(this)
        super.onTileRemoved()
    }

    override fun onStartListening() {
        super.onStartListening()
        qsTile?.apply {
            state = Tile.STATE_INACTIVE
            updateTile()
        }
    }

    override fun onClick() {
        super.onClick()
        if (isLocked) unlockAndRun { launch() } else launch()
    }

    // The Intent overload is only used below Android 14, where it is the only option.
    @Suppress("DEPRECATION")
    @android.annotation.SuppressLint("StartActivityAndCollapseDeprecated")
    private fun launch() {
        // A tile added before upgrading may have no onTileAdded record.
        // onStartListening alone is not evidence: editors can preview tiles.
        CaptureSetup.confirmTile(this)
        val intent = Intent(this, CollectActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(PendingIntent.getActivity(
                this, 1, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
        } else {
            startActivityAndCollapse(intent)
        }
    }
}
