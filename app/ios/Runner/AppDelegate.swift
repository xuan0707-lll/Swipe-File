import BackgroundTasks
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var inspirationNative: InspirationNative?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    PendingRefresh.register()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    inspirationNative = InspirationNative(messenger: engineBridge.applicationRegistrar.messenger())
  }
}

/// A capture is already durable before this request. Background refresh is
/// discretionary, so a denied or expired request never consumes the entry.
@MainActor
private enum PendingRefresh {
  // Personal signing can suffix the bundle ID after Xcode has expanded Info.plist.
  // Always register the actual background identifier allowed by the installed app.
  private static let identifier =
    (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?
      .first(where: { $0.hasSuffix(".pending-sync") })
    ?? (Bundle.main.bundleIdentifier ?? "com.inspirationinbox.inspirationNext") + ".pending-sync"

  static func register() {
    let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
      guard let refresh = task as? BGAppRefreshTask else {
        task.setTaskCompleted(success: false)
        return
      }
      let worker = Task { @MainActor in
        let finished = await SyncPendingIntent.retryPending()
        let success = finished && !Task.isCancelled
        if !success { schedule(after: 15 * 60) }
        refresh.setTaskCompleted(success: success)
      }
      refresh.expirationHandler = { worker.cancel() }
    }
    if registered {
      CaptureFeedback.schedulePendingSync = { schedule(after: 60) }
    }
  }

  private static func schedule(after delay: TimeInterval) {
    // Submitting the same identifier coalesces a burst of offline captures.
    let request = BGAppRefreshTaskRequest(identifier: identifier)
    request.earliestBeginDate = Date(timeIntervalSinceNow: delay)
    try? BGTaskScheduler.shared.submit(request)
  }
}
