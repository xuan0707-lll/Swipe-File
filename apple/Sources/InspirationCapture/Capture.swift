import Foundation

public enum CaptureError: Error, LocalizedError, Sendable {
    case activationTimeout, emptyClipboard, inputTooLong, noSupportedLink, noteTooLong, cannotSave
    case pairingRequired, pairingLocked

    public var errorDescription: String? {
        switch self {
        case .pairingRequired: "请先打开灵感库，连接电脑并设置快捷收藏。"
        case .pairingLocked: "暂时无法确认配对，请先解锁手机再试。"
        case .activationTimeout: "灵感库未能及时打开，请解锁手机后再点一次收藏。"
        case .emptyClipboard: "剪贴板中没有分享文字，请先复制作品链接并允许粘贴。"
        case .inputTooLong: "分享内容太长，请只复制链接。"
        case .noSupportedLink: "请复制抖音、B 站、小红书或公众号的 HTTPS 分享链接。"
        case .noteTooLong: "批注太长，请缩短后重试。"
        case .cannotSave: "未能保存到本机，请检查存储空间后重试。"
        }
    }
}

#if canImport(Darwin)
extension CaptureError: CustomLocalizedStringResourceConvertible {
    public var localizedStringResource: LocalizedStringResource { "\(localizedDescription)" }
}
#endif

/// Versioned envelope read by the shared sync layer. Never persist the clipboard text itself.
public struct Capture: Encodable, Equatable, Sendable {
    public let version = 1
    public let id: String
    public let url: String
    public let note: String
    public let createdAt: String

    public init(text: String, note: String = "") throws {
        guard text.utf8.count <= 32768 else { throw CaptureError.inputTooLong }
        guard note.utf8.count <= 4096 else { throw CaptureError.noteTooLong }
        guard let link = try ShareLink.first(in: text) else { throw CaptureError.noSupportedLink }

        id = UUID().uuidString.lowercased()
        url = link
        self.note = note
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        clock.timeZone = TimeZone(secondsFromGMT: 0)
        createdAt = clock.string(from: Date())
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Each invocation writes a different file. Readers only inspect completed *.json files.
    @discardableResult
    public func save(in inbox: URL) throws -> URL {
        guard inbox.isFileURL else { throw CaptureError.cannotSave }
        let output = inbox.appendingPathComponent(id + ".json")
        do {
            try FileManager.default.createDirectory(
                at: inbox, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            guard try inbox.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
            else { throw CaptureError.cannotSave }
            let bytes = try encoded()
            var options: Data.WritingOptions = [.withoutOverwriting]
            #if os(iOS)
            options.insert(.completeFileProtectionUntilFirstUserAuthentication)
            #endif
            // Publish a fully written file without replacing an earlier
            // capture, then verify what the phone's importer can read.
            if !FileManager.default.fileExists(atPath: output.path) {
                let staging = inbox.appendingPathComponent(".\(UUID().uuidString).tmp")
                try bytes.write(to: staging, options: options)
                defer { try? FileManager.default.removeItem(at: staging) }
                let handle = try FileHandle(forWritingTo: staging)
                try handle.synchronize()
                try handle.close()
                try FileManager.default.moveItem(at: staging, to: output)
            }
            let attrs = try output.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard attrs.isRegularFile == true, attrs.isSymbolicLink == false, attrs.fileSize == bytes.count,
                  try Data(contentsOf: output) == bytes else { throw CaptureError.cannotSave }
            return output
        } catch {
            throw CaptureError.cannotSave
        }
    }
}

private enum ShareLink {
    private static let domains = [
        "douyin.com", "iesdouyin.com", "bilibili.com", "b23.tv",
        "xiaohongshu.com", "xhslink.com", "xhslink.cn", "mp.weixin.qq.com"
    ]

    /// Share buttons often copy surrounding Chinese prose and attribution with the URL.
    static func first(in text: String) throws -> String? {
        let candidates = try NSRegularExpression(
            pattern: #"(?<![a-zA-Z0-9+.-])https?://[^\s<>"'，。；、！？）》】」』“”‘’【（《「『…]+"#,
            options: .caseInsensitive)
        for match in candidates.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            var raw = text[range]
            while let end = raw.last, ".,;:!?)]}".contains(end) { raw = raw.dropLast() }
            if let link = validatedURL(raw) { return link }
        }
        return nil
    }

    private static func validatedURL(_ raw: Substring) -> String? {
        guard raw.utf8.count <= 4096, !raw.contains("\\"),
              let separator = raw.range(of: "://") else { return nil }
        let scheme = raw[..<separator.lowerBound].lowercased()
        let rest = raw[separator.upperBound...]
        guard let pathStart = rest.firstIndex(of: "/") else { return nil }
        let host = rest[..<pathStart].lowercased()
        // Some Xiaohongshu and WeChat shares still carry HTTP. Never request or store them in cleartext.
        guard scheme == "https" || (scheme == "http" && ["xhslink.com", "xhslink.cn", "mp.weixin.qq.com"].contains(host)),
              domains.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              host.utf8.count <= 253, host.utf8.allSatisfy({ (97...122).contains($0)
                || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  (1...63).contains($0.utf8.count) && $0.first != "-" && $0.last != "-"
              }) else { return nil }
        let secure = "https://" + host + rest[pathStart...]
        guard let components = URLComponents(string: secure),
              components.host == host, components.path.contains(where: { $0 != "/" }),
              let absolute = components.url?.absoluteString, absolute.utf8.count <= 4096
        else { return nil }
        if host == "mp.weixin.qq.com" || host.hasSuffix(".mp.weixin.qq.com") {
            let path = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
            let short = path.range(of: #"^/s/[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
            if !short {
                guard path == "/s" else { return nil }
                let names = Set((components.queryItems ?? []).compactMap {
                    ($0.value?.isEmpty == false) ? $0.name : nil
                })
                guard names.isSuperset(of: ["__biz", "mid", "sn"]) else { return nil }
            }
        }
        return absolute
    }
}
