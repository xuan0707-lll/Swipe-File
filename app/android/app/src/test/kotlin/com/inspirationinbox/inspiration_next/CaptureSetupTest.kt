package com.inspirationinbox.inspiration_next

import android.app.StatusBarManager
import org.junit.Assert.*
import org.junit.Test

class CaptureSetupTest {
    @Test fun androidOnlyConfirmsRealAdditionOrExistingTile() {
        assertEquals("added", tileRequestResult(StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED))
        assertEquals("alreadyAdded", tileRequestResult(StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED))
        assertEquals("declined", tileRequestResult(StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_NOT_ADDED))
        assertEquals("busy", tileRequestResult(StatusBarManager.TILE_ADD_REQUEST_ERROR_REQUEST_IN_PROGRESS))
        assertEquals("manual", tileRequestResult(StatusBarManager.TILE_ADD_REQUEST_ERROR_NO_STATUS_BAR_SERVICE))
        for (code in listOf(
            StatusBarManager.TILE_ADD_REQUEST_ERROR_APP_NOT_IN_FOREGROUND,
            StatusBarManager.TILE_ADD_REQUEST_ERROR_BAD_COMPONENT,
            StatusBarManager.TILE_ADD_REQUEST_ERROR_MISMATCHED_PACKAGE,
            StatusBarManager.TILE_ADD_REQUEST_ERROR_NOT_CURRENT_USER,
            -1,
        )) assertEquals("failed", tileRequestResult(code))
    }

    @Test fun absenceOfPairingAlwaysRequiresSetupEvenForPreinstalledTile() {
        for (added in listOf(true, false)) {
            for (required in listOf(true, false)) {
                val message = CaptureSetup.blockedReason(paired = false, tileAdded = added, requireTile = required)
                assertTrue(message!!.contains("连接电脑"))
                assertFalse(CaptureEarcon.plays(message, enabled = true, ringerNormal = true))
            }
        }
    }

    @Test fun newPairingNeedsTileAndExistingPairingRetainsShareAndLauncherCapture() {
        val message = CaptureSetup.blockedReason(paired = true, tileAdded = false, requireTile = true)
        assertTrue(message!!.contains("下拉快捷按钮"))
        assertFalse(CaptureEarcon.plays(message, enabled = true, ringerNormal = true))
        assertNull(CaptureSetup.blockedReason(paired = true, tileAdded = true, requireTile = true))
        assertNull(CaptureSetup.blockedReason(paired = true, tileAdded = false, requireTile = false))
    }

    @Test fun blockedShortcutClearsClipboardRequestAndInvalidatesPreviousSuccess() {
        val requests = CaptureRequests()
        for (shared in listOf(false, true)) {
            val old = requests.begin(shared = false)
            val blocked = requests.begin(shared = shared, blocked = true)
            assertFalse(requests.current(old))
            assertTrue(requests.current(blocked))
            assertFalse(requests.awaitingFocus)
            assertNull(requests.takeClipboard(focused = true))
        }
        val next = requests.begin(shared = false)
        assertEquals(next, requests.takeClipboard(focused = true))
    }
}
