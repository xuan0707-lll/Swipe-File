import Foundation
import Vision

let arguments = CommandLine.arguments.dropFirst()
let strict = arguments.first == "--strict"
let headline = arguments.first == "--headline"
let frames = try arguments.dropFirst(strict || headline ? 1 : 0).map { path -> [String] in
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    let handler = VNImageRequestHandler(url: URL(fileURLWithPath: path))
    do {
        try handler.perform([request])
    } catch {
        if strict { throw error }
        return []
    }
    var blocks = request.results ?? []
    if headline {
        // Keep prominent lines in reading order. Ignore small handles and UI labels.
        blocks = blocks.filter { box in
            guard let hit = box.topCandidates(1).first else { return false }
            return box.boundingBox.height >= 0.035 && hit.confidence > 0.24 &&
                hit.string.rangeOfCharacter(from: .letters) != nil &&
                !hit.string.hasPrefix("@") && hit.string.count <= 60
        }
        let largest = blocks.map { $0.boundingBox.height }.max() ?? 0
        blocks = Array(blocks.filter { $0.boundingBox.height >= 0.54 * largest }.prefix(5))
    }
    return blocks.compactMap { $0.topCandidates(1).first?.string }
}
FileHandle.standardOutput.write(try JSONEncoder().encode(frames))
