// Checks the hotkeyStatus / setHotkey channel replies without Flutter or Carbon.
// Run from the repository root:
//   cat tool/mac/HotKeySetting.swift tool/mac/HotKeySettingCheck.swift | swift -
import Foundation

struct HotKeySettingCheck {
    static var passed = 0
    static func check(_ ok: Bool, _ name: String) {
        guard ok else { print("FAIL \(name)"); exit(1) }
        passed += 1
        print("PASS \(name)")
    }

    static func combo(_ status: [String: Any], _ key: String = "combo") -> String? {
        (status[key] as? [String: Any])?["label"] as? String
    }

    static func main() {
        let suite = "inspiration.hotkey.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var registered: [String] = []
        var taken: Set<String> = []
        func make() -> HotKeySetting {
            HotKeySetting(defaults: defaults,
                          register: { c in
                              if taken.contains(c.label) { return false }
                              registered.append(c.label)
                              return true
                          },
                          unregister: { registered.removeAll() })
        }

        var setting = make()
        var status = setting.status()
        check(status["enabled"] as? Bool == true && combo(status) == "⌃⌥V"
              && combo(status, "defaultCombo") == "⌃⌥V" && registered == ["⌃⌥V"],
              "首次启动注册默认 ⌃⌥V")
        let v = (status["combo"] as? [String: Any]) ?? [:]
        check(v["keyCode"] as? Int == 9 && v["modifiers"] as? [String] == ["ctrl", "alt"],
              "组合以 Mac 虚拟键码和修饰键名称表示")

        taken = ["⌃⌥K"]
        var reply = setting.set(["combo": ["keyCode": 40, "modifiers": ["ctrl", "alt"], "label": "⌃⌥K"]])
        check(reply["ok"] as? Bool == false && reply["reason"] as? String == "taken",
              "被占用时返回 taken")
        status = setting.status()
        check(combo(status) == "⌃⌥V" && registered == ["⌃⌥V"] && status["enabled"] as? Bool == true,
              "被占用时保留原组合并仍然注册")

        reply = setting.set(["combo": ["keyCode": 38, "modifiers": ["ctrl", "alt", "shift"], "label": "⌃⌥⇧J"]])
        check(reply["ok"] as? Bool == true && registered == ["⌃⌥⇧J"], "可改用新组合")
        setting = make()
        check(combo(setting.status()) == "⌃⌥⇧J" && registered.last == "⌃⌥⇧J", "重启后保留新组合")

        reply = setting.set(["enabled": false])
        check(reply["ok"] as? Bool == true && registered.isEmpty
              && setting.status()["enabled"] as? Bool == false, "可以关闭")
        setting = make()
        check(registered.isEmpty && setting.status()["enabled"] as? Bool == false
              && combo(setting.status()) == "⌃⌥⇧J", "关闭后重启仍关闭，并记得组合")

        reply = setting.set(["combo": ["keyCode": 9, "modifiers": ["ctrl", "alt"], "label": "⌃⌥V"]])
        check(reply["ok"] as? Bool == true && registered == ["⌃⌥V"]
              && setting.status()["enabled"] as? Bool == true, "设置组合即重新开启")

        for bad: [String: Any] in [
            ["combo": ["keyCode": 40, "modifiers": [], "label": "K"]],
            ["combo": ["keyCode": 40, "modifiers": ["shift"], "label": "⇧K"]],
            ["combo": ["keyCode": -1, "modifiers": ["ctrl"], "label": "?"]],
            ["combo": ["keyCode": 40, "modifiers": ["hyper"], "label": "?"]],
            [:],
        ] {
            reply = setting.set(bad)
            check(reply["ok"] as? Bool == false && reply["reason"] as? String == "invalid"
                  && registered == ["⌃⌥V"], "拒绝无效组合 \(bad)")
        }

        // 0.3 stored only a preset label, or "off".
        defaults.removeObject(forKey: HotKeySetting.storageKey)
        defaults.set("⌃⌥I", forKey: HotKeySetting.legacyKey)
        setting = make()
        check(combo(setting.status()) == "⌃⌥I" && registered.last == "⌃⌥I", "沿用 0.3 选择的预设")
        defaults.set("off", forKey: HotKeySetting.legacyKey)
        defaults.removeObject(forKey: HotKeySetting.storageKey)
        registered.removeAll()
        setting = make()
        check(setting.status()["enabled"] as? Bool == false && registered.isEmpty, "沿用 0.3 的关闭状态")
        print("全部 \(passed) 项通过。")
    }
}

HotKeySettingCheck.main()
