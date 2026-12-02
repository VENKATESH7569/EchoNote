#include "audio_capture_win.h"

#include <audioclient.h>
#include <initguid.h>
#include <ksmedia.h>
#include <mmdeviceapi.h>
#include <mmreg.h>

#include <algorithm>
#include <cmath>
#include <cstring>

namespace {

constexpr int kTargetSampleRate = 16000;
constexpr size_t kChunkSamples = 3200;  // 200ms @ 16kHz

bool IsFloatFormat(const WAVEFORMATEX* wf) {
  if (wf->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) {
    return true;
  }
  if (wf->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
      wf->cbSize >= sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX)) {
    const auto* ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(wf);
    return IsEqualGUID(ext->SubFormat, KSDATAFORMAT_SUBTYPE_IEEE_FLOAT);
  }
  return false;
}

float ReadSampleAsFloat(const uint8_t* ptr, const WAVEFORMATEX* wf,
                        bool is_float) {
  if (is_float && wf->wBitsPerSample == 32) {
    float v = 0.0f;
    std::memcpy(&v, ptr, sizeof(float));
    return std::clamp(v, -1.0f, 1.0f);
  }
  if (!is_float && wf->wBitsPerSample == 16) {
    int16_t v = 0;
    std::memcpy(&v, ptr, sizeof(int16_t));
    return static_cast<float>(v) / 32768.0f;
  }
  if (!is_float && wf->wBitsPerSample == 32) {
    int32_t v = 0;
    std::memcpy(&v, ptr, sizeof(int32_t));
    return static_cast<float>(v) / 2147483648.0f;
  }
  if (!is_float && wf->wBitsPerSample == 24) {
    int32_t v = (static_cast<int32_t>(ptr[2]) << 24) |
                (static_cast<int32_t>(ptr[1]) << 16) |
                (static_cast<int32_t>(ptr[0]) << 8);
    return static_cast<float>(v) / 2147483648.0f;
  }
  return 0.0f;
}

}  // namespace

AudioCaptureWin::AudioCaptureWin(HWND notify_hwnd)
    : notify_hwnd_(notify_hwnd) {}

AudioCaptureWin::~AudioCaptureWin() { Stop(); }

bool AudioCaptureWin::Start(bool capture_mic, bool capture_system) {
  if (!capture_mic && !capture_system) {
    return false;
  }
  if (running_.load()) {
    return true;
  }
  running_.store(true);
  paused_.store(false);

  if (capture_system) {
    sys_thread_ = std::thread([this]() { CaptureLoop(true); });
  }
  if (capture_mic) {
    mic_thread_ = std::thread([this]() { CaptureLoop(false); });
  }

  PushEvent("started");
  return true;
}

void AudioCaptureWin::Stop() {
  if (!running_.exchange(false)) {
    return;
  }
  paused_.store(false);
  if (sys_thread_.joinable()) {
    sys_thread_.join();
  }
  if (mic_thread_.joinable()) {
    mic_thread_.join();
  }
  PushEvent("stopped");
}

void AudioCaptureWin::SetPaused(bool paused) {
  paused_.store(paused);
  PushEvent(paused ? "paused" : "resumed");
}

void AudioCaptureWin::PushChunk(const std::string& source,
                                std::vector<uint8_t>&& pcm16, double rms) {
  {
    std::lock_guard<std::mutex> lock(audio_mutex_);
    if (audio_queue_.size() > 64) {
      audio_queue_.pop_front();
    }
    audio_queue_.push_back(WinAudioChunk{source, std::move(pcm16), rms});
  }
  if (notify_hwnd_) {
    ::PostMessageW(notify_hwnd_, kMsgAudioReady, 0, 0);
  }
}

void AudioCaptureWin::PushEvent(const std::string& evt) {
  {
    std::lock_guard<std::mutex> lock(event_mutex_);
    event_queue_.push_back(evt);
  }
  if (notify_hwnd_) {
    ::PostMessageW(notify_hwnd_, kMsgControlEvent, 0, 0);
  }
}

std::vector<WinAudioChunk> AudioCaptureWin::DrainAudioChunks() {
  std::lock_guard<std::mutex> lock(audio_mutex_);
  std::vector<WinAudioChunk> out;
  out.reserve(audio_queue_.size());
  while (!audio_queue_.empty()) {
    out.push_back(std::move(audio_queue_.front()));
    audio_queue_.pop_front();
  }
  return out;
}

std::vector<std::string> AudioCaptureWin::DrainControlEvents() {
  std::lock_guard<std::mutex> lock(event_mutex_);
  std::vector<std::string> out;
  while (!event_queue_.empty()) {
    out.push_back(std::move(event_queue_.front()));
    event_queue_.pop_front();
  }
  return out;
}

