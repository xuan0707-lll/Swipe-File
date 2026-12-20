import Flutter
import Foundation
import ImageIO
import InboxDiscovery
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Owned by the host AppDelegate for the engine's lifetime.
@MainActor
final class InspirationNative {
    private let channel: FlutterMethodChannel
    private let scanner = PairingScanner()
    private let picker = ImagePicker()
    private let shortcut = ShortcutHandoff()
    private let browser = InboxBrowser()
    private let keyQueue = DispatchQueue(label: "inspiration.native.keychain")

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "inspiration.native", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, reply in
            guard let self else { reply(FlutterMethodNotImplemented); return }
            self.invoke(call, reply)
        }
        CaptureShortcutCheck.onVerified = { [weak self] in
            self?.channel.invokeMethod("captureShortcutVerified", arguments: nil)
        }
        CaptureFeedback.onCapture = { [weak self] in
            self?.channel.invokeMethod("captureReady", arguments: nil)
        }
    }

    private func invoke(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
        let argument = call.arguments as? String
        let invalid = FlutterError(code: "invalid", message: "请检查传入的内容。", details: nil)
        switch call.method {
        case "pickImage": picker.present(reply)
        case "captureShortcutReady":
            Task { @MainActor in
                reply(await CaptureShortcutCheck.current.isConfigured())
            }
        case "captureFailureAlertStatus":
            Task { @MainActor in
                let status = await CaptureFeedback.failureAlerts()
                reply(status.rawValue)
            }
        case "enableCaptureFailureAlerts":
            Task { @MainActor in
                let enabled = await CaptureFeedback.enableFailureAlerts()
                reply(enabled)
            }
        case "captureSoundEnabled":
            reply(CaptureSound.enabled)
        case "setCaptureSound":
            guard let on = call.arguments as? Bool else { reply(invalid); return }
            CaptureSound.enabled = on
            reply(on)
        case "home": reply(NSHomeDirectory())
        case "support", "documents":
            let directory: FileManager.SearchPathDirectory =
                call.method == "support" ? .applicationSupportDirectory : .documentDirectory
            do {
                let root = try FileManager.default.url(for: directory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
                reply(root.path)
            } catch {
                reply(FlutterError(code: "directory", message: "无法访问本地目录。", details: nil))
            }
        case "saveKey", "readKey", "forgetKey":
            if call.method == "saveKey" && !(1...4096).contains(argument?.utf8.count ?? 0) {
                reply(invalid)
                return
            }
            keychain(call.method, argument: argument, reply: reply)
        case "scan":
            scanner.scan { result in
                switch result {
                case .success(let qr): reply(qr)
                case .failure(let error):
                    let message: String
                    switch error {
                    case .busy: message = "正在扫码。"
                    case .noForeground: message = "请返回应用后重新扫码。"
                    case .cameraDenied: message = "请在系统设置中允许相机访问。"
                    case .cameraUnavailable: message = "当前设备无法使用系统扫码功能。"
                    case .cancelled: message = "已取消扫码。"
                    }
                    reply(FlutterError(code: error.rawValue, message: message, details: nil))
                }
            }
        case "discover":
            guard let fingerprint = argument else { reply(invalid); return }
            do {
                let target = try PairedInbox(fingerprint: fingerprint)
                try browser.start(target: target) { result in
                    func rank(_ h: String) -> Int {
                        if h.hasPrefix("192.168.") { return 0 }
                        if h.hasPrefix("10.") { return 1 }
                        if !h.contains(":") { return 2 }
                        return 3
                    }
                    guard case let .success(items) = result,
                          let endpoint = items.sorted(by: { rank($0.host) < rank($1.host) }).first
                    else {
                        reply(FlutterError(code: "notFound",
                            message: "未找到已配对的电脑，请检查局域网权限和电脑状态。", details: nil))
                        return
                    }
                    reply(["host": endpoint.host, "port": endpoint.port])
                }
            } catch DiscoveryError.alreadyActive {
                reply(FlutterError(code: "busy", message: "正在查找电脑。", details: nil))
            } catch { reply(invalid) }
        case "shortcutIdentity":
            guard let identity = CaptureShortcut.identity(
                bundle: Bundle.main.bundleIdentifier,
                buildTeam: Bundle.main.object(forInfoDictionaryKey: "InspirationShortcutTeam") as? String
            ) else {
                reply(FlutterError(code: "shortcutIdentity", message: "无法确认当前安装版本的签名信息。", details: nil))
                return
            }
            reply(identity)
        case "openCaptureShortcut", "exportCaptureShortcut":
            guard let bytes = call.arguments as? FlutterStandardTypedData, bytes.elementSize == 1,
                  CaptureShortcut.isArchive(bytes.data) else {
                reply(FlutterError(code: "shortcutData", message: "快捷指令文件无效，请重新获取。", details: nil))
                return
            }
            shortcut.present(bytes.data, export: call.method == "exportCaptureShortcut", reply: reply)
        case "openUrl":
            guard let string = argument, string.utf8.count <= 8192,
                  !string.contains("\\"),
                  let components = URLComponents(string: string),
                  components.scheme?.lowercased() == "https",
                  components.host?.isEmpty == false,
                  components.user == nil, components.password == nil,
                  let url = components.url else { reply(invalid); return }
            UIApplication.shared.open(url, options: [:]) { opened in reply(opened) }
        default:
            reply(FlutterMethodNotImplemented)
        }
    }

    private func keychain(_ method: String, argument: String?, reply: @escaping FlutterResult) {
        keyQueue.async {
            do {
                let store = DeviceKeychain()
                let response: String?
                if method == "saveKey", let argument {
                    try store.save(argument)
                    response = nil
                } else if method == "forgetKey" {
                    try store.forget()
                    response = nil
                } else {
                    response = try store.read()
                }
                let paired = method == "saveKey" || response != nil
                UserDefaults.standard.set(paired, forKey: CapturePairing.pairedKey)
                DispatchQueue.main.async {
                    if !paired { CaptureShortcutCheck.current.reset() }
                    reply(response)
                }
            } catch {
                DispatchQueue.main.async {
                    reply(FlutterError(code: "keychain", message: "无法访问本机钥匙串。", details: nil))
                }
            }
        }
    }
}

