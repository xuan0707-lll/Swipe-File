// Exercise the same file reader as the picker. The cloud-tag check is
// synthetic: this executable never signs into any cloud account.
#include "../../app/windows/runner/local_image.h"
#include <cstdio>

int wmain(int argc, wchar_t** argv) {
  using namespace image_file;
  static_assert(IsCloudTag(0x9000001AUL) && IsCloudTag(0x9000F01AUL));
  static_assert(!IsCloudTag(IO_REPARSE_TAG_SYMLINK));
  static_assert(!IsCloudTag(IO_REPARSE_TAG_MOUNT_POINT));
  if (argc != 2) return 1;
  const std::wstring root = std::wstring(L"\\\\?\\") + argv[1];
  const std::wstring path = root + L"\\本地 同步图片.png";
  std::string reason;
  if (LocalImage(path.c_str(), &reason).size() != 3) return 2;
  if (LocalImage(path.c_str() + 4).size() != 3) return 3;
  if (!LocalImage(L"\\\\server\\share\\test.png", &reason).empty() ||
      reason.find("网络") == std::string::npos) return 4;
  if (!LocalImage((root + L"\\too-big.jpg").c_str(), &reason).empty() ||
      reason.find("8 MiB") == std::string::npos) return 5;
  const auto link = root + L"\\symlink.png";
  if (!CreateSymbolicLinkW(link.c_str(), path.c_str(), 0)) return 6;
  if (!LocalImage(link.c_str(), &reason).empty() ||
      reason.find("符号链接") == std::string::npos) return 7;
  auto folder = root;
  while (folder.size() < 300) {
    folder += L"\\long-folder-with-spaces 1234";
    if (!CreateDirectoryW(folder.c_str(), nullptr)) return 8;
  }
  const auto long_path = folder + L"\\长文件名.png";
  if (!CopyFileW(path.c_str(),long_path.c_str(),TRUE) ||
      LocalImage(long_path.c_str()).size() != 3) return 9;
  puts("Passed: cloud tag matrix, Unicode, UNC rejection, size limit, symlink rejection, extended paths.");
  return 0;
}
