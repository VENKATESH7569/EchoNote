#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/event_channel.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "audio_capture_win.h"
#include "tray_manager_win.h"
#include "win32_window.h"

// A window that hosts the Flutter view, Win32 WASAPI capture, and system tray.
class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void SetupChannels();
  void DrainAudioToFlutter();
  void DrainEventsToFlutter();
  void RestoreFromTray();

  flutter::DartProject project_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<AudioCaptureWin> audio_capture_;
  std::unique_ptr<TrayManagerWin> tray_manager_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      method_channel_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>>
      audio_stream_channel_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>>
      event_channel_;

  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> audio_sink_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> event_sink_;

  bool hide_on_close_ = true;
  bool force_quit_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
