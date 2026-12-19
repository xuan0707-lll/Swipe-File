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
    private let browser = InboxBrowser()
    private let keyQueue = DispatchQueue(label: "inspiration.native.keychain")

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "inspiration.native", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, reply in
            guard let self else { reply(FlutterMethodNotImplemented); return }
            self.invoke(call, reply)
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
                    guard case let .success(items) = result,
                          let endpoint = items.first(where: { !$0.host.contains(":") }) ?? items.first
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
        case "createShortcut":
            // Launch only the system's editor. Never install or run a workflow silently.
            guard let url = URL(string: "shortcuts://create-shortcut") else {
                reply(false)
                return
            }
            UIApplication.shared.open(url, options: [:]) { opened in reply(opened) }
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
                DispatchQueue.main.async { reply(response) }
            } catch {
                DispatchQueue.main.async {
                    reply(FlutterError(code: "keychain", message: "无法访问本机钥匙串。", details: nil))
                }
            }
        }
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
