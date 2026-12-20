package com.inspirationinbox.inspiration_next

/** Main-thread state of one reusable singleTask activity. Shared text is
 * already available, but a tile must wait for window focus exactly once. */
internal class CaptureRequests {
    private var latest = 0L
    var awaitingFocus = false
        private set

    fun begin(shared: Boolean, blocked: Boolean = false): Long {
        awaitingFocus = !shared && !blocked
        return ++latest
    }

    fun takeClipboard(focused: Boolean): Long? {
        if (!awaitingFocus || !focused) return null
        awaitingFocus = false
        return latest
    }

    fun current(ticket: Long) = ticket == latest
}
