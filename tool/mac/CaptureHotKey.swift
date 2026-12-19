import AppKit
import Carbon.HIToolbox
import FlutterMacOS

/// System-wide "save the copied link" shortcut for the Mac.
/// Carbon hot keys need no Accessibility permission and never observe other
/// keystrokes. The clipboard is read only at the moment the shortcut fires.
@MainActor
final class CaptureHotKey {
    private let channel: FlutterMethodChannel
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var setting: HotKeySetting!
    private var sound: NSSound? = {
        guard let url = Bundle.main.url(forResource: "capture", withExtension: "wav"),
              let clip = NSSound(contentsOf: url, byReference: true) else { return nil }
        // Exercise playback silently in the isolated startup check. Never
        // change the system volume or the sound preference of a live app.
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--startup-check=") }) {
            clip.volume = 0
        }
        return clip
    }()

    init(channel: FlutterMethodChannel) {
        self.channel = channel
        installHandler()
        setting = HotKeySetting(register: { [unowned self] in self.register($0) },
                                unregister: { [unowned self] in self.unregister() })
    }

    /// hotkeyStatus reply. See HotKeySetting for the shared protocol.
    func status() -> [String: Any] {
        var reply = setting.status()
        reply["sound"] = sound != nil
        return reply
    }

    /// setHotkey reply. A combination another app owns is reported as taken.
    func set(_ arguments: Any?) -> [String: Any] { setting.set(arguments) }

    /// Same switch and key as the iPhone: on unless the person turned it off.
    static let soundKey = "captureSoundEnabled"
    var soundEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.soundKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.soundKey) }
    }

    func playConfirmation() -> Bool {
        guard soundEnabled else { return false }
        sound?.stop()
        return sound?.play() ?? false
    }

    /// RegisterEventHotKey fails when another app already owns the combination.
    private func register(_ combo: HotKeyCombo) -> Bool {
        unregister()
        var hotKey: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x494E5350), id: 1) // "INSP"
        let status = RegisterEventHotKey(combo.keyCode, combo.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &hotKey)
        guard status == noErr, let hotKey else { return false }
        ref = hotKey
        return true
    }

    private func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    private func installHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
            guard let data else { return noErr }
            let hotKey = Unmanaged<CaptureHotKey>.fromOpaque(data).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.fire() }
            return noErr
        }, 1, &spec, me, &handler)
    }

    private func fire() { fire(from: .general) { _, _ in } }

    /// The real shortcut path. `done` reports the message shown and whether
    /// the sound played, for the startup check's hotkeyProbe.
    func fire(from board: NSPasteboard, done: @escaping (String, Bool) -> Void) {
        let text = board.string(forType: .string) ?? board.string(forType: .URL)
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            CaptureHUD.show("请先复制作品链接")
            done("请先复制作品链接", false)
            return
        }
        // Dart validates the link, stores it and starts processing.
        channel.invokeMethod("hotkeyCapture", arguments: text) { [weak self] reply in
            let message = (reply as? String) ?? "未能收藏，请重试"
            var played = false
            if message.hasPrefix("已入库") || message.hasPrefix("已保存") {
                played = self?.playConfirmation() ?? false
            }
            CaptureHUD.show(message)
            done(message, played)
        }
    }

}

/// A small non-activating panel at the top of the screen; it never takes focus
/// from the browser and disappears by itself.
@MainActor
enum CaptureHUD {
    private static var panel: NSPanel?
    private static var hide: DispatchWorkItem?
    private static let hideAfterMs = 2500

    /// Inspect the panel that AppKit actually ordered, including any adjustment
    /// to its frame on the display it ended up on.
    static func state() -> [String: Any] {
        guard let panel else { return ["visible": false] }
        let frame = panel.frame
        let screen = panel.screen?.visibleFrame
        let label = panel.contentView?.subviews.first { $0 is NSTextField } as? NSTextField
        return [
            "visible": panel.isVisible && !panel.isMiniaturized && panel.alphaValue > 0,
            "noActivate": panel.styleMask.contains(.nonactivatingPanel) && !panel.isKeyWindow,
            "topmost": panel.level.rawValue >= NSWindow.Level.statusBar.rawValue,
            "clickThrough": panel.ignoresMouseEvents,
            "hideAfterMs": hideAfterMs,
            "text": label?.stringValue ?? "",
            "centered": screen.map { abs($0.midX - frame.midX) <= 1 } ?? false,
            "nearTop": screen.map { (0..<80).contains($0.maxY - frame.maxY) } ?? false
        ]
    }

    static func show(_ text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 36, height: label.frame.height + 20)
        let panel = self.panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered, defer: true)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            self.panel = p
            return p
        }()
        let surface = NSView(frame: NSRect(origin: .zero, size: size))
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.94).cgColor
        surface.layer?.cornerRadius = size.height / 2
        label.frame.origin = NSPoint(x: 18, y: 10)
        surface.addSubview(label)
        panel.contentView = surface
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 14,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        hide?.cancel()
        let work = DispatchWorkItem { panel.orderOut(nil) }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(hideAfterMs), execute: work)
    }
}
