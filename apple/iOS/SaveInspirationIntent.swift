import AppIntents
import Foundation
import InspirationCapture

/// Add to the iOS Runner app target so Shortcuts discovers the action without a widget.
@available(iOS 16.0, macOS 13.0, *)
struct SaveInspirationIntent: AppIntent {
    static var title: LocalizedStringResource { "收藏到灵感库" }
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "分享文本")
    var text: String

    @Parameter(title: "批注")
    var note: String?

    static var parameterSummary: some ParameterSummary {
        Summary("收藏 \(\.$text)") { \.$note }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        do {
            // Older workflows used the local-only action with a note. Verify
            // them without changing how ordinary captures retain their notes.
            if text.hasPrefix(CaptureShortcutCheck.prefix) {
                return .result(value: try await SaveAndSendInspirationIntent.save(text: text))
            }
            try save()
        }
        catch { try await CaptureFailure.finish(error) }
        #if os(iOS)
        await CaptureFeedback.didSave()
        await CaptureSound.play()
        #endif
        return .result(value: "已存到本机，等待同步。")
    }

    private func save() throws {
        let entry = try Capture(text: text, note: note ?? "")
        _ = try CapturePairing.device()
        let root = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        try entry.save(in: root.appendingPathComponent("Inbox", isDirectory: true))
    }
}
