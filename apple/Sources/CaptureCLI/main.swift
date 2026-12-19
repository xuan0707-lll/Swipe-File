import Foundation
import InspirationCapture

let args = Array(CommandLine.arguments.dropFirst())
func fail(_ message: String) -> Never {
    let output = try! JSONEncoder().encode(["error": message])
    print(String(decoding: output, as: UTF8.self))
    exit(1)
}
guard (3...4).contains(args.count), args[0] == "--output", !args[1].isEmpty else {
    fail("用法：capture-cli --output <独立收件箱目录> <分享文本> [批注]")
}
do {
    let entry = try Capture(text: args[2], note: args.count == 4 ? args[3] : "")
    let bytes = try entry.encoded()
    try entry.save(in: URL(fileURLWithPath: args[1], isDirectory: true))
    print(String(decoding: bytes, as: UTF8.self))
} catch {
    fail(error.localizedDescription)
}
