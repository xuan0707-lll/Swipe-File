// Exercise the same NSWindow as the preview without opening the user's library,
// activating the app or sending mouse events to any other process.
// From the repository root after building the preview:
//   frameworks="$PWD/dist/灵感库·预览版.app/Contents/Frameworks"
//   out=$(mktemp -d)
//   swiftc -parse-as-library -F "$frameworks" -framework FlutterMacOS \
//     -Xlinker -rpath -Xlinker "$frameworks" -o "$out/check" \
//     tool/mac/{WindowCheck,DiscoveryBridge,CaptureHotKey,HotKeySetting}.swift \
//     apple_discovery/Sources/InboxDiscovery/Discovery.swift && "$out/check"
import AppKit

@main
struct WindowCheck {
    @MainActor
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        func check(_ ok: Bool, _ name: String) {
            guard ok else { print("FAIL \(name)"); exit(1) }
        }
        guard let screen = NSScreen.main else { print("缺少可用显示器"); exit(1) }
        let area = screen.visibleFrame
        let window = InspirationWindow(
            contentRect: area.insetBy(dx: 100, dy: 80),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false, screen: screen)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func doubleClick(depth: CGFloat) {
            let point = NSPoint(x: window.frame.width / 2, y: window.frame.height - depth)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 2, pressure: 0)!
                window.sendEvent(event)
            }
        }
        let original = window.frame
        doubleClick(depth: 50)
        check(window.frame == original, "工具栏双击不能触发窗口缩放")
        doubleClick(depth: 29)
        check(window.frame == area, "双击空白处没有填满当前屏幕的可用区域")
        check(!window.styleMask.contains(.fullScreen), "窗口进入了系统全屏")
        doubleClick(depth: 15)
        check(window.frame == original, "再次双击没有恢复原来的大小和位置")
        print("通过。双击顶部填满可用桌面并还原，工具栏不触发缩放。")
    }
}
