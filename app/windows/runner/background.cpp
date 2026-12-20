#include "background.h"

#include <shellapi.h>

#include <atomic>
#include <cwchar>
#include <functional>

#include "resource.h"

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr UINT kTrayId = 1;
constexpr UINT kMenuOpen = 1001;
constexpr UINT kMenuQuit = 1002;
constexpr wchar_t kServiceType[] = L"._inspire-inbox._tcp.local";
constexpr wchar_t kInstanceProperty[] = L"InspirationInboxNext.Instance";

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

bool LowerHex(const std::string& text, size_t length) {
  if (text.size() != length) return false;
  for (char c : text) {
    if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
  }
  return true;
}

std::atomic<DWORD> g_register_status{ERROR_IO_PENDING};

void WINAPI Registered(DWORD status, PVOID, PDNS_SERVICE_INSTANCE instance) {
  g_register_status = status;
  if (instance) DnsServiceFreeInstance(instance);
}

void WINAPI Deregistered(DWORD, PVOID context, PDNS_SERVICE_INSTANCE instance) {
  auto* request = static_cast<DNS_SERVICE_REGISTER_REQUEST*>(context);
  if (instance && instance != request->pServiceInstance) DnsServiceFreeInstance(instance);
  DnsServiceFreeInstance(request->pServiceInstance);
  delete request;
}

// Diagnostics: browse for our own record through the system mDNS stack.
struct Browse {
  HANDLE found = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  std::wstring target;
  std::atomic<bool> seen{false};
};

void WINAPI Browsed(DWORD status, PVOID context, PDNS_RECORD records) {
  auto* browse = static_cast<Browse*>(context);
  for (auto* r = records; r; r = r->pNext) {
    if (r->wType == DNS_TYPE_PTR && r->Data.PTR.pNameHost &&
        _wcsicmp(r->Data.PTR.pNameHost, browse->target.c_str()) == 0) {
      browse->seen = true;
      SetEvent(browse->found);
    }
  }
  if (records) DnsRecordListFree(records, DnsFreeRecordList);
  (void)status;
}

std::wstring InstanceKey() {
  // One instance per data directory, so a verification run with
  // INSPIRATION_HOME never hands off to the user's own copy.
  std::wstring home(32768, 0);
  DWORD n = GetEnvironmentVariableW(L"INSPIRATION_HOME", home.data(), 32768);
  home.resize(n < home.size() ? n : 0);
  for (auto& ch : home) if (ch == L'/') ch = L'\\';
  while (home.size() > 3 && home.back() == L'\\') home.pop_back();
  if (!home.empty()) CharLowerBuffW(home.data(), static_cast<DWORD>(home.size()));
  const auto hash = std::hash<std::wstring>{}(home);
  wchar_t key[64];
  swprintf(key, 64, L"%016llx", static_cast<unsigned long long>(hash));
  return key;
}

HANDLE g_instance_mutex = nullptr;

}  // namespace

Background::Background(HWND window) : window_(window) {}

Background::~Background() {
  StopAdvertise();
  RemoveTray();
}

bool Background::Advertise(const std::string& fingerprint, int port) {
  StopAdvertise();
  receiving_ = true;  // The listener is already bound, even if mDNS fails.
  AddTray();
  // "Inbox-" + first 20 hex digits, type _inspire-inbox._tcp, domain local.
  service_ = L"Inbox-" + Wide(fingerprint.substr(0, 20));
  const std::wstring name = service_ + kServiceType;
  wchar_t host[256] = {};
  DWORD size = 256;
  if (!GetComputerNameExW(ComputerNameDnsHostname, host, &size) || size == 0) {
    g_register_status = GetLastError();
    return false;
  }
  const std::wstring hostname = std::wstring(host) + L".local";
  instance_ = DnsServiceConstructInstance(name.c_str(), hostname.c_str(), nullptr,
                                          nullptr, static_cast<WORD>(port), 0, 0,
                                          0, nullptr, nullptr);
  if (!instance_) return false;
  request_ = {};
  request_.Version = DNS_QUERY_REQUEST_VERSION1;
  request_.InterfaceIndex = 0;
  request_.pServiceInstance = instance_;
  request_.pRegisterCompletionCallback = Registered;
  request_.pQueryContext = nullptr;
  request_.unicastEnabled = FALSE;
  g_register_status = ERROR_IO_PENDING;
  const DWORD started = DnsServiceRegister(&request_, nullptr);
  if (started != DNS_REQUEST_PENDING) {
    DnsServiceFreeInstance(instance_);
    instance_ = nullptr;
    g_register_status = started;
    return false;
  }
  return true;
}

