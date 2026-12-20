import AppIntents
import Foundation
import InspirationCapture
#if os(iOS)
@preconcurrency import WidgetKit
#endif

/// Verification lives in Runner, never in the synced library or in the
/// signed template. Only a real invocation can return the random text.
@MainActor
struct CaptureShortcutCheck {
    static var onVerified: (@MainActor () -> Void)?
    static let current = CaptureShortcutCheck(defaults: .standard)
    static let lifetime: TimeInterval = 120
    nonisolated static let prefix = "灵感库快捷收藏验证 "
    let defaults: UserDefaults
    private let verifiedKey = "capture.verified.v1"
    private let pendingKey = "capture.challenge.v1"
    private let expiryKey = "capture.challengeExpiry.v1"

    var ready: Bool { defaults.bool(forKey: verifiedKey) }

    func isConfigured() async -> Bool {
        #if os(iOS)
        if !ready, #available(iOS 18.0, *) {
            // WidgetKit exposes our own control, not imported Shortcuts workflows.
            let controls = try? await ControlCenter.shared.currentControls()
            if controls?.contains(where: { $0.kind == "com.inspirationinbox.inspirationNext.Control.copy" }) == true {
                return true
            }
        }
        #endif
        return ready
    }

    func begin(now: Date = Date()) -> String {
        let text = Self.prefix + UUID().uuidString
        defaults.set(text, forKey: pendingKey)
        defaults.set(now.addingTimeInterval(Self.lifetime), forKey: expiryKey)
        return text
    }

    func confirm(_ text: String, now: Date = Date()) throws {
        guard let expiry = defaults.object(forKey: expiryKey) as? Date,
              now < expiry, expiry.timeIntervalSince(now) <= Self.lifetime,
              defaults.string(forKey: pendingKey) == text else { throw CaptureError.checkExpired }
        verified()
    }

    func verified() {
        defaults.set(true, forKey: verifiedKey)
        defaults.removeObject(forKey: pendingKey)
        defaults.removeObject(forKey: expiryKey)
        Self.onVerified?()
    }

    func reset() {
        defaults.removeObject(forKey: verifiedKey)
        defaults.removeObject(forKey: pendingKey)
        defaults.removeObject(forKey: expiryKey)
    }
}

/// A valid local credential is sufficient, without a network probe. A locked
/// Keychain may defer delivery only for a previously paired installation.
enum CapturePairing {
    static let pairedKey = "capture.hasLocalPairing.v1"
    static func device(previouslyPaired: Bool = UserDefaults.standard.bool(forKey: pairedKey),
                       read: () throws -> String? = { try DeviceKeychain().read() }) throws -> PendingSync.Device? {
        do {
            guard let value = try read(), let device = try? PendingSync.Device(credential: value)
            else { throw CaptureError.pairingRequired }
            return device
        } catch is DeviceKeychain.Failure {
            guard previouslyPaired else { throw CaptureError.pairingLocked }
            return nil
        }
    }
}

/// A failed write must never return an IntentResult. If the app cannot
/// deliver its own explanation, preserve the actionable Shortcuts error.
enum CaptureFailure {
    static func finish(_ error: Error) async throws -> Never {
        if error is CancellationError { throw error }
        let reason = (error as? CaptureError) ?? .cannotSave
        #if os(iOS)
        try await dispatch(reason) { await CaptureFeedback.reportFailure($0) }
        #else
        throw reason
        #endif
    }
    static func dispatch(_ reason: CaptureError,
                         deliver: @Sendable (CaptureError) async -> Bool) async throws -> Never {
        guard await deliver(reason) else { throw reason }
        // The failure has already been presented. A raw CancellationError
        // produces a second, misleading “operation cancelled” banner in
        // Shortcuts. If the host still shows an error, preserve the reason.
        throw NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError,
                      userInfo: [NSLocalizedDescriptionKey: reason.localizedDescription])
    }
}

/// Shortcuts supplies text from Get Clipboard. Never access UIPasteboard in
/// the background, display an input prompt, or send the full clipboard.
/// The identifier stays the same so shortcuts people already built keep working.
struct SaveAndSendInspirationIntent: AppIntent {
    static var title: LocalizedStringResource { "灵感库" }
    static var description: IntentDescription {
        IntentDescription("保存复制的作品链接，并发送到已配对的电脑")
    }
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, macOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    // Optional by design. Missing text should yield a useful status instead of
    // asking the person to type into Control Center.
    @Parameter(title: "分享文本", inputConnectionBehavior: .connectToPreviousIntentResult)
    var text: String?

