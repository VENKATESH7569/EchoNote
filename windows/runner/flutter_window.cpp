#include "flutter_window.h"

#include <flutter/event_stream_handler_functions.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int len = ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                  static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring out(len, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                        static_cast<int>(utf8.size()), &out[0], len);
  return out;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  audio_capture_ = std::make_unique<AudioCaptureWin>(GetHandle());
  tray_manager_ = std::make_unique<TrayManagerWin>(GetHandle());
  tray_manager_->Initialize();

  SetupChannels();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::SetupChannels() {
  auto* messenger = flutter_controller_->engine()->messenger();
  const auto& codec = flutter::StandardMethodCodec::GetInstance();

  audio_stream_channel_ =
      std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
          messenger, "com.echonote/audio_stream", &codec);
  audio_stream_channel_->SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
          [this](const flutter::EncodableValue* arguments,
                 std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&&
                     events) {
            audio_sink_ = std::move(events);
            return nullptr;
          },
          [this](const flutter::EncodableValue* arguments) {
            audio_sink_.reset();
            return nullptr;
          }));

  event_channel_ =
      std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
          messenger, "com.echonote/audio_events", &codec);
  event_channel_->SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
          [this](const flutter::EncodableValue* arguments,
                 std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&&
                     events) {
            event_sink_ = std::move(events);
            return nullptr;
          },
          [this](const flutter::EncodableValue* arguments) {
            event_sink_.reset();
            return nullptr;
          }));

  method_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "com.echonote/audio", &codec);
  method_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto& method = call.method_name();
        if (method == "startCapture") {
          bool capture_mic = true;
          bool capture_system = true;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto mic_it = map->find(flutter::EncodableValue("captureMic"));
            if (mic_it != map->end()) {
              if (const auto* b = std::get_if<bool>(&mic_it->second)) {
                capture_mic = *b;
              }
            }
            auto sys_it = map->find(flutter::EncodableValue("captureSystem"));
            if (sys_it != map->end()) {
              if (const auto* b = std::get_if<bool>(&sys_it->second)) {
                capture_system = *b;
              }
            }
          }
          bool ok = audio_capture_->Start(capture_mic, capture_system);
          if (ok && tray_manager_) {
            tray_manager_->SetTooltip(
                L"EchoNote — Listening to meeting in background");
          }
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "stopCapture") {
          audio_capture_->Stop();
          if (tray_manager_) {
            tray_manager_->SetTooltip(L"EchoNote — Idle in background");
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "pauseCapture") {
          audio_capture_->SetPaused(true);
          if (tray_manager_) {
            tray_manager_->SetTooltip(L"EchoNote — Paused");
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "resumeCapture") {
          audio_capture_->SetPaused(false);
          if (tray_manager_) {
            tray_manager_->SetTooltip(
                L"EchoNote — Listening to meeting in background");
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "isCapturing") {
          result->Success(
              flutter::EncodableValue(audio_capture_->IsRunning()));
        } else if (method == "getCapabilities") {
          flutter::EncodableMap caps;
          caps[flutter::EncodableValue("platform")] =
              flutter::EncodableValue("windows");
          caps[flutter::EncodableValue("supportsSystemLoopback")] =
              flutter::EncodableValue(true);
          caps[flutter::EncodableValue("supportsTray")] =
              flutter::EncodableValue(true);
          caps[flutter::EncodableValue("supportsBackgroundService")] =
              flutter::EncodableValue(true);
          result->Success(flutter::EncodableValue(caps));
        } else if (method == "moveToBackground") {
          ::ShowWindow(GetHandle(), SW_HIDE);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "setHideOnClose") {
          if (const auto* b = std::get_if<bool>(call.arguments())) {
            hide_on_close_ = *b;
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "openFolder") {
          if (const auto* path = std::get_if<std::string>(call.arguments())) {
            std::wstring wpath = Utf8ToWide(*path);
            ::ShellExecuteW(nullptr, L"open", wpath.c_str(), nullptr, nullptr,
                            SW_SHOWDEFAULT);
          }
          result->Success(flutter::EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::DrainAudioToFlutter() {
  if (!audio_capture_) return;
  auto chunks = audio_capture_->DrainAudioChunks();
  if (!audio_sink_) return;

  for (const auto& chunk : chunks) {
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("source")] =
        flutter::EncodableValue(chunk.source);
    payload[flutter::EncodableValue("pcm16")] =
        flutter::EncodableValue(chunk.pcm16);
    payload[flutter::EncodableValue("rms")] =
        flutter::EncodableValue(chunk.rms);
    audio_sink_->Success(flutter::EncodableValue(payload));
  }
}

void FlutterWindow::DrainEventsToFlutter() {
  if (!audio_capture_) return;
  auto events = audio_capture_->DrainControlEvents();
  if (!event_sink_) return;

  for (const auto& evt : events) {
    event_sink_->Success(flutter::EncodableValue(evt));
  }
}

void FlutterWindow::RestoreFromTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  ::ShowWindow(hwnd, SW_RESTORE);
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::OnDestroy() {
  if (audio_capture_) {
    audio_capture_->Stop();
    audio_capture_.reset();
  }
  if (tray_manager_) {
    tray_manager_->Destroy();
    tray_manager_.reset();
  }
  audio_sink_.reset();
  event_sink_.reset();
  method_channel_.reset();
  audio_stream_channel_.reset();
  event_channel_.reset();

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case AudioCaptureWin::kMsgAudioReady:
      DrainAudioToFlutter();
      return 0;
    case AudioCaptureWin::kMsgControlEvent:
      DrainEventsToFlutter();
      return 0;
    case TrayManagerWin::kMsgTrayCallback:
      if (lparam == WM_LBUTTONDBLCLK || lparam == WM_LBUTTONUP) {
        RestoreFromTray();
      } else if (lparam == WM_RBUTTONUP) {
        if (tray_manager_) {
          tray_manager_->ShowContextMenu(
              audio_capture_ && audio_capture_->IsRunning(),
              audio_capture_ && audio_capture_->IsPaused());
        }
      }
      return 0;
    case WM_COMMAND:
      switch (LOWORD(wparam)) {
        case TrayManagerWin::kCmdShowWindow:
          RestoreFromTray();
          return 0;
        case TrayManagerWin::kCmdToggleListen:
          if (event_sink_) {
            event_sink_->Success(flutter::EncodableValue(
                (audio_capture_ && audio_capture_->IsRunning())
                    ? "tray_stop"
                    : "tray_start"));
          }
          return 0;
        case TrayManagerWin::kCmdTogglePause:
          if (event_sink_) {
            event_sink_->Success(flutter::EncodableValue("tray_toggle_pause"));
          }
          return 0;
        case TrayManagerWin::kCmdExitApp:
          force_quit_ = true;
          ::DestroyWindow(hwnd);
          return 0;
      }
      break;
    case WM_CLOSE:
      if (hide_on_close_ && !force_quit_) {
        ::ShowWindow(hwnd, SW_HIDE);
        return 0;
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
