import Cocoa
import FlutterMacOS

// Minimal native host for a plugin-free Flutter preview. All app content is Dart.
@main
final class PreviewHost: FlutterAppDelegate {
    private var window: NSWindow?
    private var discovery: DiscoveryBridge?

    static func main() {
        // LaunchServices passes --args to this host, not necessarily to Dart.
        unsetenv("SWIPE_MAC_UPDATE")
        unsetenv("SWIPE_MAC_ROLLBACK")
        let prefix = "--swipe-update="
        if let flag = CommandLine.arguments.first(where: { $0.hasPrefix(prefix) }) {
            let token = String(flag.dropFirst(prefix.count))
            if token.range(of: #"^\.swipe-update-[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil {
                let folder = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(token)
                try? String(getpid()).write(to: folder.appendingPathComponent("started"),
                                           atomically: true, encoding: .utf8)
                setenv("SWIPE_MAC_UPDATE", token, 1)
            }
        }
        if CommandLine.arguments.contains("--update-rolled-back") {
            setenv("SWIPE_MAC_ROLLBACK", "1", 1)
        }
        let app = NSApplication.shared
        let delegate = PreviewHost()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    override func applicationDidFinishLaunching(_ notification: Notification) {
        installSystemCommands()
        // Tell Flutter exactly where to locate AOT code and assets, regardless of CWD.
        guard let frameworks = Bundle.main.privateFrameworksURL,
              let bundle = Bundle(url: frameworks.appendingPathComponent("App.framework"))
        else { fatalError("Missing embedded App.framework") }
        let project = FlutterDartProject(precompiledDartBundle: bundle)
        let controller = FlutterViewController(project: project)
        discovery = DiscoveryBridge(engine: controller.engine)
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1230, height: 800)
        let size = NSSize(width: min(1230, max(960, screen.width - 24)),
                          height: min(800, max(620, screen.height - 24)))
        let window = InspirationWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable,
                                          .fullSizeContentView],
                              backing: .buffered, defer: false)
        self.window = window
        mainFlutterWindow = window
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = "灵感库"
        window.contentViewController = controller
        window.enableEditor(engine: controller.engine)
        window.contentMinSize = NSSize(width: 960, height: 620)
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
    }

    override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !DiscoveryBridge.isReceiving
    }

    override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window?.makeKeyAndOrderFront(nil) }
        return true
    }

    override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    private func installSystemCommands() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            bar.addItem(item)
            item.submenu = menu
            return menu
        }
        let app = menu("灵感库")
        app.addItem(withTitle: "隐藏灵感库", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出灵感库", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = menu("编辑")
        for (name, action, key) in [("撤销", "undo:", "z"), ("重做", "redo:", "Z"),
                                    ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
                                    ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
        }
        let windows = menu("窗口")
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = bar
    }
}
