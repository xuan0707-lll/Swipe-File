#include "capture_hotkey.h"

#include <flutter/method_result_functions.h>
#include <flutter_windows.h>
#include <mmsystem.h>

#include <algorithm>
#include <cstdlib>
#include <cwctype>
#include <iterator>
#include <optional>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr int kHotKeyId = 0x494E;  // "IN"
constexpr UINT kHideAfterMs = 2500;
// HKCU\Software\InspirationInboxNext. tool/windows/startup-check.ps1 seeds
// these values to check that a saved choice is used after a restart.
constexpr wchar_t kRegistryKey[] = L"Software\\InspirationInboxNext";
std::wstring RegistryKey() {
  wchar_t token[33]{};
  if (GetEnvironmentVariableW(L"SWIPE_TEST_SETTINGS", token, 33) == 32 &&
      wcsspn(token, L"0123456789abcdef") == 32) {
    return std::wstring(kRegistryKey) + L"\\Test-" + token;
  }
  return kRegistryKey;
}

constexpr wchar_t kLegacyValue[] = L"captureHotKey";  // 0.3: preset label or "off".
constexpr wchar_t kEnabledValue[] = L"captureHotKey.enabled";
constexpr wchar_t kKeyValue[] = L"captureHotKey.keyCode";
constexpr wchar_t kModifiersValue[] = L"captureHotKey.modifiers";  // "ctrl,alt"
constexpr wchar_t kLabelValue[] = L"captureHotKey.label";
constexpr wchar_t kSoundValue[] = L"captureSound";
const char* const kModifierNames[] = {"ctrl", "alt", "shift", "cmd"};
const UINT kModifierFlags[] = {MOD_CONTROL, MOD_ALT, MOD_SHIFT, MOD_WIN};

std::wstring Wide(const std::string& utf8) {
  if (utf8.empty()) return {};
  const int size = MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                       static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring out(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      out.data(), size);
  return out;
}

std::string Utf8(const std::wstring& wide) {
  if (wide.empty()) return {};
  const int size = WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                       static_cast<int>(wide.size()), nullptr, 0,
                                       nullptr, nullptr);
  std::string out(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                      out.data(), size, nullptr, nullptr);
  return out;
}

std::optional<DWORD> ReadNumber(const wchar_t* name) {
  DWORD value = 0, size = sizeof(value);
  if (RegGetValueW(HKEY_CURRENT_USER, RegistryKey().c_str(), name, RRF_RT_REG_DWORD, nullptr,
                   &value, &size) != ERROR_SUCCESS) {
    return std::nullopt;
  }
  return value;
}

std::optional<std::string> ReadText(const wchar_t* name) {
  wchar_t buffer[128] = {};
  DWORD size = sizeof(buffer);
  if (RegGetValueW(HKEY_CURRENT_USER, RegistryKey().c_str(), name, RRF_RT_REG_SZ, nullptr,
                   buffer, &size) != ERROR_SUCCESS) {
    return std::nullopt;
  }
  return Utf8(buffer);
}

void WriteNumber(const wchar_t* name, DWORD value) {
  RegSetKeyValueW(HKEY_CURRENT_USER, RegistryKey().c_str(), name, REG_DWORD, &value,
                  sizeof(value));
}

