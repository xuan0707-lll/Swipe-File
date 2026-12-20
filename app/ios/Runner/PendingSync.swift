import CryptoKit
import Darwin
import Foundation
import Security
import os

/// A pending item is immutable. A receipt is only a hint to skip later Shortcut
/// runs. Flutter still imports the original JSON and fetches the actual note.
struct PendingSync {
    enum Failure: Error {
        case invalidDevice, rejected, unconfirmed, offline, changedIdentity, localStorage

        var message: String {
            switch self {
            case .invalidDevice: return "请先打开灵感库，重新扫码配对。"
            case .rejected: return "电脑已拒绝配对凭据，请重新扫码。"
            case .unconfirmed: return "电脑没有确认这条收藏，打开灵感库后可重试。"
            case .offline: return "暂时连不上电脑，请检查局域网权限、电脑网络和接收开关。"
            case .changedIdentity: return "无法核对电脑证书，请在灵感库中确认设备。"
            case .localStorage: return "未能记录回执，下次将按原编号重试。"
            }
        }
    }

    struct Device: Decodable, Sendable {
        let v: Int
        let id, key, host, sha256: String
        let port: Int

        init(credential: String) throws {
            guard let device = try? JSONDecoder().decode(Self.self, from: Data(credential.utf8)),
                  device.v == 1, (1...65535).contains(device.port),
                  Self.hex(device.id, count: 32), Self.hex(device.key, count: 64),
                  Self.hex(device.sha256, count: 64), Self.isPrivate(device.host)
            else { throw Failure.invalidDevice }
            self = device
        }

        private static func hex(_ s: String, count: Int) -> Bool {
            s.utf8.count == count && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }

        private static func isPrivate(_ host: String) -> Bool {
            guard !host.utf8.contains(0) else { return false }
            var ip = in_addr()
            if inet_pton(AF_INET, host, &ip) == 1 {
                let bits = UInt32(bigEndian: ip.s_addr)
                #if os(macOS)
                if bits == 0x7f000001 { return true } // Standalone loopback check.
                #endif
                return bits >> 24 == 10 || bits >> 20 == 0xac1 || bits >> 16 == 0xc0a8
            }
            var v6 = in6_addr()
            guard inet_pton(AF_INET6, host, &v6) == 1 else { return false }
            return withUnsafeBytes(of: &v6) { $0[0] & 0xfe == 0xfc }
        }
    }

    private struct Entry: Codable {
        let version: Int
        let id, url, note, createdAt: String
    }
    private struct Packet: Encodable {
        let v = 1
        let op = "submit"
        let entry: Entry
    }
    struct Reply: Decodable {
        enum Phase: String, Decodable { case queued, ready, retry }
        let id: String
        let phase: Phase
        let progress: String?
        let exhausted: Bool?

        var message: String {
            switch phase {
            case .queued:
                // The receiver keeps the durable job queued while it runs and
                // includes progress only if a worker actually claimed this ID.
                let active = progress?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                return active ? "已入库，正在转写" : "已入库，正在排队"
            case .ready: return "已入库，文案已生成"
            case .retry:
                return exhausted == true ? "已入库，请查看“待处理”" : "已入库，等待重试"
            }
        }
    }

    private let device: Device
    private let inbox, receipts: URL

