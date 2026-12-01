#ifndef RUNNER_AUDIO_CAPTURE_WIN_H_
#define RUNNER_AUDIO_CAPTURE_WIN_H_

#include <windows.h>

#include <atomic>
#include <cstdint>
#include <deque>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

struct WinAudioChunk {
  std::string source;  // "system" or "mic"
  std::vector<uint8_t> pcm16;
  double rms = 0.0;
};

class AudioCaptureWin {
 public:
  static constexpr UINT kMsgAudioReady = WM_APP + 101;
  static constexpr UINT kMsgControlEvent = WM_APP + 102;

  explicit AudioCaptureWin(HWND notify_hwnd);
  ~AudioCaptureWin();

  bool Start(bool capture_mic, bool capture_system);
  void Stop();
  void SetPaused(bool paused);

  bool IsRunning() const { return running_.load(); }
  bool IsPaused() const { return paused_.load(); }

  std::vector<WinAudioChunk> DrainAudioChunks();
  std::vector<std::string> DrainControlEvents();

 private:
  void CaptureLoop(bool is_loopback);
  void PushChunk(const std::string& source, std::vector<uint8_t>&& pcm16,
                 double rms);
  void PushEvent(const std::string& evt);

  HWND notify_hwnd_;
  std::atomic<bool> running_{false};
  std::atomic<bool> paused_{false};
  std::thread sys_thread_;
  std::thread mic_thread_;

  std::mutex audio_mutex_;
  std::deque<WinAudioChunk> audio_queue_;

  std::mutex event_mutex_;
  std::deque<std::string> event_queue_;
};

#endif  // RUNNER_AUDIO_CAPTURE_WIN_H_
