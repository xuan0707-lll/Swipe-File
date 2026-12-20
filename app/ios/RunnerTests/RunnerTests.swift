import AppIntents
import Foundation
import InspirationCapture
import UserNotifications
import XCTest
@testable import Runner

/// These tests use a new, private directory on every invocation. No real
/// clipboard, credentials, camera permissions or local network are needed.
final class RunnerTests: XCTestCase {
    func testShortcutIdentityUsesInstalledBundleBeforeBuildTeam() {
        let base = "com.inspirationinbox.inspirationNext"
        let personal = base + ".TEST123456"
        XCTAssertEqual(CaptureShortcut.identity(bundle: personal, buildTeam: "XCODE12345"),
                       ["bundle": personal, "team": "TEST123456"])
        XCTAssertEqual(CaptureShortcut.identity(bundle: base, buildTeam: "XCODE12345"),
                       ["bundle": base, "team": "XCODE12345"])
        XCTAssertNil(CaptureShortcut.identity(bundle: base, buildTeam: nil))
        XCTAssertNil(CaptureShortcut.identity(bundle: "com.example.test", buildTeam: "XCODE12345"))
        for suffix in ["", "Control", "TEST123456.extra", "test123456", "TEST123456\n", "TEST12345-"] {
            XCTAssertNil(CaptureShortcut.identity(bundle: base + "." + suffix, buildTeam: "XCODE12345"))
            XCTAssertNil(CaptureShortcut.identity(bundle: base, buildTeam: suffix))
        }
    }

    func testShortcutHandoffChecksFileEnvelopeBeforeOpening() {
        XCTAssertFalse(CaptureShortcut.isArchive(Data()))
        XCTAssertFalse(CaptureShortcut.isArchive(Data("bplist00".utf8)))
        var data = Data("AEA1".utf8)
        XCTAssertFalse(CaptureShortcut.isArchive(data))
        data.append(Data(repeating: 0, count: 128 * 1024 - data.count))
        XCTAssertTrue(CaptureShortcut.isArchive(data))
        data.append(0)
        XCTAssertFalse(CaptureShortcut.isArchive(data))
    }

