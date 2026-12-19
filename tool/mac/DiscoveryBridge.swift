import AppKit
import FlutterMacOS
import ImageIO
import UniformTypeIdentifiers
#if canImport(InboxDiscovery)
import InboxDiscovery
#endif

/// Advertises the HTTPS listener selected by Dart. Does not create a network listener.
@MainActor
final class DiscoveryBridge {
    // The server has already bound its private interface when Dart advertises.
    // The listener can still accept a QR-paired device if Bonjour is unavailable.
    private(set) static var isReceiving = false
    private let publisher = InboxAdvertisement()
    private let channel: FlutterMethodChannel
    private var pickingImage = false
    private lazy var hotKey = CaptureHotKey(channel: channel)

    init(engine: FlutterEngine) {
        channel = FlutterMethodChannel(name: "inspiration.native", binaryMessenger: engine.binaryMessenger)
        let diagnostics = CommandLine.arguments.contains { $0.hasPrefix("--startup-check=") }
        defer { _ = hotKey }
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(FlutterMethodNotImplemented); return }
            switch call.method {
            case "pickImage":
                self.pickImage(result)
            case "advertise":
                guard let arguments = call.arguments as? [String: Any],
                      let fingerprint = arguments["fingerprint"] as? String,
                      let port = arguments["port"] as? Int,
                      (1...65535).contains(port) else {
                    result(FlutterError(code: "INVALID_ARGUMENTS", message: "设备发现参数无效。", details: nil))
                    return
                }
                do {
                    let server = try PairedInbox(fingerprint: fingerprint)
                    Self.isReceiving = true
                    self.publisher.stop()
                    try self.publisher.start(server: server, port: port) { [weak self] _ in
                        self?.channel.invokeMethod("advertiseFailed", arguments: nil)
                    }
                    result(nil)
                } catch {
                    result(FlutterError(code: "DISCOVERY_FAILED", message: "无法启动局域网发现。", details: nil))
                }
            case "stopAdvertise":
                Self.isReceiving = false
                self.publisher.stop()
                result(nil)
            case "hotkeyStatus":
                result(self.hotKey.status())
            case "setHotkey":
                result(self.hotKey.set(call.arguments))
            case "hotkeyProbe" where diagnostics:
                // Exercise the real reader without replacing the user's clipboard.
                let board = NSPasteboard.withUniqueName()
                defer { board.releaseGlobally() }
                board.clearContents()
                guard let text = call.arguments as? String, board.setString(text, forType: .string) else {
                    result(FlutterError(code: "INVALID_ARGUMENTS", message: "无法准备快捷键自检内容。", details: nil))
                    return
                }
                let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
                let keyWindow = NSApp.keyWindow
                self.hotKey.fire(from: board) { message, sound in
                    // Let AppKit process the order-front and key-window changes.
                    DispatchQueue.main.async {
                        let current = NSWorkspace.shared.frontmostApplication?.processIdentifier
                        let kept = foreground != nil && foreground == current && NSApp.keyWindow === keyWindow
                        result(["message": message, "sound": sound,
                                "foregroundKept": kept, "hud": CaptureHUD.state()])
                    }
                }
            case "hudState" where diagnostics:
                result(CaptureHUD.state())
            case "captureSoundEnabled":
                result(self.hotKey.soundEnabled)
            case "playCaptureSound":
                result(self.hotKey.playConfirmation())
            case "connectChrome":
                // Only open our short-lived local pairing page. Don't put the
                // code in a shell command, the clipboard or the HTTP request.
                guard let code = call.arguments as? String, code.utf8.count == 24,
                      code.range(of: "^[A-Za-z0-9_-]{24}$", options: .regularExpression) != nil,
                      let url = URL(string: "http://127.0.0.1:19868/connect#\(code)"),
                      let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome")
                else { result(false); return }
                NSWorkspace.shared.open([url], withApplicationAt: chrome,
                                        configuration: NSWorkspace.OpenConfiguration()) { app, error in
                    DispatchQueue.main.async { result(app != nil && error == nil) }
                }
            case "setCaptureSound":
                guard let on = call.arguments as? Bool else {
                    result(FlutterError(code: "INVALID_ARGUMENTS", message: "提示音参数无效。", details: nil))
                    return
                }
                self.hotKey.soundEnabled = on
                result(on)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    private func pickImage(_ reply: @escaping FlutterResult) {
        guard !pickingImage, let window = NSApp.mainWindow ?? NSApp.keyWindow,
              window.attachedSheet == nil else {
            reply(FlutterError(code: "busy", message: "请先回到文案窗口再插入图片。", details: nil))
            return
        }
        pickingImage = true
        let panel = NSOpenPanel()
        panel.title = "插入图片"
        panel.prompt = "插入"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else {
                self.pickingImage = false
                reply(nil)
                return
            }
            Task { @MainActor in
                let bytes = await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    return selectedImageData(at: url)
                }.value
                self.pickingImage = false
                if let bytes {
                    reply(FlutterStandardTypedData(bytes: bytes))
                } else {
                    reply(FlutterError(code: "imageRead", message: "无法读取这张图片，请尝试其他图片。", details: nil))
                }
            }
        }
    }
}

