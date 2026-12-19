import Foundation
import Testing
@testable import InspirationCapture

private func scratch() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("InspirationCapture-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    return directory
}

@Test(arguments: [
    "https://v.douyin.com/Example/",
    "https://www.iesdouyin.com/share/video/123/",
    "https://www.douyin.com/video/56789",
    "https://www.bilibili.com/video/BV1Test?p=3&spm_id_from=abc",
    "https://b23.tv/Example",
    "https://xhslink.com/a/Example",
    "https://xhslink.cn/a/Example",
    "https://www.xiaohongshu.com/explore/0123456789?xsec_token=ab%2B%2F%3D&xsec_source=app_share"
])
func detectsSupportedLink(link: String) throws {
    let capture = try Capture(text: "案例 3.74 📝 「标题」\n（\(link)）。复制后打开")
    #expect(capture.url == link)
    #expect(capture.note == "")
}

@Test(arguments: [
    "https://b23.tv.evil.invalid/foo",
    "https://notb23.tv/foo",
    "http://b23.tv/foo",
    "https://user@b23.tv/foo",
    "https://b23.tv@evil.invalid/foo",
    "https://b23.tv:8443/foo",
    "https://xhslink.cn/",
    "https://www.bilibili.com",
    "https://.b23.tv/hidden",
    "https://foo..b23.tv/hidden",
    "http://other.xhslink.cn/input",
    "http://xhslink.com.evil.invalid/input",
    "https://-host.b23.tv/input",
    "https://b23.tv\\@evil.invalid/foo",
    "https://b23%2Etv/encoded",
    "file:///tmp/example.txt",
    "内容中没有分享地址"
])
func refusesUnsupportedLink(text: String) {
    #expect(throws: CaptureError.noSupportedLink) { try Capture(text: text) }
}

@Test func firstSupportedLinkWins() throws {
    let entry = try Capture(text: "https://example.com/abc https://b23.tv/first https://b23.tv/second")
    #expect(entry.url == "https://b23.tv/first")
}

@Test(arguments: ["xhslink.com", "xhslink.cn"])
func upgradesShortLinks(domain: String) throws {
    let entry = try Capture(text: "这条很有趣 http://\(domain)/a/Short123 复制到小红书打开")
    #expect(entry.url == "https://\(domain)/a/Short123")
}

@Test func normalizesCaseInOriginOnly() throws {
    let entry = try Capture(text: "HTTPS://B23.TV/MixedCase?K=AbC")
    #expect(entry.url == "https://b23.tv/MixedCase?K=AbC")
}

@Test func limitsInput() throws {
    let link = "https://b23.tv/Example"
    #expect(throws: CaptureError.inputTooLong) {
        try Capture(text: String(repeating: "长", count: 11000) + link)
    }
    #expect(throws: CaptureError.noteTooLong) {
        try Capture(text: link, note: String(repeating: "🧭", count: 1025))
    }
    #expect(throws: CaptureError.noSupportedLink) {
        try Capture(text: link + String(repeating: "x", count: 4096))
    }
}

@Test func captureMatchesWireFormat() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = "https://v.douyin.com/Example/"
    let note = "保留第一段。\n以后再看 🛶"
    let entry = try Capture(text: "前后文字都不上传 \(url) 复制后打开抖音", note: note)
    let file = try entry.save(in: root.appendingPathComponent("Inbox"))
    let data = try Data(contentsOf: file)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(json.keys.sorted() == ["createdAt", "id", "note", "url", "version"])
    #expect(json["version"] as? Int == 1)
    #expect(json["url"] as? String == url)
    #expect(json["note"] as? String == note)
    #expect(json["id"] as? String == entry.id)
    #expect(json["createdAt"] as? String == entry.createdAt)
    #expect(file.lastPathComponent == entry.id + ".json")
    #expect(UUID(uuidString: entry.id)?.uuidString.lowercased() == entry.id)
    #expect(entry.createdAt.hasSuffix("Z"))
    let clock = ISO8601DateFormatter()
    clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    #expect(clock.date(from: entry.createdAt) != nil)
    #expect(!String(decoding: data, as: UTF8.self).contains("前后文字"))
}

@Test func refusesUnwritableOrRedirectedInbox() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let entry = try Capture(text: "https://b23.tv/Example")
    let file = root.appendingPathComponent("blocked")
    try Data().write(to: file)
    #expect(throws: CaptureError.cannotSave) { try entry.save(in: file) }
    let link = root.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
    #expect(throws: CaptureError.cannotSave) { try entry.save(in: link) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["blocked", "link"])
}

@Test func repeatedSaveVerifiesTheOriginalWithoutOverwritingOtherData() throws {
    let inbox = try scratch()
    defer { try? FileManager.default.removeItem(at: inbox) }
    let entry = try Capture(text: "https://b23.tv/Offline")
    let file = try entry.save(in: inbox)
    #expect(try entry.save(in: inbox) == file)
    let other = Data("unrelated".utf8)
    try other.write(to: file)
    #expect(throws: CaptureError.cannotSave) { try entry.save(in: inbox) }
    #expect(try Data(contentsOf: file) == other)
}

