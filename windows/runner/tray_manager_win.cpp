#include "tray_manager_win.h"

#include "resource.h"

TrayManagerWin::TrayManagerWin(HWND hwnd) : hwnd_(hwnd) {}

TrayManagerWin::~TrayManagerWin() { Destroy(); }

bool TrayManagerWin::Initialize() {
  if (added_ || !hwnd_) return added_;

  nid_.cbSize = sizeof(NOTIFYICONDATAW);
  nid_.hWnd = hwnd_;
  nid_.uID = 1;
  nid_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  nid_.uCallbackMessage = kMsgTrayCallback;
  nid_.hIcon = ::LoadIconW(::GetModuleHandleW(nullptr),
                           MAKEINTRESOURCEW(IDI_APP_ICON));
  if (!nid_.hIcon) {
    nid_.hIcon = ::LoadIconW(nullptr, IDI_APPLICATION);
  }
  wcsncpy_s(nid_.szTip, L"EchoNote — Meeting Note Listener", _TRUNCATE);

  added_ = ::Shell_NotifyIconW(NIM_ADD, &nid_) == TRUE;
  return added_;
}

void TrayManagerWin::Destroy() {
  if (added_) {
    ::Shell_NotifyIconW(NIM_DELETE, &nid_);
    added_ = false;
  }
}

void TrayManagerWin::SetTooltip(const std::wstring& tooltip) {
  if (!added_) return;
  wcsncpy_s(nid_.szTip, tooltip.c_str(), _TRUNCATE);
  nid_.uFlags = NIF_TIP;
  ::Shell_NotifyIconW(NIM_MODIFY, &nid_);
}

void TrayManagerWin::ShowContextMenu(bool is_listening, bool is_paused) {
  POINT pt;
  ::GetCursorPos(&pt);
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;

  ::AppendMenuW(menu, MF_STRING, kCmdShowWindow, L"Open EchoNote");
  ::AppendMenuW(menu, MF_STRING, kCmdToggleListen,
                is_listening ? L"Stop & Save Meeting" : L"Start Listening");
  if (is_listening) {
    ::AppendMenuW(menu, MF_STRING, kCmdTogglePause,
                  is_paused ? L"Resume Listening" : L"Pause Listening");
  }
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kCmdExitApp, L"Exit EchoNote");

  ::SetForegroundWindow(hwnd_);
  ::TrackPopupMenu(menu, TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, pt.x, pt.y, 0,
                   hwnd_, nullptr);
  ::DestroyMenu(menu);
}