enum CaptureShortcut {
    static func identity(bundle: String?, buildTeam: String?) -> [String: String]? {
        let base = "com.inspirationinbox.inspirationNext"
        guard let bundle else { return nil }
        let team: String
        if bundle.hasPrefix(base + ".") {
            // Personal signing changes the bundle after Xcode expands Info.plist.
            team = String(bundle.dropFirst(base.count + 1))
        } else if bundle == base, let buildTeam {
            team = buildTeam
        } else { return nil }
        guard team.utf8.count == 10, team.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0)
        }) else { return nil }
        return ["team": team, "bundle": bundle]
    }

    // Envelope check only. Shortcuts verifies the signature and asks for approval.
    static func isArchive(_ data: Data) -> Bool {
        (64...128 * 1024).contains(data.count) && data.starts(with: "AEA1".utf8)
    }
}

/// Only opens a document for review. None of the return values means the
/// person installed it, and dismissing a system sheet never opens another.
@MainActor
private final class ShortcutHandoff: NSObject, @MainActor UIDocumentInteractionControllerDelegate {
    private let staging = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var opening = false
    private var menu: UIDocumentInteractionController?
    private var menuReply: FlutterResult?

    private var presenter: UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.keyWindow != nil }
        guard let root = scene?.keyWindow?.rootViewController,
              root.presentedViewController == nil, root.viewIfLoaded?.window != nil else { return nil }
        return root
    }

    func present(_ data: Data, export: Bool, reply: @escaping FlutterResult) {
        guard !opening, menu == nil, let root = presenter else {
            reply(FlutterError(code: "busy", message: "请返回灵感库并关闭其他弹窗后重试。", details: nil))
            return
        }
        let url = staging.appendingPathComponent("存到灵感库.shortcut")
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            reply(FlutterError(code: "shortcutFile", message: "无法准备快捷指令文件，请检查手机可用空间。", details: nil))
            return
        }
        if export {
            showExport(url, from: root, reply: reply)
            return
        }
        opening = true
        UIApplication.shared.open(url, options: [:]) { [self] opened in
            opening = false
            if opened { reply("opened"); return }
            guard let root = presenter else {
                reply(FlutterError(code: "busy", message: "请返回灵感库后重试。", details: nil))
                return
            }
            let controller = UIDocumentInteractionController(url: url)
            controller.delegate = self
            menu = controller
            menuReply = reply
            let anchor = CGRect(x: root.view.bounds.midX, y: root.view.bounds.midY, width: 1, height: 1)
            if !controller.presentOpenInMenu(from: anchor, in: root.view, animated: true) {
                menu = nil
                menuReply = nil
                showExport(url, from: root, reply: reply)
            }
        }
    }

    private func showExport(_ url: URL, from root: UIViewController, reply: @escaping FlutterResult) {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        root.present(picker, animated: true) { reply("export") }
    }

    // Presenting a menu isn't an import. Only arm the return transition when
    // iOS hands the file to Shortcuts. Cancel and export stay on this page.
    func documentInteractionController(_ controller: UIDocumentInteractionController,
                                       willBeginSendingToApplication application: String?) {
        guard menu === controller else { return }
        let reply = menuReply
        menuReply = nil
        reply?(application == "com.apple.shortcuts" ? "opened" : "choose")
    }

    func documentInteractionControllerDidDismissOpenInMenu(_ controller: UIDocumentInteractionController) {
        guard menu === controller else { return }
        let reply = menuReply
        menuReply = nil
        menu = nil
        reply?("choose")
    }
}