/// No clipboard polling. The Flutter body field requests this channel only
/// for an explicit paste action, or to handle an image dropped into the editor.
@MainActor
class InspirationWindow: NSWindow, NSDraggingDestination {
    private var editorChannel: FlutterMethodChannel?
    private let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .init(UTType.jpeg.identifier), .tiff
    ]

    // Flutter draws into the title bar. Use AppKit's window zoom (which also
    // remembers the previous frame) for double clicks in the empty strip only.
    // Single clicks and drags continue to use normal AppKit event handling.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.clickCount == 2,
           !styleMask.contains(.fullScreen), attachedSheet == nil,
           isTitleBackground(event.locationInWindow) {
            performZoom(nil)
            return
        }
        super.sendEvent(event)
    }

    private func isTitleBackground(_ point: NSPoint) -> Bool {
        // Keep in sync with _desktopTop in app/lib/screens.dart.
        guard (0..<32).contains(frame.height - point.y) else { return false }
        for type in [ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let button = standardWindowButton(type),
               button.convert(button.bounds, to: nil).insetBy(dx: -3, dy: -3).contains(point) {
                return false
            }
        }
        return true
    }

    func enableEditor(engine: FlutterEngine) {
        registerForDraggedTypes([.fileURL] + imageTypes)
        let channel = FlutterMethodChannel(name: "inspiration.editor", binaryMessenger: engine.binaryMessenger)
        editorChannel = channel
        channel.setMethodCallHandler { [weak self] call, reply in
            guard let self, call.method == "pasteImage" else {
                reply(FlutterMethodNotImplemented)
                return
            }
            guard let payload = self.payload(.general) else {
                reply(nil)  // Normal text remains with Flutter.
                return
            }
            Task { @MainActor in
                if let image = await payload.read() {
                    reply(FlutterStandardTypedData(bytes: image))
                } else {
                    reply(FlutterError(code: "imageRead", message: "无法读取粘贴的图片。", details: nil))
                }
            }
        }
    }

    private func payload(_ board: NSPasteboard) -> EditorImage? {
        if let file = (board.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier]
        ]) as? [URL])?.first {
            return .file(file)
        }
        guard let type = board.availableType(from: imageTypes),
              let data = board.data(forType: type) else { return nil }
        return .clipboard(data)
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSourceOperationMask.contains(.copy),
              attachedSheet == nil, let boardTypes = sender.draggingPasteboard.types,
              boardTypes.contains(where: { $0 == .fileURL || imageTypes.contains($0) })
        else { return [] }
        return .copy
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let channel = editorChannel, let view = contentView,
              let image = payload(sender.draggingPasteboard) else { return false }
        let point = view.convert(sender.draggingLocation, from: nil)
        let x = point.x
        let y = view.isFlipped ? point.y : view.bounds.height - point.y
        // Bind the drop to the current document before doing any decoding.
        channel.invokeMethod("offerDrop", arguments: ["x": x, "y": y]) { answer in
            guard let id = answer as? String else { return }
            Task { @MainActor in
                var packet: [String: Any] = ["id": id, "x": x, "y": y]
                if let data = await image.read() {
                    packet["bytes"] = FlutterStandardTypedData(bytes: data)
                }
                channel.invokeMethod("dropImage", arguments: packet)
            }
        }
        return true
    }
}

private enum EditorImage: Sendable {
    case file(URL)
    case clipboard(Data)

    func read() async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            switch self {
            case .file(let url):
                let granted = url.startAccessingSecurityScopedResource()
                defer { if granted { url.stopAccessingSecurityScopedResource() } }
                return selectedImageData(at: url)
            case .clipboard(let bytes):
                guard (1...128 * 1024 * 1024).contains(bytes.count),
                      let source = CGImageSourceCreateWithData(bytes as CFData,
                          [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
                return preparedImage(source, size: bytes.count, original: { bytes })
            }
        }.value
    }
}

// Inspect headers without expanding the original into a full-size bitmap.
// This runs off the main thread, while the system still grants access to the URL.
private func selectedImageData(at url: URL) -> Data? {
    let limit = 8 * 1024 * 1024
    guard url.isFileURL,
          let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
          info.isSymbolicLink != true, info.isRegularFile == true, let size = info.fileSize, size > 0,
          let source = CGImageSourceCreateWithURL(url as CFURL,
              [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
    return preparedImage(source, size: size) {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: limit + 1), data.count == size else { return nil }
        return data
    }
}

private func preparedImage(_ source: CGImageSource, size: Int, original: () -> Data?) -> Data? {
    let limit = 8 * 1024 * 1024
    guard let kind = CGImageSourceGetType(source) as String?,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          (1...65535).contains(width), (1...65535).contains(height),
          width * height <= 250_000_000 else { return nil }

    if size <= limit, width <= 16384, height <= 16384, width * height <= 50_000_000,
       [UTType.jpeg.identifier, UTType.png.identifier, UTType.gif.identifier,
        "org.webmproject.webp"].contains(kind) {
        return original()
    }

    // Honor EXIF rotation and mirror flags. ImageIO only decodes the requested
    // size, and the new JPEG doesn't copy original location or device metadata.
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 2560,
        kCGImageSourceShouldCacheImmediately: true
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image,
        [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
    guard CGImageDestinationFinalize(destination), (1...limit).contains(output.length)
    else { return nil }
    return output as Data
}
