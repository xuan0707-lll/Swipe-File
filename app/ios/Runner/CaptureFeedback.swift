import AudioToolbox
import InspirationCapture
import UIKit
import UserNotifications

/// Shortcuts owns its system UI (Dynamic Island or progress banner).
/// Only the control that opens this app needs an in-window hint.
@MainActor
enum CaptureFeedback {
    static var onCapture: (() -> Void)?
    static var schedulePendingSync: (() -> Void)?
    private static var banner: CaptureBanner?

    /// The complete, verified file is available before any network wait.
    static func didSave() {
        onCapture?()
        schedulePendingSync?()
    }

    static func completed(_ message: String) async {
        if CaptureEarcon.plays(for: message) { await CaptureSound.play() }
    }

    // A notification may be authorized while banners are turned off.
    // Use the same test both in Settings and when reporting a failed save.
    enum FailureAlerts: String {
        case request, settings, ready

        init(authorization: UNAuthorizationStatus, alerts: UNNotificationSetting, style: UNAlertStyle) {
            if authorization == .notDetermined {
                self = .request
            } else if authorization == .authorized && alerts == .enabled && style != .none {
                self = .ready
            } else {
                self = .settings
            }
        }
    }

    static func failureAlerts() async -> FailureAlerts {
        let status = await UNUserNotificationCenter.current().notificationSettings()
        return FailureAlerts(authorization: status.authorizationStatus,
                             alerts: status.alertSetting, style: status.alertStyle)
    }

    // Only a tap on the notification button may prompt or open Settings.
    static func enableFailureAlerts() async -> Bool {
        switch await failureAlerts() {
        case .ready: return true
        case .request:
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
            return await failureAlerts() == .ready
        case .settings:
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                _ = await UIApplication.shared.open(url)
            }
            return false
        }
    }

    // Shortcuts controls its own execution UI. Only an app-originated local
    // notification carries Runner's AppIcon. Never include clipboard text.
    static func reportFailure(_ reason: CaptureError) async -> Bool {
        let text = reason.localizedDescription
        if activeWindow != nil {
            await showInApp(text)
            return true
        }
        let center = UNUserNotificationCenter.current()
        guard await failureAlerts() == .ready else { return false }
        let content = UNMutableNotificationContent()
        content.title = "未能保存到手机"
        content.body = text
        do {
            // Give the system action time to dismiss its progress UI first.
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
            try await center.add(UNNotificationRequest(identifier: "capture-failed", content: content, trigger: trigger))
            return true
        } catch { return false }
    }

    private static func showInApp(_ message: String) async {
        if let window = activeWindow {
            banner?.dismiss()
            let next = CaptureBanner(text: message, in: window)
            banner = next
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                guard banner === next else { return }
                next.dismiss()
                banner = nil
            }
        }
        await completed(message)
    }

    private static var activeWindow: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.keyWindow != nil }?.keyWindow
    }

    /// Called only by the user-initiated OpenIntent, never at application
    /// launch / resume. Wait briefly for the scene to become active on cold
    /// launch and discard the request if iOS doesn't open the app in time.
    static func pasteFromControl() async throws {
        do {
            let text = try await readOnceWhenActive()
            try Task.checkCancellation()
            let operation = Task { @MainActor in
                try Task.checkCancellation()
                return try await SaveAndSendInspirationIntent.save(text: text, backgroundShortcut: false)
            }
            let lease = BackgroundLease()
            lease.begin(operation)
            defer { lease.finish() }
            let message = try await withTaskCancellationHandler {
                try await operation.value
            } onCancel: { operation.cancel() }
            if !operation.isCancelled { await showInApp(message) }
        } catch {
            try await CaptureFailure.finish(error)
        }
    }

    @MainActor private final class BackgroundLease {
        private var id: UIBackgroundTaskIdentifier = .invalid
        func begin(_ operation: Task<String, Error>) {
            id = UIApplication.shared.beginBackgroundTask(withName: "收藏作品链接") { [weak self] in
                operation.cancel()
                self?.finish()
            }
        }
        func finish() {
            guard id != .invalid else { return }
            let active = id
            id = .invalid
            UIApplication.shared.endBackgroundTask(active)
        }
    }

    private static func readOnceWhenActive() async throws -> String? {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while activeWindow == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(80))
        }
        guard activeWindow != nil else { throw CaptureError.activationTimeout }
        let clipboard = UIPasteboard.general
        if clipboard.hasStrings { return clipboard.string }
        if clipboard.hasURLs { return clipboard.url?.absoluteString }
        return nil
    }
}

/// The capture earcon. A system sound follows the ring/silent switch, so it
/// stays quiet when the phone is muted. The person can turn it off in settings.
@MainActor
enum CaptureSound {
    static let enabledKey = "captureSoundEnabled"
    private static var soundID: SystemSoundID = 0

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static func play() async {
        guard enabled else { return }
        if soundID == 0 {
            guard let url = Bundle.main.url(forResource: CaptureEarcon.resource,
                                            withExtension: CaptureEarcon.fileExtension),
                  AudioServicesCreateSystemSoundID(url as CFURL, &soundID) == noErr
            else { return }
        }
        // A background intent can be suspended right after it returns. Keep it
        // alive until the half-second sound finishes, but never longer than 1 s.
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                await withCheckedContinuation { done in
                    AudioServicesPlaySystemSoundWithCompletion(soundID) { done.resume() }
                }
            }
            group.addTask { try? await Task.sleep(for: .seconds(1)) }
            await group.next()
            group.cancelAll()
        }
    }
}

/// An in-app hint that does not swallow the next tap or take keyboard focus.
@MainActor
private final class CaptureBanner: NSObject, UIGestureRecognizerDelegate {
    private let surface = UIView()
    private lazy var dismissTap = UITapGestureRecognizer(target: self, action: #selector(dismiss))

    init(text: String, in window: UIWindow) {
        super.init()
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.textAlignment = .center
        label.numberOfLines = 0
        surface.isUserInteractionEnabled = false
        surface.layer.cornerRadius = 18
        surface.layer.cornerCurve = .continuous
        surface.backgroundColor = UIColor(white: 0.12, alpha: 0.94)
        let mark = UIImageView(image: UIImage(named: "CaptureMark"))
        mark.layer.cornerRadius = 6
        mark.clipsToBounds = true
        mark.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(mark)
        surface.addSubview(label)
        window.addSubview(surface)
        surface.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        let safe = window.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            surface.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            surface.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32),
            surface.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            label.topAnchor.constraint(equalTo: surface.topAnchor, constant: 10),
            mark.widthAnchor.constraint(equalToConstant: 26),
            mark.heightAnchor.constraint(equalToConstant: 26),
            mark.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 12),
            mark.centerYAnchor.constraint(equalTo: surface.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -18),
            label.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -10),
        ])
        dismissTap.cancelsTouchesInView = false
        dismissTap.delaysTouchesEnded = false
        dismissTap.delegate = self
        window.addGestureRecognizer(dismissTap)
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    @objc func dismiss() {
        dismissTap.view?.removeGestureRecognizer(dismissTap)
        surface.removeFromSuperview()
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
