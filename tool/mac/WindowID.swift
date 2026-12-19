import AppKit
import CoreGraphics

// Read only the window number of our own Preview app. Never capture another app or a desktop.
let processes = NSRunningApplication.runningApplications(withBundleIdentifier: "com.inspirationinbox.next.dev")
let pids = Set(processes.map(\.processIdentifier))
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                        kCGNullWindowID) as? [[String: Any]] ?? []
for item in windows {
    guard let pid = item[kCGWindowOwnerPID as String] as? pid_t,
          pids.contains(pid), item[kCGWindowLayer as String] as? Int == 0,
          let frame = item[kCGWindowBounds as String] as? [String: CGFloat],
          (frame["Width"] ?? 0) >= 960, (frame["Height"] ?? 0) >= 620,
          let number = item[kCGWindowNumber as String] as? Int else { continue }
    print(number)
    exit(0)
}
exit(1)