void Background::StopAdvertise() {
  if (instance_) {
    // A subsequent Advertise can reuse request_ before this callback arrives.
    auto* pending = new DNS_SERVICE_REGISTER_REQUEST(request_);
    pending->pRegisterCompletionCallback = Deregistered;
    pending->pQueryContext = pending;
    instance_ = nullptr;
    request_ = {};
    if (DnsServiceDeRegister(pending, nullptr) != DNS_REQUEST_PENDING) {
      Deregistered(0, pending, nullptr);
    }
  }
  service_.clear();
}

flutter::EncodableMap Background::State() const {
  return {
      {EncodableValue("receiving"), EncodableValue(receiving_)},
      {EncodableValue("tray"), EncodableValue(tray_)},
      {EncodableValue("visible"), EncodableValue(IsWindowVisible(window_) != FALSE)},
      {EncodableValue("service"), EncodableValue(Utf8(service_))},
      {EncodableValue("registerStatus"),
       EncodableValue(static_cast<int64_t>(g_register_status.load()))},
  };
}

bool Background::HandleCall(const flutter::MethodCall<>& call,
                            std::unique_ptr<flutter::MethodResult<>>& result) {
  const auto& method = call.method_name();
  if (method == "advertise") {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    const std::string* fingerprint = nullptr;
    int port = 0;
    if (args) {
      auto f = args->find(EncodableValue("fingerprint"));
      auto p = args->find(EncodableValue("port"));
      if (f != args->end()) fingerprint = std::get_if<std::string>(&f->second);
      if (p != args->end()) {
        if (auto* i = std::get_if<int32_t>(&p->second)) port = *i;
        if (auto* l = std::get_if<int64_t>(&p->second)) port = static_cast<int>(*l);
      }
    }
    if (!fingerprint || !LowerHex(*fingerprint, 64) || port < 1 || port > 65535) {
      result->Error("INVALID_ARGUMENTS", "设备发现参数无效。");
    } else if (Advertise(*fingerprint, port)) {
      result->Success();
    } else {
      result->Error("DISCOVERY_FAILED", "无法启动局域网发现。");
    }
  } else if (method == "stopAdvertise") {
    receiving_ = false;
    StopAdvertise();
    RemoveTray();
    result->Success();
  } else if (diagnostics_ && method == "backgroundState") {
    result->Success(EncodableValue(State()));
  } else if (diagnostics_ && method == "discoveryProbe") {
    // Look for our own record via the system mDNS stack (up to 6 s).
    Browse browse;
    browse.target = service_ + kServiceType;
    DNS_SERVICE_BROWSE_REQUEST request{};
    request.Version = DNS_QUERY_REQUEST_VERSION1;
    request.InterfaceIndex = 0;
    request.QueryName = L"_inspire-inbox._tcp.local";
    request.pBrowseCallback = Browsed;
    request.pQueryContext = &browse;
    DNS_SERVICE_CANCEL cancel{};
    const DWORD started = DnsServiceBrowse(&request, &cancel);
    if (started == DNS_REQUEST_PENDING) {
      WaitForSingleObject(browse.found, 6000);
      DnsServiceBrowseCancel(&cancel);
      Sleep(100);  // Let a late callback finish before |browse| goes away.
    }
    CloseHandle(browse.found);
    result->Success(EncodableValue(EncodableMap{
        {EncodableValue("browseStatus"), EncodableValue(static_cast<int64_t>(started))},
        {EncodableValue("found"), EncodableValue(browse.seen.load())},
        {EncodableValue("name"), EncodableValue(Utf8(browse.target))},
    }));
  } else if (diagnostics_ && method == "closeProbe") {
    // Same path as clicking the window's close button.
    SendMessageW(window_, WM_CLOSE, 0, 0);
    result->Success(EncodableValue(State()));
  } else if (diagnostics_ && method == "trayOpenProbe") {
    SendMessageW(window_, WM_COMMAND, MAKEWPARAM(kMenuOpen, 0), 0);
    result->Success(EncodableValue(State()));
  } else {
    return false;
  }
  return true;
}

