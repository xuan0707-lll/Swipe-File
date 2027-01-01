#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "image_picker.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

namespace {
// The About page passes fixed, ASCII GitHub URLs. Give the complete URL
// (including the feedback query) to the registered browser, not Explorer.
bool OpenProductPage(HWND owner, const flutter::EncodableValue* args) {
  const auto* url = args ? std::get_if<std::string>(args) : nullptr;
  if (!url || url->size() > 2048 || url->rfind("https://github.com/", 0) != 0 ||
      url->find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
                             "0123456789-._~:/?&=%+") != std::string::npos) {
    return false;
  }
  const std::wstring page(url->begin(), url->end());
  return reinterpret_cast<INT_PTR>(ShellExecuteW(
             owner, L"open", page.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) > 32;
}

bool ConnectBrowser(HWND owner, const flutter::EncodableValue* args) {
  const auto* code = args ? std::get_if<std::string>(args) : nullptr;
  if (!code || code->size() != 24 ||
      code->find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
                              "0123456789-_") != std::string::npos) {
    return false;
  }
  std::wstring page = L"http://127.0.0.1:19868/connect#";
  page.append(code->begin(), code->end());
  return reinterpret_cast<INT_PTR>(ShellExecuteW(
             owner, L"open", page.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) > 32;
}

// data\flutter_assets\assets\<name>, next to the exe (never the working directory).
std::wstring AssetPath(const wchar_t* name) {
  std::wstring path(32768, 0);
  const DWORD length = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
  if (!length || length >= path.size()) return {};
  path.resize(length);
  path = path.substr(0, path.find_last_of(L'\\') + 1);
  return path + L"data\\flutter_assets\\assets\\" + name;
}
}  // namespace

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  auto* messenger = flutter_controller_->engine()->messenger();
  RegisterImagePicker(messenger, GetHandle());
  native_ = std::make_unique<flutter::MethodChannel<>>(
      messenger, "inspiration.native",
      &flutter::StandardMethodCodec::GetInstance());
  hotkey_ = std::make_unique<CaptureHotKey>(GetHandle(), native_.get(),
                                            AssetPath(L"capture.wav"));
  background_ = std::make_unique<Background>(GetHandle());
  if (diagnostics_) {
    hotkey_->EnableDiagnostics();
    background_->EnableDiagnostics();
  }
  MarkInstanceWindow(GetHandle());
  native_->SetMethodCallHandler(
      [this](const flutter::MethodCall<>& call,
             std::unique_ptr<flutter::MethodResult<>> result) {
        if (HandleImagePickerCall(GetHandle(), call, result)) return;
        if (call.method_name() == "openUrl") {
          result->Success(flutter::EncodableValue(
              OpenProductPage(GetHandle(), call.arguments())));
          return;
        }
        if (call.method_name() == "connectChrome") {
          result->Success(flutter::EncodableValue(
              ConnectBrowser(GetHandle(), call.arguments())));
          return;
        }
        if (hotkey_ && hotkey_->HandleCall(call, result)) return;
        if (background_ && background_->HandleCall(call, result)) return;
        result->NotImplemented();
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  hotkey_ = nullptr;
  background_ = nullptr;
  if (native_) native_->SetMethodCallHandler(nullptr);
  native_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // While receiving, closing the window keeps the app in the notification area.
  if (message == WM_CLOSE && background_ && background_->OnClose()) return 0;
  if (background_ && background_->OnMessage(message, wparam, lparam)) return 0;

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_HOTKEY:
      if (hotkey_) hotkey_->OnHotKey(wparam);
      return 0;
    case WM_DROPFILES:
      if (flutter_controller_) {
        HandleEditorImageDrop(flutter_controller_->engine()->messenger(), hwnd,
                              wparam);
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      if (flutter_controller_) flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
