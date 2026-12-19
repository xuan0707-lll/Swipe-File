import Darwin
import Foundation
import Testing
@testable import InboxDiscovery

private let pin = String(repeating: "0123456789abcdef", count: 4)

private func ipv4(_ text: String) -> Data {
    var socket = sockaddr_in()
    socket.sin_len = UInt8(MemoryLayout.size(ofValue: socket))
    socket.sin_family = sa_family_t(AF_INET)
    precondition(inet_pton(AF_INET, text, &socket.sin_addr) == 1)
    return withUnsafeBytes(of: socket) { Data($0) }
}

private func ipv6(_ text: String) -> Data {
    var socket = sockaddr_in6()
    socket.sin6_len = UInt8(MemoryLayout.size(ofValue: socket))
    socket.sin6_family = sa_family_t(AF_INET6)
    precondition(inet_pton(AF_INET6, text, &socket.sin6_addr) == 1)
    return withUnsafeBytes(of: socket) { Data($0) }
}

@Test func privateServiceIdentity() throws {
    let host = try PairedInbox(fingerprint: pin)
    #expect(host.serviceName == "Inbox-0123456789abcdef0123")
    #expect(host.matches(name: host.serviceName, type: "_inspire-inbox._tcp.", domain: "local."))
    #expect(host.matches(name: host.serviceName, type: "_inspire-inbox._tcp", domain: "local"))
    #expect(!host.matches(name: host.serviceName, type: "_https._tcp.", domain: "local."))
    #expect(!host.matches(name: host.serviceName, type: PairedInbox.serviceType, domain: "invalid."))
    #expect(!host.matches(name: "Inbox-other", type: PairedInbox.serviceType, domain: "local."))
}

@Test func requiresCompleteTrustedPin() {
    for invalid in ["", pin.uppercased(), String(pin.prefix(20)), String(repeating: "z", count: 64)] {
        #expect(throws: DiscoveryError.invalidFingerprint) {
            try PairedInbox(fingerprint: invalid)
        }
    }
}

@Test func privateAddressesOnly() throws {
    let target = try PairedInbox(fingerprint: pin)
    let allowed = ["192.168.1.20", "10.8.2.4", "172.16.0.1", "172.31.1.1"]
    let blocked = ["0.0.0.0", "1.1.1.1", "127.0.0.1", "169.254.1.1", "172.15.0.1",
                   "172.32.0.1", "192.169.1.20", "224.0.0.1"]
    let data = (blocked + allowed + allowed).map(ipv4)
        + ["::", "::1", "fe80::2", "ff02::1", "fd88::1", "fc01::a", "2001:db8::1"].map(ipv6)
    let candidates = target.candidates(data, port: 55555)
    #expect(candidates.map(\.host) == allowed + ["fd88::1", "fc01::a"])
    #expect(candidates.allSatisfy { $0.port == 55555 })
}

@Test func malformedSocketsAndPorts() throws {
    let target = try PairedInbox(fingerprint: pin)
    let valid = ipv4("192.168.1.17")
    var wrongFamily = valid
    wrongFamily[1] = UInt8(AF_INET6)
    var wrongLength = valid
    wrongLength[0] = 10
    let invalid = [Data(), valid.dropLast(), wrongFamily, wrongLength, Data(repeating: 0, count: 4096)]
    #expect(target.candidates(invalid, port: 55555).isEmpty)
    for port in [-1, 0, 65536] {
        #expect(target.candidates([valid], port: port).isEmpty)
    }
}

@Test @MainActor func preconditionsBeforeNetwork() throws {
    let identity = try PairedInbox(fingerprint: pin)
    let advertisement = InboxAdvertisement()
    let browser = InboxBrowser()
    #expect(throws: DiscoveryError.invalidPort) {
        try advertisement.start(server: identity, port: 0) { _ in }
    }
    #expect(throws: DiscoveryError.invalidTimeout) {
        try browser.start(target: identity, seconds: 0) { _ in }
    }
    browser.cancel()
    advertisement.stop()
}
