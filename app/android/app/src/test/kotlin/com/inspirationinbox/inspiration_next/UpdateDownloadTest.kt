package com.inspirationinbox.inspiration_next

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateDownloadTest {
    private val validSha = "a".repeat(64)
    private val validUrl = "https://github.com/xuan0707-lll/Swipe-File/releases/download/v0.4.15/SwipeFile-Android-0.4.15.apk"

    @Test fun acceptsOfficialReleaseApk() {
        assertTrue(UpdateDownload.isAllowedRequest(validUrl, validSha))
    }

    @Test fun rejectsUnexpectedHostSchemeOrExtension() {
        assertFalse(UpdateDownload.isAllowedRequest(validUrl.replace("https://", "http://"), validSha))
        assertFalse(UpdateDownload.isAllowedRequest(validUrl.replace("github.com", "example.com"), validSha))
        assertFalse(UpdateDownload.isAllowedRequest(validUrl.replace(".apk", ".zip"), validSha))
        assertFalse(UpdateDownload.isAllowedRequest("$validUrl?x=1", validSha))
        assertFalse(UpdateDownload.isAllowedRequest(validUrl.replace("Swipe-File", "other"), validSha))
        assertFalse(UpdateDownload.isAllowedRequest(validUrl, "not-a-sha"))
    }
}
