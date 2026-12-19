import Foundation
import Darwin

public enum DiscoveryError: Error, Equatable, Sendable {
    case invalidFingerprint
    case invalidPort
    case invalidTimeout
    case alreadyActive
    case network(Int)
    case timedOut
    case cancelled
}

/// Plain addresses only. No code, authentication token, or certificate is
/// ever taken from Bonjour. Always connect with the original transport pin.
public struct Endpoint: Hashable, Sendable, Encodable {
    public let host: String
    public let port: Int

    fileprivate init?(socket data: Data, port: Int) {
        guard (1...65535).contains(port),
              data.count == MemoryLayout<sockaddr_in>.size ||
              data.count == MemoryLayout<sockaddr_in6>.size else { return nil }

        var storage = sockaddr_storage()
        _ = withUnsafeMutableBytes(of: &storage) { data.copyBytes(to: $0) }
        guard storage.ss_len == data.count else { return nil }
        switch Int32(storage.ss_family) {
        case AF_INET:
            guard data.count == MemoryLayout<sockaddr_in>.size else { return nil }
            let address = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
            let ip = UInt32(bigEndian: address.sin_addr.s_addr)
            guard ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8 else { return nil }
        case AF_INET6:
            guard data.count == MemoryLayout<sockaddr_in6>.size else { return nil }
            var address = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in6.self) }
            let first = withUnsafeBytes(of: &address.sin6_addr) { $0[0] }
            guard first & 0xfe == 0xfc else { return nil }
        default:
            return nil
        }
        var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = withUnsafePointer(to: &storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, socklen_t(data.count), &name, socklen_t(NI_MAXHOST),
                            nil, 0, NI_NUMERICHOST)
            }
        }
        guard result == 0 else { return nil }
        self.host = name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        self.port = port
    }
}

public struct PairedInbox: Sendable {
    public static let serviceType = "_inspire-inbox._tcp."
    public static let domain = "local."
    public let serviceName: String

    /// Use the lowercase hex SHA-256 of the certificate's DER encoding.
    /// Only a public routing hint is advertised, never the credentials.
    public init(fingerprint: String) throws {
        guard fingerprint.utf8.count == 64,
              fingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw DiscoveryError.invalidFingerprint }
        serviceName = "Inbox-" + fingerprint.prefix(20)
    }

    func matches(name: String, type: String, domain: String) -> Bool {
        func absolute(_ label: String) -> String {
            label.hasSuffix(".") ? label : label + "."
        }
        return name == serviceName && absolute(type) == Self.serviceType && absolute(domain) == Self.domain
    }

    func candidates(_ data: [Data], port: Int) -> [Endpoint] {
        var seen = Set<Endpoint>()
        return data.compactMap { Endpoint(socket: $0, port: port) }.filter { seen.insert($0).inserted }
    }
}

/// NetService advertises an *existing* HTTPS socket. It never binds a second
/// listener or accepts network traffic. Keep this object until stop().
@MainActor
public final class InboxAdvertisement: NSObject, @preconcurrency NetServiceDelegate {
    private var published: NetService?
    private var failure: ((DiscoveryError) -> Void)?

    public func start(
        server: PairedInbox,
        port: Int,
        onFailure: @escaping (DiscoveryError) -> Void
    ) throws {
        guard published == nil else { throw DiscoveryError.alreadyActive }
        guard (1...65535).contains(port) else { throw DiscoveryError.invalidPort }
        let service = NetService(domain: PairedInbox.domain, type: PairedInbox.serviceType,
                                 name: server.serviceName, port: Int32(port))
        published = service
        failure = onFailure
        service.delegate = self
        service.publish(options: .noAutoRename)
    }

    public func stop() {
        published?.delegate = nil
        published?.stop()
        published = nil
        failure = nil
    }

    public func netService(_ sender: NetService, didNotPublish errors: [String: NSNumber]) {
        guard published === sender else { return }
        let callback = failure
        stop()
        callback?(.network(errors[NetService.errorCode]?.intValue ?? -1))
    }

    isolated deinit { stop() }
}

/// A single bounded search. The caller may try multiple private addresses
/// if the desktop has more than one network interface.
@MainActor
public final class InboxBrowser: NSObject, @preconcurrency NetServiceBrowserDelegate,
                                 @preconcurrency NetServiceDelegate {
    private var browser: NetServiceBrowser?
    private var resolving: NetService?
    private var target: PairedInbox?
    private var timer: Task<Void, Never>?
    private var settle: Task<Void, Never>?
    private var addresses = [Endpoint]()
    private var callback: ((Result<[Endpoint], DiscoveryError>) -> Void)?

    public func start(
        target: PairedInbox,
        seconds: Int = 5,
        completion: @escaping (Result<[Endpoint], DiscoveryError>) -> Void
    ) throws {
        guard browser == nil else { throw DiscoveryError.alreadyActive }
        guard (1...30).contains(seconds) else { throw DiscoveryError.invalidTimeout }
        self.target = target
        callback = completion
        let browser = NetServiceBrowser()
        self.browser = browser
        browser.delegate = self
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.finishSearch(or: .timedOut)
        }
        browser.searchForServices(ofType: PairedInbox.serviceType, inDomain: PairedInbox.domain)
    }

    public func cancel() { finish(.failure(.cancelled)) }

    private func finishSearch(or error: DiscoveryError) {
        finish(addresses.isEmpty ? .failure(error) : .success(addresses))
    }

    private func finish(_ result: Result<[Endpoint], DiscoveryError>) {
        let completion = callback
        cleanup()
        completion?(result)
    }

    private func cleanup() {
        callback = nil
        target = nil
        timer?.cancel()
        timer = nil
        settle?.cancel()
        settle = nil
        addresses.removeAll()
        browser?.delegate = nil
        browser?.stop()
        browser = nil
        resolving?.delegate = nil
        resolving?.stop()
        resolving = nil
    }

    public func netServiceBrowser(_ sender: NetServiceBrowser,
                                  didFind service: NetService, moreComing: Bool) {
        guard sender === browser, resolving == nil,
              target?.matches(name: service.name, type: service.type,
                              domain: service.domain) == true else { return }
        resolving = service
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    public func netServiceBrowser(_ sender: NetServiceBrowser,
                                  didRemove service: NetService, moreComing: Bool) {
        guard sender === browser, let current = resolving,
              service.name == current.name, service.domain == current.domain else { return }
        current.delegate = nil
        current.stop()
        resolving = nil
        settle?.cancel()
        settle = nil
        addresses.removeAll()
    }

    public func netServiceBrowser(_ sender: NetServiceBrowser, didNotSearch errors: [String: NSNumber]) {
        guard sender === browser else { return }
        finish(.failure(.network(errors[NetService.errorCode]?.intValue ?? -1)))
    }

    public func netService(_ sender: NetService, didNotResolve errors: [String: NSNumber]) {
        guard sender === resolving else { return }
        finishSearch(or: .network(errors[NetService.errorCode]?.intValue ?? -1))
    }

    public func netServiceDidResolveAddress(_ sender: NetService) {
        guard sender === resolving, let target else { return }
        let endpoints = target.candidates(sender.addresses ?? [], port: sender.port)
        // IPv4 and IPv6 information may arrive in separate callbacks.
        for endpoint in endpoints where !addresses.contains(endpoint) {
            addresses.append(endpoint)
        }
        guard !addresses.isEmpty, settle == nil else { return }
        settle = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.finishSearch(or: .timedOut)
        }
    }

    isolated deinit { cleanup() }
}