void WriteText(const wchar_t* name, const std::string& text) {
  const auto value = Wide(text);
  RegSetKeyValueW(HKEY_CURRENT_USER, RegistryKey().c_str(), name, REG_SZ, value.c_str(),
                  static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
}

size_t Characters(const std::string& utf8) {
  return static_cast<size_t>(std::count_if(utf8.begin(), utf8.end(), [](char c) {
    return (static_cast<unsigned char>(c) & 0xC0) != 0x80;
  }));
}

// Puts modifiers in the shared order; needs Ctrl, Alt or Win (Shift alone
// would capture ordinary typing). Returns false for anything else.
bool Normalize(std::vector<std::string>& modifiers) {
  std::vector<std::string> ordered;
  for (const auto* name : kModifierNames) {
    if (std::find(modifiers.begin(), modifiers.end(), name) != modifiers.end()) {
      ordered.emplace_back(name);
    }
  }
  for (const auto& m : modifiers) {
    if (std::find(ordered.begin(), ordered.end(), m) == ordered.end()) return false;
  }
  modifiers = ordered;
  return std::any_of(ordered.begin(), ordered.end(),
                     [](const std::string& m) { return m != "shift"; });
}

std::optional<CaptureHotKey::Combo> MakeCombo(int64_t key,
                                              std::vector<std::string> modifiers,
                                              std::string label) {
  if (key < 1 || key > 254 || label.empty() || Characters(label) > 32 ||
      !Normalize(modifiers)) {
    return std::nullopt;
  }
  return CaptureHotKey::Combo{static_cast<UINT>(key), std::move(modifiers),
                              std::move(label)};
}

std::vector<std::string> Split(const std::string& text) {
  std::vector<std::string> parts;
  size_t start = 0;
  while (true) {
    const size_t comma = text.find(',', start);
    const auto part = text.substr(
        start, comma == std::string::npos ? std::string::npos : comma - start);
    if (!part.empty()) parts.push_back(part);
    if (comma == std::string::npos) break;
    start = comma + 1;
  }
  return parts;
}

const EncodableValue* Field(const EncodableMap& map, const char* name) {
  const auto found = map.find(EncodableValue(name));
  return found == map.end() ? nullptr : &found->second;
}

const EncodableValue* Argument(const flutter::MethodCall<>& call, const char* name) {
  const auto* map = call.arguments() ? std::get_if<EncodableMap>(call.arguments())
                                     : nullptr;
  return map ? Field(*map, name) : nullptr;
}

std::optional<int64_t> Integer(const EncodableValue* value) {
  if (!value) return std::nullopt;
  // Not "small": the Windows SDK defines it as a macro.
  if (const auto* narrow = std::get_if<int32_t>(value)) return *narrow;
  if (const auto* wide = std::get_if<int64_t>(value)) return *wide;
  return std::nullopt;
}

std::optional<CaptureHotKey::Combo> ComboFrom(const EncodableValue* value) {
  const auto* map = value ? std::get_if<EncodableMap>(value) : nullptr;
  if (!map) return std::nullopt;
  const auto key = Integer(Field(*map, "keyCode"));
  const auto* list = Field(*map, "modifiers");
  const auto* mods = list ? std::get_if<EncodableList>(list) : nullptr;
  const auto* text = Field(*map, "label");
  const auto* label = text ? std::get_if<std::string>(text) : nullptr;
  if (!key || !mods || !label) return std::nullopt;
  std::vector<std::string> modifiers;
  for (const auto& m : *mods) {
    const auto* name = std::get_if<std::string>(&m);
    if (!name) return std::nullopt;
    modifiers.push_back(*name);
  }
  return MakeCombo(*key, std::move(modifiers), *label);
}

EncodableValue ComboJson(const CaptureHotKey::Combo& combo) {
  EncodableList modifiers;
  for (const auto& m : combo.modifiers) modifiers.emplace_back(m);
  return EncodableValue(EncodableMap{
      {EncodableValue("keyCode"), EncodableValue(static_cast<int32_t>(combo.key))},
      {EncodableValue("modifiers"), EncodableValue(modifiers)},
      {EncodableValue("label"), EncodableValue(combo.label)},
  });
}

EncodableValue Reply(bool ok, const char* reason = nullptr) {
  EncodableMap reply{{EncodableValue("ok"), EncodableValue(ok)}};
  if (reason) reply[EncodableValue("reason")] = EncodableValue(std::string(reason));
  return EncodableValue(reply);
}

// Another app may hold the clipboard for a moment; retry briefly.
std::wstring ClipboardText(HWND owner) {
  for (int attempt = 0; attempt < 5; ++attempt) {
    if (OpenClipboard(owner)) {
      std::wstring text;
      if (auto handle = static_cast<HGLOBAL>(GetClipboardData(CF_UNICODETEXT))) {
        if (auto data = static_cast<const wchar_t*>(GlobalLock(handle))) {
          const size_t limit = GlobalSize(handle) / sizeof(wchar_t);
          text.assign(data, wcsnlen(data, std::min<size_t>(limit, 65536)));
          GlobalUnlock(handle);
        }
      }
      CloseClipboard();
      return text;
    }
    Sleep(20);
  }
  return {};
}

bool Blank(const std::wstring& text) {
  return std::all_of(text.begin(), text.end(),
                     [](wchar_t c) { return std::iswspace(c) != 0; });
}

}  // namespace

UINT CaptureHotKey::Combo::Flags() const {
  UINT flags = 0;
  for (size_t i = 0; i < std::size(kModifierNames); ++i) {
    if (std::find(modifiers.begin(), modifiers.end(), kModifierNames[i]) !=
        modifiers.end()) {
      flags |= kModifierFlags[i];
    }
  }
  return flags;
}