/// The system supplies only the selected photo. No library authorization or
/// persistent photo identifier is requested.
@MainActor
private final class ImagePicker: NSObject, PHPickerViewControllerDelegate {
    private var completion: FlutterResult?

    func present(_ reply: @escaping FlutterResult) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.keyWindow != nil }
        guard completion == nil, let root = scene?.keyWindow?.rootViewController,
              root.presentedViewController == nil, root.viewIfLoaded?.window != nil else {
            reply(FlutterError(code: "busy", message: "请先回到文案页面再插入图片。", details: nil))
            return
        }
        var config = PHPickerConfiguration()
        config.selectionLimit = 1
        config.filter = .images
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        picker.modalPresentationStyle = .fullScreen
        completion = reply
        root.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.delegate = nil
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else {
            finish(nil)
            return
        }
        let identifier = provider.registeredTypeIdentifiers.first {
            UTType($0)?.conforms(to: .image) == true
        } ?? UTType.image.identifier
        provider.loadFileRepresentation(forTypeIdentifier: identifier) { [weak self] url, _ in
            // The temporary file is valid only for this completion block.
            let bytes = url.flatMap { selectedImageData(at: $0) }
            DispatchQueue.main.async {
                if let bytes {
                    self?.finish(FlutterStandardTypedData(bytes: bytes))
                } else {
                    self?.finish(FlutterError(code: "imageRead", message: "无法读取这张照片，请检查照片是否已下载。", details: nil))
                }
            }
        }
    }

    private func finish(_ response: Any?) {
        let reply = completion
        completion = nil
        reply?(response)
    }
}

// Inspect headers without expanding the original into a full-size bitmap.
// This runs off the main thread, while the system still grants access to the URL.
private func selectedImageData(at url: URL) -> Data? {
    let limit = 8 * 1024 * 1024
    guard url.isFileURL,
          let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
          info.isRegularFile == true, let size = info.fileSize, size > 0,
          let source = CGImageSourceCreateWithURL(url as CFURL,
              [kCGImageSourceShouldCache: false] as CFDictionary),
          let kind = CGImageSourceGetType(source) as String?,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          (1...65535).contains(width), (1...65535).contains(height),
          width * height <= 250_000_000 else { return nil }

    if size <= limit, width <= 16384, height <= 16384, width * height <= 50_000_000,
       [UTType.jpeg.identifier, UTType.png.identifier, UTType.gif.identifier,
        "org.webmproject.webp"].contains(kind) {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: limit + 1), data.count == size else { return nil }
        return data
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