    static var parameterSummary: some ParameterSummary {
        Summary("灵感库 \(\.$text)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let message: String
        do { message = try await Self.save(text: text) }
        catch { try await CaptureFailure.finish(error) }
        #if os(iOS)
        await CaptureFeedback.completed(message)
        #endif
        // Preserve the value for downstream actions. Do not ask Shortcuts
        // to display a modal result or wait for the person to tap Done.
        return .result(value: message)
    }

    static func save(text: String?, backgroundShortcut: Bool = true) async throws -> String {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CaptureError.emptyClipboard
        }
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true) else { throw CaptureError.cannotSave }
        return try await Self.captureAndSend(text: text, support: support, onSaved: {
            #if os(iOS)
            if backgroundShortcut { CaptureShortcutCheck.current.verified() }
            CaptureFeedback.didSave()
            #endif
        }, backgroundShortcut: backgroundShortcut) {
            try DeviceKeychain().read()
        }
    }

    static func captureAndSend(text: String, support: URL,
                               onSaved: @MainActor @Sendable () -> Void = {},
                               backgroundShortcut: Bool = true,
                               previouslyPaired: Bool = UserDefaults.standard.bool(forKey: CapturePairing.pairedKey),
                               verify: @MainActor @Sendable (String) throws -> Void = { try CaptureShortcutCheck.current.confirm($0) },
                               readCredential: @Sendable () throws -> String?) async throws -> String {
        if text.hasPrefix(CaptureShortcutCheck.prefix) {
            guard backgroundShortcut else { throw CaptureError.backgroundShortcutRequired }
            guard try CapturePairing.device(previouslyPaired: previouslyPaired, read: readCredential) != nil
            else { throw CaptureError.pairingLocked }
            try await verify(text)
            return "快捷收藏验证成功"
        }
        let entry = try Capture(text: text)
        let device = try CapturePairing.device(previouslyPaired: previouslyPaired, read: readCredential)
        // A sleeping computer must not delay a local write. Only notify the
        // importer once the complete entry is readable.
        let saved = try entry.save(in: support.appendingPathComponent("Inbox", isDirectory: true))
        await onSaved()
        do {
            try Task.checkCancellation()
            guard let device else { return "已保存，请解锁后同步" }
            let sync = PendingSync(device: device, support: support)
            let status = try await sync.run(only: saved)
            if status.hasPrefix("已入库") {
                _ = try? await sync.retryPending(afterCapture: true)
            }
            return status
        } catch let error as PendingSync.Failure {
            switch error {
            case .invalidDevice, .changedIdentity, .rejected: return "已保存，请检查配对"
            case .offline: return "已保存到手机，等待同步"
            case .unconfirmed: return "已保存，电脑没有确认接收"
            case .localStorage: return "已保存，请检查手机可用空间"
            }
        } catch {
            return "已保存到手机，等待同步"
        }
    }
}

/// Lists the capture action in Shortcuts and Spotlight without the person
/// building a shortcut first. Run this way there is no previous Get Clipboard
/// step, so the action returns its "copy a link first" hint; the installable
/// two-step shortcut in tool/ios/shortcut covers the clipboard case.
struct InspirationShortcuts: AppShortcutsProvider {
    static var shortTitle: LocalizedStringResource { "灵感库" }

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SaveAndSendInspirationIntent(),
            phrases: [
                "用\(.applicationName)收藏",
                "\(.applicationName)",
                "收藏到\(.applicationName)",
            ],
            shortTitle: "灵感库",
            // The two-step clipboard shortcut has its own signed icon.
            systemImageName: "wand.and.stars"
        )
    }
}

/// This intent works without a Flutter scene. It only submits small entries.
struct SyncPendingIntent: AppIntent {
    static var title: LocalizedStringResource { "同步待处理收藏" }
    static var openAppWhenRun: Bool { false }

    /// True means no additional background wake is needed. A missing or
    /// revoked pairing must be fixed by the user, not retried on a timer.
    static func retryPending(support: URL? = nil,
                             readCredential: @Sendable () throws -> String? = { try DeviceKeychain().read() }) async -> Bool {
        do {
            guard let credential = try readCredential() else { return true }
            let device = try PendingSync.Device(credential: credential)
            let root = try support ?? FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: false)
            return try await PendingSync(device: device, support: root).retryPending()
        } catch PendingSync.Failure.invalidDevice {
            return true
        } catch {
            return false
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let message: String
        do {
            let credential = try DeviceKeychain().read()
            if let credential {
                let device = try PendingSync.Device(credential: credential)
                let root = try FileManager.default.url(for: .applicationSupportDirectory,
                    in: .userDomainMask, appropriateFor: nil, create: true)
                message = try await PendingSync(device: device, support: root).run()
            } else {
                message = "请先打开灵感库，扫描电脑上的二维码完成配对。"
            }
        } catch is DeviceKeychain.Failure {
            message = "无法读取配对凭据，请先解锁手机后重试。"
        } catch let error as PendingSync.Failure {
            message = error.message
        } catch {
            message = "同步中断，已保存的收藏仍在本地，请稍后打开灵感库重试。"
        }
        return .result(value: message)
    }
}