CaptureHotKey::Combo CaptureHotKey::Standard() {
  return Combo{VK_SPACE, {"ctrl", "alt"}, "Ctrl+Alt+Space"};
}

CaptureHotKey::CaptureHotKey(HWND window, flutter::MethodChannel<>* channel,
                             std::wstring sound_path)
    : window_(window),
      channel_(channel),
      sound_path_(std::move(sound_path)),
      combo_(Standard()) {
  sound_enabled_ = ReadNumber(kSoundValue).value_or(1) != 0;
  if (const auto enabled = ReadNumber(kEnabledValue)) {
    const auto key = ReadNumber(kKeyValue);
    const auto mods = ReadText(kModifiersValue);
    const auto label = ReadText(kLabelValue);
    if (key && mods && label) {
      if (auto saved = MakeCombo(*key, Split(*mods), *label)) combo_ = *saved;
    }
    enabled_ = *enabled != 0;
  } else {
    // The 0.3 presets, kept so an earlier choice survives the upgrade.
    const auto old = ReadText(kLegacyValue).value_or("");
    if (old == "Ctrl+Alt+I") combo_ = Combo{'I', {"ctrl", "alt"}, "Ctrl+Alt+I"};
    if (old == "Ctrl+Shift+Alt+S") {
      combo_ = Combo{'S', {"ctrl", "alt", "shift"}, "Ctrl+Alt+Shift+S"};
    }
    enabled_ = old != "off";
  }
  // A combination another program holds is retried at the next launch.
  if (enabled_) enabled_ = Register(combo_);
}

CaptureHotKey::~CaptureHotKey() {
  lifetime_.reset();
  Unregister();
  if (blocker_) DestroyWindow(blocker_);
}

bool CaptureHotKey::Register(const Combo& combo) {
  Unregister();
  registered_ = RegisterHotKey(window_, kHotKeyId, combo.Flags() | MOD_NOREPEAT,
                               combo.key) != FALSE;
  return registered_;
}

void CaptureHotKey::Unregister() {
  if (registered_) UnregisterHotKey(window_, kHotKeyId);
  registered_ = false;
}

void CaptureHotKey::Save() const {
  WriteNumber(kEnabledValue, enabled_ ? 1 : 0);
  WriteNumber(kKeyValue, combo_.key);
  std::string mods;
  for (const auto& m : combo_.modifiers) {
    if (!mods.empty()) mods += ",";
    mods += m;
  }
  WriteText(kModifiersValue, mods);
  WriteText(kLabelValue, combo_.label);
}

EncodableValue CaptureHotKey::Status() const {
  return EncodableValue(EncodableMap{
      {EncodableValue("enabled"), EncodableValue(enabled_)},
      {EncodableValue("combo"), ComboJson(combo_)},
      {EncodableValue("defaultCombo"), ComboJson(Standard())},
      {EncodableValue("sound"),
       EncodableValue(GetFileAttributesW(sound_path_.c_str()) != INVALID_FILE_ATTRIBUTES)},
  });
}

// Same rules as HotKeySetting.set on the Mac. A taken combination leaves the
// previous one registered and unchanged.
EncodableValue CaptureHotKey::Set(const flutter::MethodCall<>& call) {
  const auto* flag = Argument(call, "enabled");
  const auto* enabled = flag ? std::get_if<bool>(flag) : nullptr;
  const auto* combo = Argument(call, "combo");
  if (combo && combo->IsNull()) combo = nullptr;
  if (enabled && !*enabled && !combo) {
    Unregister();
    enabled_ = false;
    Save();
    return Reply(true);
  }
  const auto wanted =
      enabled && *enabled && !combo ? std::optional<Combo>(combo_) : ComboFrom(combo);
  if (!wanted) return Reply(false, "invalid");
  if (Register(*wanted)) {
    combo_ = *wanted;
    enabled_ = true;
    Save();
    return Reply(true);
  }
  if (enabled_) enabled_ = Register(combo_);
  return Reply(false, "taken");
}

bool CaptureHotKey::PlayConfirmation() const {
  if (!sound_enabled_) return false;
  PlaySoundW(nullptr, nullptr, 0);
  return PlaySoundW(sound_path_.c_str(), nullptr,
                    SND_FILENAME | SND_ASYNC | SND_NODEFAULT) != FALSE;
}