void AudioCaptureWin::CaptureLoop(bool is_loopback) {
  const std::string source_name = is_loopback ? "system" : "mic";
  HRESULT hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool com_inited = SUCCEEDED(hr);

  IMMDeviceEnumerator* enumerator = nullptr;
  IMMDevice* device = nullptr;
  IAudioClient* audio_client = nullptr;
  IAudioCaptureClient* capture_client = nullptr;
  WAVEFORMATEX* mix_format = nullptr;

  do {
    hr = ::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                            __uuidof(IMMDeviceEnumerator),
                            reinterpret_cast<void**>(&enumerator));
    if (FAILED(hr) || !enumerator) break;

    EDataFlow flow = is_loopback ? eRender : eCapture;
    ERole role = is_loopback ? eConsole : eCommunications;
    hr = enumerator->GetDefaultAudioEndpoint(flow, role, &device);
    if (FAILED(hr) && !is_loopback) {
      hr = enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, &device);
    }
    if (FAILED(hr) || !device) break;

    hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                          reinterpret_cast<void**>(&audio_client));
    if (FAILED(hr) || !audio_client) break;

    hr = audio_client->GetMixFormat(&mix_format);
    if (FAILED(hr) || !mix_format) break;

    DWORD stream_flags = is_loopback ? AUDCLNT_STREAMFLAGS_LOOPBACK : 0;
    // 100ms buffer in 100-nanosecond units
    REFERENCE_TIME buffer_duration = 1000000;
    hr = audio_client->Initialize(AUDCLNT_SHAREMODE_SHARED, stream_flags,
                                  buffer_duration, 0, mix_format, nullptr);
    if (FAILED(hr)) break;

    hr = audio_client->GetService(__uuidof(IAudioCaptureClient),
                                  reinterpret_cast<void**>(&capture_client));
    if (FAILED(hr) || !capture_client) break;

    hr = audio_client->Start();
    if (FAILED(hr)) break;

    const bool is_float = IsFloatFormat(mix_format);
    const int src_rate = static_cast<int>(mix_format->nSamplesPerSec);
    const int channels = static_cast<int>(mix_format->nChannels);
    const int bytes_per_sample = mix_format->wBitsPerSample / 8;
    const double step = static_cast<double>(src_rate) / kTargetSampleRate;

    double phase = 0.0;
    float prev_mono = 0.0f;
    std::vector<int16_t> out_samples;
    out_samples.reserve(kChunkSamples * 2);

    while (running_.load()) {
      UINT32 packet_len = 0;
      hr = capture_client->GetNextPacketSize(&packet_len);
      if (FAILED(hr)) break;

      if (packet_len == 0) {
        ::Sleep(10);
        continue;
      }

      while (packet_len > 0 && running_.load()) {
        BYTE* data = nullptr;
        UINT32 num_frames = 0;
        DWORD flags = 0;
        hr = capture_client->GetBuffer(&data, &num_frames, &flags, nullptr,
                                       nullptr);
        if (FAILED(hr)) break;

        if (!paused_.load() && num_frames > 0) {
          const bool silent = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0;
          std::vector<float> mono(num_frames, 0.0f);
          if (!silent && data != nullptr) {
            for (UINT32 f = 0; f < num_frames; ++f) {
              float acc = 0.0f;
              const uint8_t* frame_ptr =
                  data + f * mix_format->nBlockAlign;
              for (int ch = 0; ch < channels; ++ch) {
                acc += ReadSampleAsFloat(frame_ptr + ch * bytes_per_sample,
                                         mix_format, is_float);
              }
              mono[f] = acc / static_cast<float>(std::max(1, channels));
            }
          }

          // Linear resampling from src_rate -> 16000 Hz
          while (phase < static_cast<double>(num_frames)) {
            int idx = static_cast<int>(phase);
            double frac = phase - idx;
            float s0 = (idx == 0) ? prev_mono : mono[idx - 1];
            float s1 = mono[idx];
            float interp = static_cast<float>(s0 + (s1 - s0) * frac);
            int32_t pcm = static_cast<int32_t>(std::clamp(interp, -1.0f, 1.0f) *
                                               32767.0f);
            out_samples.push_back(static_cast<int16_t>(pcm));
            phase += step;
          }
          phase -= static_cast<double>(num_frames);
          prev_mono = mono.back();

          while (out_samples.size() >= kChunkSamples) {
            std::vector<uint8_t> bytes(kChunkSamples * 2);
            double sum_sq = 0.0;
            for (size_t i = 0; i < kChunkSamples; ++i) {
              int16_t s = out_samples[i];
              bytes[i * 2] = static_cast<uint8_t>(s & 0xFF);
              bytes[i * 2 + 1] = static_cast<uint8_t>((s >> 8) & 0xFF);
              double norm = static_cast<double>(s) / 32768.0;
              sum_sq += norm * norm;
            }
            double rms = std::sqrt(sum_sq / kChunkSamples);
            PushChunk(source_name, std::move(bytes), rms);
            out_samples.erase(out_samples.begin(),
                              out_samples.begin() + kChunkSamples);
          }
        }

        capture_client->ReleaseBuffer(num_frames);
        hr = capture_client->GetNextPacketSize(&packet_len);
        if (FAILED(hr)) break;
      }
    }

    audio_client->Stop();
  } while (false);

  if (FAILED(hr) && running_.load()) {
    PushEvent(source_name + "_capture_unavailable");
  }

  if (mix_format) ::CoTaskMemFree(mix_format);
  if (capture_client) capture_client->Release();
  if (audio_client) audio_client->Release();
  if (device) device->Release();
  if (enumerator) enumerator->Release();
  if (com_inited) ::CoUninitialize();
}
