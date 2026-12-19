#ifndef RUNNER_CAPTURE_HOTKEY_H_
#define RUNNER_CAPTURE_HOTKEY_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <functional>
#include <memory>
#include <memory>
#include <string>
#include <vector>

// System-wide "save the copied link" shortcut, matching tool/mac/CaptureHotKey.swift
// and the channel protocol of tool/mac/HotKeySetting.swift:
//   hotkeyStatus -> {enabled, combo: {keyCode, modifiers, label}, defaultCombo, sound}
//   setHotkey({enabled: false}) | setHotkey({combo}) -> {ok, reason?: "taken" | "invalid"}
//   captureSoundEnabled -> bool, setCaptureSound(bool) -> bool
// keyCode is a Windows virtual-key code; "cmd" is the Win key. RegisterHotKey
// never observes other keystrokes; the clipboard is read only when it fires.
class CaptureHotKey {
 public:
  struct Combo {
    UINT key = 0;
    std::vector<std::string> modifiers;  // Subset of ctrl, alt, shift, cmd, in that order.
    std::string label;
    UINT Flags() const;
  };
  // Ctrl+Alt+V is Office/WPS "paste special", so the default is Ctrl+Alt+Space.
  static Combo Standard();

  CaptureHotKey(HWND window, flutter::MethodChannel<>* channel,
                std::wstring sound_path);
  ~CaptureHotKey();

  // Handles the hotkey and sound methods (and diagnostics probes when enabled).
  // Returns false when the method belongs to someone else.
  bool HandleCall(const flutter::MethodCall<>& call,
                  std::unique_ptr<flutter::MethodResult<>>& result);
  // WM_HOTKEY for this window.
  void OnHotKey(WPARAM id);
  void EnableDiagnostics() { diagnostics_ = true; }

 private:
  bool Register(const Combo& combo);
  void Unregister();
  void Save() const;
  bool PlayConfirmation() const;
  flutter::EncodableValue Set(const flutter::MethodCall<>& call);
  void Fire(std::function<void(const std::string&, bool)> done);
  flutter::EncodableValue Status() const;

  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  HWND window_;
  flutter::MethodChannel<>* channel_;
  std::wstring sound_path_;
  Combo combo_;
  bool enabled_ = false;
  bool registered_ = false;
  bool sound_enabled_ = true;
  bool diagnostics_ = false;
  HWND blocker_ = nullptr;  // Startup check: holds a combination like another app.
};

// Small top-centre banner: never activates, ignores the mouse, hides after 2.5 s.
namespace capture_hud {
void Show(const std::wstring& text);
// For the startup check: visibility and window styles of the banner.
flutter::EncodableMap State();
}  // namespace capture_hud

#endif  // RUNNER_CAPTURE_HOTKEY_H_