bool Background::OnClose() {
  if (!receiving_) return false;
  AddTray();
  ShowWindow(window_, SW_HIDE);
  return true;
}

void Background::Restore() {
  ShowWindow(window_, IsIconic(window_) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window_);
}

bool Background::OnMessage(UINT message, WPARAM wparam, LPARAM lparam) {
  static const UINT taskbar = RegisterWindowMessageW(L"TaskbarCreated");
  if (taskbar && message == taskbar && receiving_) {
    tray_ = false;
    AddTray();
    return true;
  }
  if (message == kTrayMessage) {
    switch (LOWORD(lparam)) {
      case WM_LBUTTONUP:
      case NIN_SELECT:
      case NIN_KEYSELECT:
        Restore();
        return true;
      case WM_CONTEXTMENU:
      case WM_RBUTTONUP:
        ShowMenu();
        return true;
    }
    return true;
  }
  if (message == WM_COMMAND && HIWORD(wparam) == 0) {
    if (LOWORD(wparam) == kMenuOpen) {
      Restore();
      return true;
    }
    if (LOWORD(wparam) == kMenuQuit) {
      receiving_ = false;
      DestroyWindow(window_);
      return true;
    }
  }
  if (message == ActivateMessage()) {
    Restore();
    return true;
  }
  return false;
}

void Background::AddTray() {
  if (tray_) return;
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kTrayId;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayMessage;
  // The small entry of app_icon.ico, so the tray never shows a scaled-down 32 px.
  data.hIcon = static_cast<HICON>(
      LoadImageW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
                 GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON),
                 LR_SHARED));
  wcscpy_s(data.szTip, L"灵感库 · 正在接收手机收藏");
  if (Shell_NotifyIconW(NIM_ADD, &data)) {
    data.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW(NIM_SETVERSION, &data);
    tray_ = true;
  }
}

void Background::RemoveTray() {
  if (!tray_) return;
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kTrayId;
  Shell_NotifyIconW(NIM_DELETE, &data);
  tray_ = false;
}

void Background::ShowMenu() {
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kMenuOpen, L"打开灵感库");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuQuit, L"退出");
  SetMenuDefaultItem(menu, kMenuOpen, FALSE);
  POINT point;
  GetCursorPos(&point);
  SetForegroundWindow(window_);  // Required so the menu closes on outside clicks.
  TrackPopupMenu(menu, TPM_RIGHTBUTTON, point.x, point.y, 0, window_, nullptr);
  PostMessageW(window_, WM_NULL, 0, 0);
  DestroyMenu(menu);
}

UINT ActivateMessage() {
  static const UINT message = RegisterWindowMessageW(L"InspirationInboxNext.Activate");
  return message;
}

bool ClaimSingleInstance() {
  const std::wstring key = InstanceKey();
  const std::wstring name = L"Local\\InspirationInboxNext-" + key;
  g_instance_mutex = CreateMutexW(nullptr, TRUE, name.c_str());
  if (!g_instance_mutex) return true;
  if (GetLastError() != ERROR_ALREADY_EXISTS) return true;
  // Find the running window with the same key and bring it forward.
  struct Search {
    std::wstring key;
    HWND found = nullptr;
  } search{key};
  for (int attempt = 0; attempt < 50 && !search.found; ++attempt) {
    EnumWindows(
        [](HWND hwnd, LPARAM param) -> BOOL {
          auto* s = reinterpret_cast<Search*>(param);
          wchar_t value[64] = {};
          auto atom = static_cast<ATOM>(
              reinterpret_cast<uintptr_t>(GetPropW(hwnd, kInstanceProperty)));
          if (atom && GlobalGetAtomNameW(atom, value, 64) && s->key == value) {
            s->found = hwnd;
            return FALSE;
          }
          return TRUE;
        },
        reinterpret_cast<LPARAM>(&search));
    if (!search.found) Sleep(100);  // The first copy may still be starting.
  }
  if (search.found) {
    DWORD pid = 0;
    GetWindowThreadProcessId(search.found, &pid);
    AllowSetForegroundWindow(pid);
    PostMessageW(search.found, ActivateMessage(), 0, 0);
  }
  return false;
}

void MarkInstanceWindow(HWND window) {
  const ATOM atom = GlobalAddAtomW(InstanceKey().c_str());
  SetPropW(window, kInstanceProperty,
           reinterpret_cast<HANDLE>(static_cast<uintptr_t>(atom)));
}
