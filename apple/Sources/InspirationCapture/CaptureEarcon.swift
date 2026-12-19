import Foundation

/// Decides whether a capture status earns the success earcon.
/// One sound for every outcome where the link is already stored on the phone
/// ("已入库…" or "已保存…"); silence when nothing was saved.
public enum CaptureEarcon {
    /// Bundle resource name of the chosen sound (Kenney "confirmation_002", CC0).
    public static let resource = "capture"
    public static let fileExtension = "caf"

    public static func plays(for message: String) -> Bool {
        message.hasPrefix("已入库") || message.hasPrefix("已保存")
    }
}
