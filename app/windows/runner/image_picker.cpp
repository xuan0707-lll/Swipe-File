#include "image_picker.h"

#include <commdlg.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <cstdint>
#include <cwchar>
#include <memory>
#include <utility>
#include <vector>

namespace {

using Bytes = std::vector<uint8_t>;
using Value = flutter::EncodableValue;
using Microsoft::WRL::ComPtr;
constexpr DWORD kMaxImageBytes = 8 * 1024 * 1024;

// Only called on a user-selected path, a file drop, or a file pasted by the
// user. Dart validates the container, dimensions and digest again before use.
Bytes LocalImage(const wchar_t* path) {
  if (path == nullptr || wcslen(path) < 4 || path[1] != L':' ||
      path[2] != L'\\' || wcschr(path + 2, L':') != nullptr) {
    return {};
  }
  const wchar_t root[] = {path[0], L':', L'\\', 0};
  const UINT drive = GetDriveTypeW(root);
  if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE && drive != DRIVE_RAMDISK) {
    return {};
  }
  const auto* extension = wcsrchr(path, L'.');
  if (!extension ||
      (_wcsicmp(extension, L".jpg") && _wcsicmp(extension, L".jpeg") &&
       _wcsicmp(extension, L".png") && _wcsicmp(extension, L".gif") &&
       _wcsicmp(extension, L".webp"))) {
    return {};
  }
  HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, nullptr,
                            OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (file == INVALID_HANDLE_VALUE) return {};
  BY_HANDLE_FILE_INFORMATION info{};
  if (GetFileType(file) != FILE_TYPE_DISK ||
      !GetFileInformationByHandle(file, &info) ||
      (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY |
                                FILE_ATTRIBUTE_REPARSE_POINT)) != 0 ||
      info.nFileSizeHigh != 0 || info.nFileSizeLow == 0 ||
      info.nFileSizeLow > kMaxImageBytes) {
    CloseHandle(file);
    return {};
  }
  Bytes bytes(info.nFileSizeLow);
  DWORD read = 0;
  const BOOL ok = ReadFile(file, bytes.data(), info.nFileSizeLow, &read, nullptr);
  CloseHandle(file);
  if (!ok || read != info.nFileSizeLow) return {};
  return bytes;
}

Bytes DroppedImage(HDROP drop) {
  std::vector<wchar_t> path(32768);
  const auto length = DragQueryFileW(drop, 0, nullptr, 0);
  if (length == 0 || length >= path.size() ||
      DragQueryFileW(drop, 0, path.data(), static_cast<UINT>(path.size())) != length) {
    return {};
  }
  return LocalImage(path.data());
}

void PickImage(HWND owner, flutter::MethodResult<>& result) {
  std::vector<wchar_t> path(32768);
  OPENFILENAMEW dialog{};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.lpstrTitle = L"插入图片";
  dialog.lpstrFilter =
      L"图片 (JPG、PNG、WebP、GIF)\0*.jpg;*.jpeg;*.png;*.webp;*.gif\0";
  dialog.lpstrFile = path.data();
  dialog.nMaxFile = static_cast<DWORD>(path.size());
  dialog.Flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST |
                 OFN_NOCHANGEDIR | OFN_DONTADDTORECENT | OFN_HIDEREADONLY |
                 OFN_NODEREFERENCELINKS;
  if (!GetOpenFileNameW(&dialog)) {
    if (CommDlgExtendedError() == 0) {
      result.Success();
    } else {
      result.Error("picker", "无法打开图片选择器。");
    }
    return;
  }
  auto bytes = LocalImage(path.data());
  if (bytes.empty()) {
    result.Error("image", "请选择不超过 8 MiB 的本地图片。");
    return;
  }
  result.Success(Value(std::move(bytes)));
}

