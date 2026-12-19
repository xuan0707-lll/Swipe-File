#pragma once
#include <windows.h>
#include <cstdint>
#include <cwchar>
#include <string>
#include <vector>

namespace image_file {
constexpr DWORD kMaxImageBytes = 8 * 1024 * 1024;

// Only called on a user-selected path, a file drop, or a file pasted by the
// user. Dart validates the container, dimensions and digest again before use.
constexpr bool IsCloudTag(DWORD tag) {
  // IO_REPARSE_TAG_CLOUD and CLOUD_1 through CLOUD_F only.
  return (tag & ~0x0000F000UL) == 0x9000001AUL;
}

inline std::vector<uint8_t> LocalImage(const wchar_t* path, std::string* reason = nullptr) {
  auto fail = [reason](const char* message) {
    if (reason) *reason = message;
    return std::vector<uint8_t>{};
  };
  if (path && wcsncmp(path, L"\\\\?\\", 4) == 0) path += 4;
  if (path == nullptr || wcslen(path) < 4 || path[1] != L':' ||
      path[2] != L'\\' || wcschr(path + 2, L':') != nullptr) {
    return fail("请选择本机磁盘上的图片，暂不支持网络路径。");
  }
  const wchar_t root[] = {path[0], L':', L'\\', 0};
  const UINT drive = GetDriveTypeW(root);
  if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE && drive != DRIVE_RAMDISK) {
    return fail("请选择本机磁盘上的图片，暂不支持网络路径。");
  }
  const auto* extension = wcsrchr(path, L'.');
  if (!extension ||
      (_wcsicmp(extension, L".jpg") && _wcsicmp(extension, L".jpeg") &&
       _wcsicmp(extension, L".png") && _wcsicmp(extension, L".gif") &&
       _wcsicmp(extension, L".webp"))) {
    return {};
  }
  const std::wstring full = std::wstring(L"\\\\?\\") + path;
  HANDLE file = CreateFileW(full.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ,
                            nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (file == INVALID_HANDLE_VALUE) return fail("无法访问图片，请检查文件和读取权限。");
  BY_HANDLE_FILE_INFORMATION info{};
  FILE_ATTRIBUTE_TAG_INFO tag{};
  const bool disk = GetFileType(file) == FILE_TYPE_DISK &&
      GetFileInformationByHandle(file, &info) &&
      !(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY);
  const bool reparse = (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
  const bool cloud = reparse &&
      GetFileInformationByHandleEx(file, FileAttributeTagInfo, &tag, sizeof(tag)) &&
      IsCloudTag(tag.ReparseTag);
  if (!disk || (reparse && !cloud) || info.nFileSizeHigh ||
      !info.nFileSizeLow || info.nFileSizeLow > kMaxImageBytes) {
    CloseHandle(file);
    if (reparse && !cloud) return fail("请选择图片原文件，不能使用符号链接。");
    if (info.nFileSizeHigh || info.nFileSizeLow > kMaxImageBytes)
      return fail("图片超过 8 MiB，请压缩后再添加。");
    return fail("图片为空或不可读取。");
  }
  // Do not hydrate online-only cloud files on the UI thread.
  constexpr DWORD needsDownload = FILE_ATTRIBUTE_OFFLINE | 0x00040000 | 0x00400000;
  if (cloud && (info.dwFileAttributes & needsDownload)) {
    CloseHandle(file);
    return fail("请先在 OneDrive 下载图片到本机，再重新选择。");
  }
  HANDLE data = CreateFileW(full.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
      OPEN_EXISTING, cloud ? FILE_ATTRIBUTE_NORMAL : FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  CloseHandle(file);
  if (data == INVALID_HANDLE_VALUE)
    return fail(cloud ? "请先将 OneDrive 图片保存到本机。" : "无法读取图片，请检查权限。");
  BY_HANDLE_FILE_INFORMATION current{};
  DWORD read = 0;
  std::vector<uint8_t> bytes(info.nFileSizeLow);
  const bool ok = GetFileType(data) == FILE_TYPE_DISK &&
      GetFileInformationByHandle(data, &current) &&
      current.dwVolumeSerialNumber == info.dwVolumeSerialNumber &&
      current.nFileIndexHigh == info.nFileIndexHigh && current.nFileIndexLow == info.nFileIndexLow &&
      current.nFileSizeHigh == 0 && current.nFileSizeLow == info.nFileSizeLow &&
      ReadFile(data, bytes.data(), info.nFileSizeLow, &read, nullptr);
  CloseHandle(data);
  if (!ok || read != info.nFileSizeLow) return fail("图片已更改或未同步完毕，请重试。");
  return bytes;
}
}  // namespace image_file