    func testOneTapFeedbackMatchesReceiverState() throws {
        func feedback(_ state: String) throws -> String {
            let payload = Data("{\"id\":\"job\",\(state)}".utf8)
            return try JSONDecoder().decode(PendingSync.Reply.self, from: payload).message
        }
        XCTAssertEqual(try feedback(#""phase":"queued""#), "已入库，正在排队")
        XCTAssertEqual(try feedback(#""phase":"queued","progress":" ""#), "已入库，正在排队")
        XCTAssertEqual(try feedback(#""phase":"queued","progress":"正在读取作品信息""#), "已入库，正在转写")
        XCTAssertEqual(try feedback(#""phase":"ready""#), "已入库，文案已生成")
        XCTAssertEqual(try feedback(#""phase":"retry""#), "已入库，等待重试")
        XCTAssertEqual(try feedback(#""phase":"retry","exhausted":true"#), "已入库，请查看“待处理”")
    }

    func testCaptureActionIsNamedAfterTheAppAndRunsWithoutOpeningIt() throws {
        XCTAssertEqual(String(localized: SaveAndSendInspirationIntent.title), "灵感库")
        let description = String(localized: SaveAndSendInspirationIntent.description.descriptionText)
        XCTAssertFalse(description.isEmpty)
        XCTAssertFalse(description.contains("\u{300C}"))
        XCTAssertLessThanOrEqual(description.count, 30)
        XCTAssertFalse(SaveAndSendInspirationIntent.openAppWhenRun)
        if #available(iOS 26.0, *) {
            XCTAssertEqual(SaveAndSendInspirationIntent.supportedModes, .background)
        }
    }

    func testAppShortcutOffersTheCaptureAction() {
        let shortcuts = InspirationShortcuts.appShortcuts
        XCTAssertEqual(shortcuts.count, 1)
        XCTAssertEqual(String(localized: InspirationShortcuts.shortTitle), "灵感库")
    }

    private func temporarySupport() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func files(in support: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: support.appendingPathComponent("Inbox", isDirectory: true),
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }
    }

    @MainActor
    func testOnlyEnabledBannersSelectTheAppNotification() {
        typealias Alerts = CaptureFeedback.FailureAlerts
        XCTAssertEqual(Alerts(authorization: .notDetermined, alerts: .disabled, style: .none), .request)
        XCTAssertEqual(Alerts(authorization: .denied, alerts: .disabled, style: .none), .settings)
        XCTAssertEqual(Alerts(authorization: .authorized, alerts: .enabled, style: .none), .settings)
        XCTAssertEqual(Alerts(authorization: .authorized, alerts: .disabled, style: .banner), .settings)
        XCTAssertEqual(Alerts(authorization: .authorized, alerts: .enabled, style: .banner), .ready)
        XCTAssertEqual(Alerts(authorization: .authorized, alerts: .enabled, style: .alert), .ready)
    }

    func testMissingOrInvalidClipboardFailsTheShortcut() async throws {
        XCTAssertFalse(SaveAndSendInspirationIntent.openAppWhenRun)
        for text in [nil, "", "   \n", "未复制链接"] as [String?] {
            do {
                _ = try await SaveAndSendInspirationIntent.save(text: text)
                XCTFail("A failed capture must not complete successfully.")
            } catch let error as CaptureError {
                XCTAssertTrue(error.localizedDescription.contains("复制"))
                // Exercise both routes without sending notifications to a tester.
                do {
                    try await CaptureFailure.dispatch(error) { _ in true }
                } catch let reported as NSError {
                    XCTAssertEqual(reported.domain, NSCocoaErrorDomain)
                    XCTAssertEqual(reported.code, NSUserCancelledError)
                    XCTAssertEqual(reported.localizedDescription, error.localizedDescription)
                }
                do {
                    try await CaptureFailure.dispatch(error) { _ in false }
                } catch let reported as CaptureError {
                    XCTAssertEqual(reported.localizedDescription, error.localizedDescription)
                }
            }
        }
    }

    func testUnpairedCaptureCannotBypassSetup() async throws {
        let support = try temporarySupport()
        for value in [nil, "malformed"] as [String?] {
            do {
                _ = try await SaveAndSendInspirationIntent.captureAndSend(
                    text: "https://b23.tv/Example", support: support,
                    onSaved: { XCTFail("Unpaired capture must not be saved") },
                    previouslyPaired: true
                ) { value }
                XCTFail("Missing or malformed credential accepted")
            } catch CaptureError.pairingRequired {}
        }
        do {
            _ = try await SaveAndSendInspirationIntent.captureAndSend(
                text: "https://b23.tv/Example", support: support, previouslyPaired: false
            ) { throw DeviceKeychain.Failure(status: -25308) }
            XCTFail("Locked Keychain should not bypass initial pairing")
        } catch CaptureError.pairingLocked {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: support.path).isEmpty)
    }

    func testPairedButLockedCaptureKeepsOnlyTheSupportedLink() async throws {
        let support = try temporarySupport()
        let status = try await SaveAndSendInspirationIntent.captureAndSend(
            text: "无关的正文 http://xhslink.com/a/Example 复制后打开", support: support,
            previouslyPaired: true
        ) { throw DeviceKeychain.Failure(status: -25308) }
        XCTAssertTrue(status.contains("解锁"))
        let saved = try files(in: support)
        XCTAssertEqual(saved.count, 1)
        let file = try XCTUnwrap(saved.first)
        let bytes = try Data(contentsOf: file)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("无关的正文"))
        let entry = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(entry["url"] as? String, "https://xhslink.com/a/Example")
        XCTAssertEqual(entry["note"] as? String, "")
        XCTAssertEqual(entry["id"] as? String, file.deletingPathExtension().lastPathComponent)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: support.appendingPathComponent("InboxReceipts").path))
    }

    func testSeparateCapturesRemainAvailableAfterKeychainError() async throws {
        let support = try temporarySupport()
        for link in ["https://b23.tv/Example", "https://v.douyin.com/Example/"] {
            let status = try await SaveAndSendInspirationIntent.captureAndSend(
                text: link, support: support, previouslyPaired: true
            ) { throw DeviceKeychain.Failure(status: -25308) }
            XCTAssertTrue(status.contains("解锁"))
        }
        let saved = try files(in: support)
        XCTAssertEqual(Set(saved.map(\.lastPathComponent)).count, 2)
        for file in saved {
            let data = try Data(contentsOf: file)
            XCTAssertNoThrow(try JSONSerialization.jsonObject(with: data))
        }
    }

    func testBadClipboardNeverReadsPairingCredential() async throws {
        let support = try temporarySupport()
        do {
            _ = try await SaveAndSendInspirationIntent.captureAndSend(
                text: "https://b23.tv.example.com/invalid", support: support
            ) {
                XCTFail("Invalid links must be rejected before reading credentials")
                return nil
            }
            XCTFail("Expected the invalid link to be rejected")
        } catch {
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: support.path).isEmpty)
        }
    }

    func testFailedSaveNeverStartsDelivery() async throws {
        let support = try temporarySupport()
        let blocked = support.appendingPathComponent("Inbox")
        let original = Data("existing file".utf8)
        try original.write(to: blocked)
        do {
            _ = try await SaveAndSendInspirationIntent.captureAndSend(
                text: "https://b23.tv/Example", support: support,
                onSaved: { XCTFail("Nothing may be reported before saving") }, previouslyPaired: true
            ) { throw DeviceKeychain.Failure(status: -25308) }
            XCTFail("An inaccessible inbox must not report a successful save")
        } catch CaptureError.cannotSave {
            XCTAssertEqual(try Data(contentsOf: blocked), original)
        }
    }
}
