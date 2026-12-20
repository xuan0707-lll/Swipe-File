import Foundation
import AppIntents
import InspirationCapture
import os

/// CLI harness for the actual action. No real Keychain, device, or clipboard access.
@main enum OneTapCheck {
    static func main() async throws {
        let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        let support = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let inbox = support.appendingPathComponent("Inbox", isDirectory: true)
        let previous = try Set(FileManager.default.contentsOfDirectory(atPath: inbox.path))
        let text = CommandLine.arguments[2]
        if text == "--metadata" {
            precondition(PendingSync.connectionFailure(.cancelled, pinRejected: false) == .offline)
            precondition(PendingSync.connectionFailure(.cancelled, pinRejected: true) == .changedIdentity)
            precondition(PendingSync.connectionFailure(.serverCertificateUntrusted, pinRejected: false) == .changedIdentity)
            precondition(CaptureError.activationTimeout.localizedDescription != CaptureError.emptyClipboard.localizedDescription)
            do {
                try await CaptureFailure.dispatch(.noSupportedLink) { _ in true }
            } catch let reported as NSError {
                precondition(reported.domain == NSCocoaErrorDomain && reported.code == NSUserCancelledError)
                precondition(reported.localizedDescription == CaptureError.noSupportedLink.localizedDescription)
            }
            do {
                try await CaptureFailure.dispatch(.cannotSave) { _ in false }
            } catch CaptureError.cannotSave {} // no silent loss when alerts are disabled
            let description = String(localized: SaveAndSendInspirationIntent.description.descriptionText)
            print(String(localized: SaveAndSendInspirationIntent.title))
            print(description)
            if #available(macOS 26.0, *) {
                precondition(SaveAndSendInspirationIntent.supportedModes == .background)
            }
            print(SaveAndSendInspirationIntent.openAppWhenRun)
            return
        }
        if text == "--retry" {
            let finished = await SyncPendingIntent.retryPending(support: support) {
                input.isEmpty ? nil : input
            }
            print(finished ? "done" : "retry")
            return
        }
        if text == "--verify" {
            let suite = "inspiration.verify." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let state = CaptureShortcutCheck(defaults: defaults)
            precondition(!state.ready)
            do {
                _ = try await SaveAndSendInspirationIntent.captureAndSend(
                    text: "灵感库快捷收藏验证 old", support: support,
                    onSaved: { preconditionFailure("an obsolete test string must not create a note") }
                ) { input }
                preconditionFailure("invalid content accepted")
            } catch CaptureError.noSupportedLink {}
            precondition(!state.ready)
            state.verified()
            precondition(CaptureShortcutCheck(defaults: defaults).ready)
            state.reset()
            precondition(!state.ready)
            print("no-pasteboard")
            return
        }
        if text == "--blocked" {
            let blocked = support.appendingPathComponent("blocked")
            try Data("existing".utf8).write(to: blocked)
            do {
                _ = try await SaveAndSendInspirationIntent.captureAndSend(
                    text: "https://b23.tv/blocked", support: blocked,
                    onSaved: { preconditionFailure("Do not notify Flutter when saving fails") }
                ) { input }
                print("unexpected-success")
            } catch CaptureError.cannotSave {
                print("cannot-save")
            }
            return
        }
        if text.isEmpty || text == "任意文字" {
            let action = SaveAndSendInspirationIntent()
            action.text = text.isEmpty ? nil : text
            do {
                _ = try await action.perform()
                print("unexpected-success")
            } catch {
                print("failure: \(error.localizedDescription)")
            }
            return
        }
        do {
            let notified = OSAllocatedUnfairLock(initialState: false)
            let result = try await SaveAndSendInspirationIntent.captureAndSend(text: text, support: support, onSaved: {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: inbox.path)) ?? []
                let fresh = Set(names).subtracting(previous)
                guard fresh.count == 1, let name = fresh.first,
                      let bytes = try? Data(contentsOf: inbox.appendingPathComponent(name)),
                      let item = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                      let id = item["id"] as? String, name == id + ".json",
                      let url = item["url"] as? String, url.hasPrefix("https://")
                else { preconditionFailure("The importer must see the complete entry before notification") }
                notified.withLock { flag in
                    precondition(!flag, "A capture can refresh Flutter only once")
                    flag = true
                }
            }, previouslyPaired: input == "locked") {
                precondition(!notified.withLock { $0 }, "Validate local pairing before importing")
                if input == "locked" { throw DeviceKeychain.Failure(status: -25308) }
                return input.isEmpty ? nil : input
            }
            precondition(notified.withLock { $0 })
            print(result)
        } catch CaptureError.pairingRequired {
            print("pair-first")
        } catch CaptureError.noSupportedLink {
            print("invalid")
        }
    }
}
