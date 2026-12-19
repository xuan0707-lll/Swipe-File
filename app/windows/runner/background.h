#ifndef RUNNER_BACKGROUND_H_
#define RUNNER_BACKGROUND_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <windns.h>

#include <memory>
#include <string>
#include <vector>

// Keeps the LAN receiver reachable after the window closes, like the Mac
// preview: while Dart advertises, closing hides the window to the
// notification area; otherwise closing quits. Also publishes the DNS-SD
// record that phones use to find a moved desktop (same as Discovery.swift).
class Background {
 public:
  explicit Background(HWND window);
  ~Background();

  // advertise / stopAdvertise, plus diagnostics probes when enabled.
  bool HandleCall(const flutter::MethodCall<>& call,
                  std::unique_ptr<flutter::MethodResult<>>& result);
  // Returns true when WM_CLOSE was turned into "hide to tray".
  bool OnClose();
  // Messages for the tray icon and its menu. Returns true if handled.
  bool OnMessage(UINT message, WPARAM wparam, LPARAM lparam);
  void EnableDiagnostics() { diagnostics_ = true; }
  void Restore();

  static constexpr UINT kTrayMessage = WM_APP + 0x31;

 private:
  bool Advertise(const std::string& fingerprint, int port);
  void StopAdvertise();
  void AddTray();
  void RemoveTray();
  void ShowMenu();
  flutter::EncodableMap State() const;

  HWND window_;
  bool receiving_ = false;
  bool tray_ = false;
  bool diagnostics_ = false;
  // DNS-SD registration. The instance must outlive the request.
  PDNS_SERVICE_INSTANCE instance_ = nullptr;
  DNS_SERVICE_REGISTER_REQUEST request_{};
  std::wstring service_;
  DWORD status_ = ERROR_IO_PENDING;
};

// Single instance per data directory. Returns false when another instance
// already runs; that instance's window is shown and brought to the front.
bool ClaimSingleInstance();
// Called once the main window exists so a second launch can find it.
void MarkInstanceWindow(HWND window);
// Message the second launch posts to the first.
UINT ActivateMessage();

#endif  // RUNNER_BACKGROUND_H_
