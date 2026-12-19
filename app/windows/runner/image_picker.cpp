#include "image_picker.h"
#include "local_image.h"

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
using image_file::kMaxImageBytes;
using image_file::LocalImage;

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
  std::string reason = "请选择 JPG、PNG、GIF 或 WebP 图片。";
  auto bytes = LocalImage(path.data(), &reason);
  if (bytes.empty()) {
    result.Error("image", reason);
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