bool CaptureHotKey::HandleCall(const flutter::MethodCall<>& call,
                               std::unique_ptr<flutter::MethodResult<>>& result) {
  const auto& method = call.method_name();
  if (method == "hotkeyStatus") {
    result->Success(Status());
  } else if (method == "setHotkey") {
    result->Success(Set(call));
  } else if (method == "captureSoundEnabled") {
    result->Success(EncodableValue(sound_enabled_));
  } else if (method == "playCaptureSound") {
    result->Success(EncodableValue(PlayConfirmation()));
  } else if (method == "setCaptureSound") {
    const auto* on = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
    if (!on) {
      result->Error("INVALID_ARGUMENTS", "提示音设置无效。");
      return true;
    }
    sound_enabled_ = *on;
    WriteNumber(kSoundValue, sound_enabled_ ? 1 : 0);
    result->Success(EncodableValue(sound_enabled_));
  } else if (diagnostics_ && method == "hotkeyBlock") {
    // Startup check: hold a combination from a second window, as another
    // program would, so setHotkey has to report it as taken.
    const auto combo = ComboFrom(Argument(call, "combo"));
    if (!blocker_) {
      blocker_ = CreateWindowExW(0, L"STATIC", L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                                 nullptr, GetModuleHandleW(nullptr), nullptr);
    }
    const bool held = combo && blocker_ &&
                      RegisterHotKey(blocker_, kHotKeyId, combo->Flags() | MOD_NOREPEAT,
                                     combo->key) != FALSE;
    result->Success(Reply(held));
  } else if (diagnostics_ && method == "hotkeyUnblock") {
    if (blocker_) {
      UnregisterHotKey(blocker_, kHotKeyId);
      DestroyWindow(blocker_);
      blocker_ = nullptr;
    }
    result->Success(Reply(true));
  } else if (diagnostics_ && method == "hotkeyProbe") {
    // Startup check: run the real WM_HOTKEY path against the current clipboard.
    const HWND before = GetForegroundWindow();
    std::shared_ptr<flutter::MethodResult<>> reply(result.release());
    Fire([reply, before](const std::string& message, bool sound) {
      reply->Success(EncodableValue(EncodableMap{
          {EncodableValue("message"), EncodableValue(message)},
          {EncodableValue("sound"), EncodableValue(sound)},
          {EncodableValue("foregroundKept"),
           EncodableValue(GetForegroundWindow() == before)},
          {EncodableValue("hud"), EncodableValue(capture_hud::State())},
      }));
    });
  } else if (diagnostics_ && method == "hudState") {
    result->Success(EncodableValue(capture_hud::State()));
  } else {
    return false;
  }
  return true;
}

void CaptureHotKey::OnHotKey(WPARAM id) {
  if (id == kHotKeyId) Fire([](const std::string&, bool) {});
}

void CaptureHotKey::Fire(std::function<void(const std::string&, bool)> done) {
  const auto text = ClipboardText(window_);
  if (text.empty() || Blank(text)) {
    capture_hud::Show(L"请先复制作品链接");
    done("请先复制作品链接", false);
    return;
  }
  auto finish = [this, done, alive = std::weak_ptr<int>(lifetime_)](std::string message) {
    // Replies and destruction run on the platform thread.
    if (alive.expired()) return;
    bool sound = false;
    // Only a saved link plays (design/sounds/earcon-cases.json), and only
    // while the sound is switched on in Settings.
    if (message.rfind("已入库", 0) == 0 || message.rfind("已保存", 0) == 0) {
      sound = PlayConfirmation();
    }
    capture_hud::Show(Wide(message));
    done(message, sound);
  };
  // Dart validates the link, stores it and starts processing.
  channel_->InvokeMethod(
      "hotkeyCapture", std::make_unique<EncodableValue>(Utf8(text)),
      std::make_unique<flutter::MethodResultFunctions<>>(
          [finish](const EncodableValue* reply) {
            const auto* message = reply ? std::get_if<std::string>(reply) : nullptr;
            finish(message ? *message : "未能收藏，请重试");
          },
          [finish](const std::string&, const std::string&, const EncodableValue*) {
            finish("未能收藏，请重试");
          },
          [finish]() { finish("未能收藏，请重试"); }));
}

