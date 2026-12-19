import Foundation

/// The hotkey choice and its channel protocol, shared with the Windows host:
///   hotkeyStatus -> {enabled, combo: {keyCode, modifiers, label}, defaultCombo}
///   setHotkey({enabled: false}) | setHotkey({combo}) -> {ok, reason?: "taken" | "invalid"}
/// keyCode is a Mac virtual key code (kVK_*). Registration is injected so this
/// type needs neither Carbon nor Flutter; CaptureHotKey supplies the real one.
struct HotKeyCombo: Equatable {
    let keyCode: UInt32
    let modifiers: [String]
    let label: String

    static let names = ["ctrl", "alt", "shift", "cmd"]
    // Carbon modifier masks: controlKey, optionKey, shiftKey, cmdKey.
    private static let masks: [String: UInt32] = ["ctrl": 0x1000, "alt": 0x0800, "shift": 0x0200, "cmd": 0x0100]

    var carbonModifiers: UInt32 { modifiers.reduce(0) { $0 | (Self.masks[$1] ?? 0) } }
    var json: [String: Any] { ["keyCode": Int(keyCode), "modifiers": modifiers, "label": label] }

    /// ⌃⌥V is free on a stock Mac: macOS uses ⌃Space / ⌃⌥Space for input
    /// sources and ⌘Space / ⌘⌥Space for Spotlight, and ChatGPT uses ⌥Space.
    static let standard = HotKeyCombo(keyCode: 9, modifiers: ["ctrl", "alt"], label: "⌃⌥V")
    /// The 0.3 presets, kept so an earlier choice survives the upgrade.
    static let legacy = [
        standard,
        HotKeyCombo(keyCode: 34, modifiers: ["ctrl", "alt"], label: "⌃⌥I"),
        HotKeyCombo(keyCode: 1, modifiers: ["ctrl", "alt", "cmd"], label: "⌃⌥⌘S"),
    ]

    /// Needs ⌃, ⌥ or ⌘. Shift alone would capture ordinary typing.
    init?(json: Any?) {
        guard let raw = json as? [String: Any],
              let code = raw["keyCode"] as? Int, (0...127).contains(code),
              let mods = raw["modifiers"] as? [String],
              let label = raw["label"] as? String, !label.isEmpty, label.count <= 32,
              Set(mods).isSubset(of: Self.names),
              mods.contains(where: { $0 != "shift" }) else { return nil }
        self.init(keyCode: UInt32(code), modifiers: Self.names.filter(mods.contains), label: label)
    }

    init(keyCode: UInt32, modifiers: [String], label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }
}

struct HotKeySetting {
    static let storageKey = "captureHotKey.v2"
    static let legacyKey = "captureHotKey"
    private let defaults: UserDefaults
    private let register: (HotKeyCombo) -> Bool
    private let unregister: () -> Void
    private(set) var combo: HotKeyCombo
    private(set) var enabled: Bool

    init(defaults: UserDefaults = .standard,
         register: @escaping (HotKeyCombo) -> Bool,
         unregister: @escaping () -> Void) {
        self.defaults = defaults
        self.register = register
        self.unregister = unregister
        if let saved = defaults.dictionary(forKey: Self.storageKey) {
            combo = HotKeyCombo(json: saved["combo"]) ?? .standard
            enabled = saved["enabled"] as? Bool ?? true
        } else {
            let old = defaults.string(forKey: Self.legacyKey)
            combo = HotKeyCombo.legacy.first { $0.label == old } ?? .standard
            enabled = old != "off"
        }
        if enabled { enabled = register(combo) }
    }

    func status() -> [String: Any] {
        ["enabled": enabled, "combo": combo.json, "defaultCombo": HotKeyCombo.standard.json]
    }

    /// A taken combination leaves the previous one registered and unchanged.
    mutating func set(_ arguments: Any?) -> [String: Any] {
        let args = arguments as? [String: Any] ?? [:]
        if args["enabled"] as? Bool == false, args["combo"] == nil {
            unregister()
            enabled = false
            save()
            return ["ok": true]
        }
        let wanted: HotKeyCombo?
        if args["enabled"] as? Bool == true, args["combo"] == nil {
            wanted = combo
        } else {
            wanted = HotKeyCombo(json: args["combo"])
        }
        guard let next = wanted else { return ["ok": false, "reason": "invalid"] }
        unregister()
        if register(next) {
            combo = next
            enabled = true
            save()
            return ["ok": true]
        }
        if enabled { enabled = register(combo) }
        return ["ok": false, "reason": "taken"]
    }

    private func save() {
        defaults.set(["enabled": enabled, "combo": combo.json], forKey: Self.storageKey)
    }
}
