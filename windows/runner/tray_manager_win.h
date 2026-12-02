#ifndef RUNNER_TRAY_MANAGER_WIN_H_
#define RUNNER_TRAY_MANAGER_WIN_H_

#include <windows.h>
#include <shellapi.h>

#include <string>

class TrayManagerWin {
 public:
  static constexpr UINT kMsgTrayCallback = WM_APP + 105;
  static constexpr UINT kCmdShowWindow = 1001;
  static constexpr UINT kCmdToggleListen = 1002;
  static constexpr UINT kCmdTogglePause = 1003;
  static constexpr UINT kCmdExitApp = 1004;

  explicit TrayManagerWin(HWND hwnd);
  ~TrayManagerWin();

  bool Initialize();
  void Destroy();
  void SetTooltip(const std::wstring& tooltip);
  void ShowContextMenu(bool is_listening, bool is_paused);

 private:
  HWND hwnd_;
  NOTIFYICONDATAW nid_{};
  bool added_ = false;
};

#endif  // RUNNER_TRAY_MANAGER_WIN_H_
