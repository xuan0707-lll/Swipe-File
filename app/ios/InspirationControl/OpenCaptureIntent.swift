import AppIntents

@available(iOS 18, *)
enum CaptureDestination: String, AppEnum {
    case clipboard
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "收藏方式")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .clipboard: "粘贴作品链接"
    ]
}

/// The extension only declares the control. The main app handles the explicit
/// paste request in a foreground scene; the extension never sees the clipboard,
/// library or credentials. No shared container, URL scheme or special entitlement.
@available(iOS 18, *)
struct OpenCaptureIntent: OpenIntent {
    static var title: LocalizedStringResource { "灵感库" }
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    static var openAppWhenRun: Bool { true }
    @available(iOS 26, *)
    static var supportedModes: IntentModes { .foreground }
    #if compiler(>=6.4)
    @available(iOS 27, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    #endif

    @Parameter(title: "收藏方式", default: .clipboard)
    var target: CaptureDestination

    @MainActor
    func perform() async throws -> some IntentResult {
        try await saveFromControl()
        return .result()
    }

    @MainActor
    private func saveFromControl() async throws {
        #if INSPIRATION_CONTROL_EXTENSION
        // Only the foreground app has access to the user's inbox.
        throw CancellationError()
        #else
        try await CaptureFeedback.pasteFromControl()
        #endif
    }
}