    init(device: Device, support: URL) {
        self.device = device
        inbox = support.appendingPathComponent("Inbox", isDirectory: true)
        receipts = support.appendingPathComponent("InboxReceipts", isDirectory: true)
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func run(only saved: URL? = nil) async throws -> String {
        try await transfer(only: saved).message
    }

    /// A successful current submission is proof that the computer is awake.
    /// Use a short window to catch up without blocking the new capture on a
    /// large backlog. System-scheduled retries get the normal batch budget.
    func retryPending(afterCapture: Bool = false) async throws -> Bool {
        try await transfer(only: nil, catchUp: afterCapture).finished
    }

    private func transfer(only saved: URL?, catchUp: Bool = false) async throws
        -> (message: String, finished: Bool) {
        let files = FileManager.default
        guard files.fileExists(atPath: inbox.path) else {
            if saved != nil { throw Failure.unconfirmed }
            return ("没有待提交的收藏。", true)
        }
        guard try inbox.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
        else { throw Failure.localStorage }
        try files.createDirectory(at: receipts, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        guard try receipts.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
        else { throw Failure.localStorage }
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        let entries: [URL]
        if let saved {
            guard saved.isFileURL, saved.pathExtension == "json",
                  saved.deletingLastPathComponent().standardizedFileURL == inbox.standardizedFileURL
            else { throw Failure.unconfirmed }
            entries = [saved]
        } else {
            entries = try files.contentsOfDirectory(at: inbox, includingPropertiesForKeys: Array(keys),
                                                    options: [.skipsHiddenFiles])
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.allowsCellularAccess = false
        configuration.timeoutIntervalForRequest = catchUp ? 2 : 5
        configuration.timeoutIntervalForResource = catchUp ? 2 : 6
        let session = URLSession(configuration: configuration, delegate: PinnedPeer(device), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let deadline = ContinuousClock.now.advanced(by: catchUp ? .milliseconds(1500) : .seconds(10))
        let limit = catchUp ? 8 : 25
        var sent = 0
        var skipped = 0
        var tasks: [(Entry, URL, Data)] = []
        for file in entries where file.pathExtension == "json" {
            try Task.checkCancellation()
            guard let attrs = try? file.resourceValues(forKeys: keys),
                  attrs.isSymbolicLink == false, attrs.isRegularFile == true,
                  let size = attrs.fileSize, size <= 65536,
                  let raw = try? Data(contentsOf: file),
                  let item = try? JSONDecoder().decode(Entry.self, from: raw),
                  item.version == 1, UUID(uuidString: item.id)?.uuidString.lowercased() == item.id,
                  file.lastPathComponent == item.id + ".json",
                  item.url.hasPrefix("https://"), item.url.utf8.count <= 4096, item.note.utf8.count <= 4096
            else {
                if saved != nil { throw Failure.unconfirmed }
                skipped += 1
                continue
            }
            let receipt = receipts.appendingPathComponent(item.id + ".ack")
            let marker = Data((device.id + "." + device.sha256 + "." + Self.digest(raw)).utf8)
            if (try? Data(contentsOf: receipt)) == marker {
                if saved != nil { return ("已入库", true) }
                continue
            }
            tasks.append((item, receipt, marker))
        }
        tasks.sort { $0.0.createdAt < $1.0.createdAt }
        for (item, receipt, marker) in tasks {
            try Task.checkCancellation()
            // The phone may have moved this entry to the trash while an
            // earlier request was in flight. Do not send the cached copy.
            let original = inbox.appendingPathComponent(item.id + ".json")
            guard files.fileExists(atPath: original.path) else {
                if saved != nil { return ("已跳过，找不到这条收藏", true) }
                continue
            }
            if sent >= limit || ContinuousClock.now >= deadline {
                return ("已提交 \(sent) 条，其余收藏仍在手机上，稍后可继续同步。", false)
            }
            do {
                let reply = try await submit(item, using: session)
                do { try marker.write(to: receipt, options: [.atomic]) }
                catch {
                    // The receiver has already committed this ID. A lost local
                    // receipt only causes a safe re-submit of the same ID.
                    if saved != nil { return (reply.message, false) }
                    throw Failure.localStorage
                }
                if saved != nil { return (reply.message, true) }
                sent += 1
            } catch let error as Failure {
                if saved != nil { throw error }
                let stop = error == .rejected || error == .invalidDevice || error == .changedIdentity
                return ("已提交 \(sent) 条，收藏仍保存在手机上。\(error.message)", stop)
            }
        }
        if skipped > 0 { return ("已提交 \(sent) 条，另有 \(skipped) 条无法读取，原件已保留。", true) }
        return (sent == 0 ? "没有待提交的收藏。" : "电脑已接收 \(sent) 条收藏，打开灵感库后可取回文案。", true)
    }

    private func submit(_ entry: Entry, using session: URLSession) async throws -> Reply {
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = device.host.contains(":") ? "[\(device.host)]" : device.host
        endpoint.port = device.port
        endpoint.path = "/sync"
        guard let url = endpoint.url else { throw Failure.invalidDevice }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(Packet(entry: entry))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(device.id).\(device.key)", forHTTPHeaderField: "Authorization")
        do {
            guard let delegate = session.delegate as? PinnedPeer else { throw Failure.changedIdentity }
            let (body, response) = try await session.bytes(for: request, delegate: delegate)
            guard let http = response as? HTTPURLResponse else { throw Failure.unconfirmed }
            if http.statusCode == 401 || http.statusCode == 403 { throw Failure.rejected }
            guard http.statusCode == 200, http.expectedContentLength <= 8192 else { throw Failure.unconfirmed }
            var bytes = Data()
            for try await byte in body {
                guard bytes.count < 8192 else { throw Failure.unconfirmed }
                bytes.append(byte)
            }
            guard let reply = try? JSONDecoder().decode(Reply.self, from: bytes),
                  reply.id == entry.id
            else { throw Failure.unconfirmed }
            return reply
        } catch let error as URLError {
            throw Self.connectionFailure(error.code, pinRejected: (session.delegate as? PinnedPeer)?.rejected == true)
        } catch is CancellationError {
            throw Failure.offline
        }
    }

    static func connectionFailure(_ code: URLError.Code, pinRejected: Bool) -> Failure {
        if pinRejected { return .changedIdentity }
        switch code {
        case .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return .changedIdentity
        default: return .offline
        }
    }
}

/// This connection uses the same certificate identity as InboxClient.
/// Never trust a discovery result, follow redirects or update a pin over the LAN.
private final class PinnedPeer: NSObject, URLSessionTaskDelegate {
    private let device: PendingSync.Device
    private let rejection = OSAllocatedUnfairLock(initialState: false)
    var rejected: Bool { rejection.withLock { $0 } }

    init(_ device: PendingSync.Device) { self.device = device }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.port == device.port,
              let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first, PendingSync.digest(SecCertificateCopyData(leaf) as Data) == device.sha256,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil)
        else {
            rejection.withLock { $0 = true }
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        if #available(iOS 18.0, macOS 15.0, *) {
            guard let start = SecCertificateCopyNotValidBeforeDate(leaf) as Date?,
                  let end = SecCertificateCopyNotValidAfterDate(leaf) as Date?,
                  start <= Date(), Date() < end
            else {
                rejection.withLock { $0 = true }
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