// Windows synthesizes CF_BITMAP from common screenshot clipboard formats.
// Encode the bitmap with WIC, without writing a temporary file.
Bytes ClipboardBitmap(HBITMAP bitmap) {
  BITMAP bounds{};
  if (!bitmap || !GetObjectW(bitmap, static_cast<int>(sizeof(bounds)), &bounds) ||
      bounds.bmWidth <= 0 || bounds.bmHeight <= 0 ||
      bounds.bmWidth > 16384 || bounds.bmHeight > 16384 ||
      bounds.bmWidth * bounds.bmHeight > 50000000) return {};
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICBitmap> source;
  ComPtr<IWICBitmapSource> converted;
  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  WICPixelFormatGUID format = GUID_WICPixelFormat24bppBGR;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) ||
      FAILED(factory->CreateBitmapFromHBITMAP(bitmap, nullptr,
                                               WICBitmapIgnoreAlpha, &source)) ||
      FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
      FAILED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(&frame, nullptr)) ||
      FAILED(frame->Initialize(nullptr)) ||
      FAILED(frame->SetSize(static_cast<UINT>(bounds.bmWidth),
                            static_cast<UINT>(bounds.bmHeight))) ||
      FAILED(frame->SetPixelFormat(&format)) ||
      FAILED(WICConvertBitmapSource(format, source.Get(), &converted)) ||
      FAILED(frame->WriteSource(converted.Get(), nullptr)) ||
      FAILED(frame->Commit()) || FAILED(encoder->Commit())) {
    return {};
  }
  STATSTG stat{};
  LARGE_INTEGER zero{};
  if (FAILED(stream->Stat(&stat, STATFLAG_NONAME)) || stat.cbSize.QuadPart == 0 ||
      stat.cbSize.QuadPart > kMaxImageBytes ||
      FAILED(stream->Seek(zero, STREAM_SEEK_SET, nullptr))) return {};
  Bytes result(stat.cbSize.LowPart);
  ULONG read = 0;
  if (FAILED(stream->Read(result.data(), stat.cbSize.LowPart, &read)) ||
      read != stat.cbSize.LowPart) return {};
  return result;
}

void PasteImage(HWND owner, flutter::MethodResult<>& result) {
  if (!OpenClipboard(owner)) {
    result.Success();
    return;
  }
  Bytes data;
  bool isImage = false;
  if (auto drop = static_cast<HDROP>(GetClipboardData(CF_HDROP))) {
    data = DroppedImage(drop);
    isImage = true;
  } else if (!IsClipboardFormatAvailable(CF_UNICODETEXT)) {
    const UINT png = RegisterClipboardFormatW(L"PNG");
    if (auto handle = static_cast<HGLOBAL>(GetClipboardData(png))) {
      isImage = true;
      const auto size = GlobalSize(handle);
      if (size > 0 && size <= kMaxImageBytes) {
        if (auto bytes = static_cast<const uint8_t*>(GlobalLock(handle))) {
          data.assign(bytes, bytes + size);
          GlobalUnlock(handle);
        }
      }
    }
    if (data.empty() && IsClipboardFormatAvailable(CF_BITMAP)) {
      isImage = true;
      data = ClipboardBitmap(static_cast<HBITMAP>(GetClipboardData(CF_BITMAP)));
    }
  }
  CloseClipboard();
  if (!isImage) {
    result.Success();  // Flutter handles text.
  } else if (data.empty()) {
    result.Error("paste", "请粘贴不超过 8 MiB 的图片。");
  } else {
    result.Success(Value(std::move(data)));
  }
}

}  // namespace

void RegisterImagePicker(flutter::BinaryMessenger* messenger, HWND owner) {
  DragAcceptFiles(owner, TRUE);
  const auto* codec = &flutter::StandardMethodCodec::GetInstance();
  flutter::MethodChannel<> editor(messenger, "inspiration.editor", codec);
  editor.SetMethodCallHandler(
      [owner](const flutter::MethodCall<>& call,
              std::unique_ptr<flutter::MethodResult<>> result) {
        if (call.method_name() == "pasteImage") {
          PasteImage(owner, *result);
        } else {
          result->NotImplemented();
        }
      });
}

bool HandleImagePickerCall(HWND owner, const flutter::MethodCall<>& call,
                           std::unique_ptr<flutter::MethodResult<>>& result) {
  static bool busy = false;
  if (call.method_name() != "pickImage") return false;
  if (busy) {
    result->Error("busy", "图片选择器已打开。");
  } else {
    busy = true;
    PickImage(owner, *result);
    busy = false;
  }
  return true;
}

void HandleEditorImageDrop(flutter::BinaryMessenger* messenger, HWND owner,
                           WPARAM drop) {
  auto files = reinterpret_cast<HDROP>(drop);
  POINT point{};
  const BOOL inside = DragQueryPoint(files, &point);
  auto bytes = inside ? DroppedImage(files) : Bytes{};
  DragFinish(files);
  if (!inside) return;

  const auto monitor = MonitorFromWindow(owner, MONITOR_DEFAULTTONEAREST);
  const auto dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale = dpi ? 96.0 / dpi : 1.0;
  flutter::EncodableMap args;
  args[Value("x")] = Value(point.x * scale);
  args[Value("y")] = Value(point.y * scale);
  if (!bytes.empty()) args[Value("bytes")] = Value(std::move(bytes));
  flutter::MethodChannel<> editor(messenger, "inspiration.editor",
                                  &flutter::StandardMethodCodec::GetInstance());
  editor.InvokeMethod("dropImage", std::make_unique<Value>(std::move(args)));
}
