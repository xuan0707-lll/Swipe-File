import Foundation

// Reads synthetic test data from a temporary directory. No access to the Keychain.
@main enum CheckPendingSync {
    static func main() async throws {
        let credential = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        let device = try PendingSync.Device(credential: credential)
        let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let message = try await PendingSync(device: device, support: base).run()
        print(message)
    }
}