@Test func simultaneousSavesProduceIndependentMessages() async throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = root.appendingPathComponent("Inbox")
    try await withThrowingTaskGroup(of: Void.self) { group in
        for index in 1...32 {
            group.addTask {
                try Capture(text: "https://b23.tv/Example", note: "批注 \(index)").save(in: inbox)
            }
        }
        try await group.waitForAll()
    }
    let entries = try FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
    #expect(entries.count == 32)
    var notes: Set<String> = []
    for entry in entries {
        #expect(entry.pathExtension == "json")
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: entry)) as? [String: Any])
        let note = try #require(json["note"] as? String)
        notes.insert(note)
    }
    #expect(notes.count == 32)
}

// 收藏提示音：只要链接已经存进手机就响同一个音；没存下来不响。
@Test(arguments: [
    "已入库，正在转写", "已入库，正在排队", "已入库，文案已生成", "已入库，等待重试",
    "已入库，请查看“待处理”", "已入库", "已保存，等待同步", "已保存，请先扫码配对",
    "已保存，请检查配对", "已保存，电脑没有确认接收",
])
func earconPlaysWhenLinkSaved(message: String) {
    #expect(CaptureEarcon.plays(for: message))
}

@Test(arguments: [
    "剪贴板里没有文字，请先复制作品链接",
    "请复制抖音、B 站或小红书的 HTTPS 分享链接",
    "未能保存到手机，请检查可用空间",
    "请先复制作品链接，并允许粘贴",
    "",
])
func earconSilentWhenNothingSaved(message: String) {
    #expect(!CaptureEarcon.plays(for: message))
}

@Test func earconFileIsTheChosenSound() {
    #expect(CaptureEarcon.resource == "capture")
    #expect(CaptureEarcon.fileExtension == "caf")
}

private let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

private func repositoryText(_ relative: String) throws -> String {
    try String(contentsOf: repository.appendingPathComponent(relative), encoding: .utf8)
}

// 规则表与安卓 OneTapTest 共用同一个文件，两端不再各写一份。
private struct EarconCases: Decodable {
    let plays: [String]
    let silent: [String]
}

@Test func earconFollowsTheSharedRuleTable() throws {
    let data = try Data(contentsOf: repository.appendingPathComponent("design/sounds/earcon-cases.json"))
    let cases = try JSONDecoder().decode(EarconCases.self, from: data)
    #expect(!cases.plays.isEmpty && !cases.silent.isEmpty)
    for message in cases.plays { #expect(CaptureEarcon.plays(for: message), "\(message)") }
    for message in cases.silent { #expect(!CaptureEarcon.plays(for: message), "\(message)") }
}

#if canImport(AudioToolbox)
import AudioToolbox

/// Decodes any Core Audio readable file to mono 44.1 kHz Int16 samples.
private func pcm(_ relative: String) throws -> Data {
    let url = repository.appendingPathComponent(relative)
    var file: ExtAudioFileRef?
    #expect(ExtAudioFileOpenURL(url as CFURL, &file) == noErr, "无法打开 \(relative)")
    let audio = try #require(file)
    defer { ExtAudioFileDispose(audio) }
    var format = AudioStreamBasicDescription(
        mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
        mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
        mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
    #expect(ExtAudioFileSetProperty(audio, kExtAudioFileProperty_ClientDataFormat,
        UInt32(MemoryLayout.size(ofValue: format)), &format) == noErr)
    var output = Data()
    var chunk = [UInt8](repeating: 0, count: 8192)
    while true {
        var frames = UInt32(chunk.count / 2)
        let status = chunk.withUnsafeMutableBytes { bytes -> OSStatus in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            return ExtAudioFileRead(audio, &frames, &list)
        }
        #expect(status == noErr)
        if status != noErr || frames == 0 { break }
        output.append(contentsOf: chunk[0..<Int(frames) * 2])
    }
    return output
}

// The phone tone and desktop audition #02 have different sources.
@Test(arguments: [
    "app/ios/Runner/capture.caf",
    "app/android/app/src/main/res/raw/capture.wav",
])
func mobileEarconMatchesTheKenneySource(asset: String) throws {
    let source = try pcm("design/sounds/kenney-cc0/confirmation_002.wav")
    #expect(source.count > 40_000)
    #expect(try pcm(asset) == source)
}

@Test func bothDesktopsUseOriginalMarimba() throws {
    let source = try pcm("design/sounds/2-木琴上扬.wav")
    #expect(source.count == 14_112 * 2)
    #expect(try pcm("app/assets/capture.wav") == source)
    #expect(try pcm("app/ios/Runner/capture.caf") != source)
}
#endif

@Test func platformsPackageTheIntendedEarcons() throws {
    #expect(try repositoryText("tool/mac/build.sh")
        .contains(#"cp "$repo/app/assets/capture.wav" "$resources/capture.wav""#))
    #expect(try repositoryText("tool/mac/CaptureHotKey.swift")
        .contains(#"forResource: "capture", withExtension: "wav""#))
    #expect(try repositoryText("app/ios/Runner.xcodeproj/project.pbxproj")
        .contains("capture.caf in Resources"))
    #expect(try repositoryText(
        "app/android/app/src/main/kotlin/com/inspirationinbox/inspiration_next/CollectActivity.kt")
        .contains("R.raw.capture"))
    #expect(try repositoryText("app/pubspec.yaml").contains("- assets/capture.wav"))
    #expect(try repositoryText("app/windows/runner/flutter_window.cpp")
        .contains(#"AssetPath(L"capture.wav")"#))
}