namespace capture_hud {
namespace {

constexpr wchar_t kClassName[] = L"InspirationCaptureHud";
HWND g_hud = nullptr;
std::wstring g_text;
HFONT g_font = nullptr;

LRESULT CALLBACK HudProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_NCHITTEST:
      return HTTRANSPARENT;
    case WM_TIMER:
      KillTimer(hwnd, 1);
      ShowWindow(hwnd, SW_HIDE);
      return 0;
    case WM_PAINT: {
      PAINTSTRUCT paint;
      HDC dc = BeginPaint(hwnd, &paint);
      RECT rect;
      GetClientRect(hwnd, &rect);
      HBRUSH brush = CreateSolidBrush(RGB(31, 31, 31));
      FillRect(dc, &rect, brush);
      DeleteObject(brush);
      SetBkMode(dc, TRANSPARENT);
      SetTextColor(dc, RGB(255, 255, 255));
      auto old = SelectObject(dc, g_font);
      DrawTextW(dc, g_text.c_str(), static_cast<int>(g_text.size()), &rect,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
      SelectObject(dc, old);
      EndPaint(hwnd, &paint);
      return 0;
    }
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

HWND Window() {
  if (g_hud) return g_hud;
  WNDCLASSW cls{};
  cls.lpfnWndProc = HudProc;
  cls.hInstance = GetModuleHandleW(nullptr);
  cls.lpszClassName = kClassName;
  cls.hCursor = LoadCursor(nullptr, IDC_ARROW);
  RegisterClassW(&cls);
  g_hud = CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED |
          WS_EX_TRANSPARENT,
      kClassName, L"", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr,
      GetModuleHandleW(nullptr), nullptr);
  SetLayeredWindowAttributes(g_hud, 0, 240, LWA_ALPHA);
  return g_hud;
}

}  // namespace

void Show(const std::wstring& text) {
  HWND hud = Window();
  if (!hud) return;
  // Show on the screen the user is looking at.
  HWND anchor = GetForegroundWindow();
  HMONITOR monitor = anchor ? MonitorFromWindow(anchor, MONITOR_DEFAULTTOPRIMARY)
                            : MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info{sizeof(info)};
  GetMonitorInfoW(monitor, &info);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale = dpi ? dpi / 96.0 : 1.0;
  if (g_font) DeleteObject(g_font);
  g_font = CreateFontW(-static_cast<int>(14 * scale), 0, 0, 0, FW_MEDIUM, FALSE,
                       FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                       CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH,
                       L"Microsoft YaHei UI");
  g_text = text;
  HDC dc = GetDC(hud);
  auto old = SelectObject(dc, g_font);
  SIZE extent{};
  GetTextExtentPoint32W(dc, g_text.c_str(), static_cast<int>(g_text.size()), &extent);
  SelectObject(dc, old);
  ReleaseDC(hud, dc);
  const int width = extent.cx + static_cast<int>(36 * scale);
  const int height = extent.cy + static_cast<int>(20 * scale);
  const RECT& work = info.rcWork;
  const int x = (work.left + work.right - width) / 2;
  const int y = work.top + static_cast<int>(14 * scale);
  SetWindowRgn(hud, CreateRoundRectRgn(0, 0, width + 1, height + 1, height, height),
               FALSE);
  SetWindowPos(hud, HWND_TOPMOST, x, y, width, height,
               SWP_NOACTIVATE | SWP_SHOWWINDOW);
  InvalidateRect(hud, nullptr, TRUE);
  SetTimer(hud, 1, kHideAfterMs, nullptr);
}

flutter::EncodableMap State() {
  using flutter::EncodableValue;
  if (!g_hud) return {{EncodableValue("visible"), EncodableValue(false)}};
  const LONG_PTR style = GetWindowLongPtrW(g_hud, GWL_EXSTYLE);
  RECT rect{};
  GetWindowRect(g_hud, &rect);
  MONITORINFO info{sizeof(info)};
  GetMonitorInfoW(MonitorFromWindow(g_hud, MONITOR_DEFAULTTOPRIMARY), &info);
  return {
      {EncodableValue("visible"), EncodableValue(IsWindowVisible(g_hud) != FALSE)},
      {EncodableValue("noActivate"), EncodableValue((style & WS_EX_NOACTIVATE) != 0)},
      {EncodableValue("topmost"), EncodableValue((style & WS_EX_TOPMOST) != 0)},
      {EncodableValue("clickThrough"), EncodableValue((style & WS_EX_TRANSPARENT) != 0)},
      {EncodableValue("hideAfterMs"), EncodableValue(static_cast<int>(kHideAfterMs))},
      {EncodableValue("text"), EncodableValue(Utf8(g_text))},
      {EncodableValue("centered"),
       EncodableValue(std::abs((rect.left + rect.right) - (info.rcWork.left + info.rcWork.right)) <= 2)},
      {EncodableValue("nearTop"),
       EncodableValue(rect.top >= info.rcWork.top && rect.top - info.rcWork.top < 80)},
  };
}

}  // namespace capture_hud
