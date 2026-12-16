from __future__ import annotations

import threading
import wave
from dataclasses import dataclass
from typing import Callable

import numpy as np

try:
    import pyaudiowpatch as pyaudio
except ImportError:  # pragma: no cover - non-Windows test fallback
    pyaudio = None


TARGET_SAMPLE_RATE = 16000
CHUNK_SAMPLES = 3200  # 200ms @ 16 kHz


@dataclass
class AudioChunk:
    source: str  # "mic" | "system"
    pcm16: bytes
    rms: float


def resample_to_16k_mono(
    raw_bytes: bytes,
    src_rate: int,
    channels: int,
    sample_width: int = 2,
) -> tuple[np.ndarray, float]:
    """Converts PCM bytes into mono 16kHz float32 [-1, 1] with anti-aliased decimation."""
    if not raw_bytes or channels <= 0 or src_rate <= 0:
        return np.zeros(0, dtype=np.float32), 0.0

    if sample_width == 2:
        data = np.frombuffer(raw_bytes, dtype=np.int16).astype(np.float32) / 32768.0
    elif sample_width == 4:
        data = np.frombuffer(raw_bytes, dtype=np.int32).astype(np.float32) / 2147483648.0
    else:
        return np.zeros(0, dtype=np.float32), 0.0

    frames = len(data) // channels
    if frames == 0:
        return np.zeros(0, dtype=np.float32), 0.0
    mono = data[: frames * channels].reshape(frames, channels).mean(axis=1)

    if src_rate != TARGET_SAMPLE_RATE:
        if src_rate % TARGET_SAMPLE_RATE == 0:
            factor = src_rate // TARGET_SAMPLE_RATE
            usable = (len(mono) // factor) * factor
            if usable > 0:
                mono = mono[:usable].reshape(-1, factor).mean(axis=1)
            else:
                mono = np.zeros(0, dtype=np.float32)
        else:
            out_len = max(1, int(round(len(mono) * TARGET_SAMPLE_RATE / src_rate)))
            x_old = np.linspace(0.0, 1.0, num=len(mono), endpoint=False)
            x_new = np.linspace(0.0, 1.0, num=out_len, endpoint=False)
            mono = np.interp(x_new, x_old, mono).astype(np.float32)

    mono = np.clip(mono, -1.0, 1.0).astype(np.float32, copy=False)
    rms = float(np.sqrt(np.mean(mono * mono))) if len(mono) > 0 else 0.0
    return mono, rms


class _WasapiStreamRunner:
    """Manages one non-blocking PyAudioWPatch WASAPI stream (either loopback or mic)."""

    def __init__(
        self,
        *,
        is_loopback: bool,
        on_chunk: Callable[[AudioChunk], None],
        on_event: Callable[[str], None] | None,
        paused_flag: threading.Event,
    ) -> None:
        self.source_name = "system" if is_loopback else "mic"
        self.is_loopback = is_loopback
        self._on_chunk = on_chunk
        self._on_event = on_event
        self._paused = paused_flag

        self._pa: pyaudio.PyAudio | None = None
        self._stream = None
        self._src_rate = TARGET_SAMPLE_RATE
        self._channels = 1
        self._buf_parts: list[np.ndarray] = []
        self._buf_len = 0
        self._lock = threading.Lock()

    def start(self) -> bool:
        try:
            self._pa = pyaudio.PyAudio()
            wasapi = self._pa.get_host_api_info_by_type(pyaudio.paWASAPI)
            if self.is_loopback:
                default_out = self._pa.get_device_info_by_index(wasapi["defaultOutputDevice"])
                dev = None
                if default_out.get("isLoopbackDevice", False):
                    dev = default_out
                else:
                    for cand in self._pa.get_loopback_device_info_generator():
                        if default_out["name"] in cand["name"]:
                            dev = cand
                            break
                if dev is None:
                    raise RuntimeError("No WASAPI loopback device found.")
            else:
                try:
                    dev = self._pa.get_device_info_by_index(wasapi["defaultInputDevice"])
                except Exception:
                    dev = self._pa.get_default_input_device_info()

            self._src_rate = int(dev["defaultSampleRate"])
            self._channels = max(1, int(dev["maxInputChannels"]))
            frames_per_buf = max(256, int(self._src_rate * 0.1))

            self._stream = self._pa.open(
                format=pyaudio.paInt16,
                channels=self._channels,
                rate=self._src_rate,
                input=True,
                input_device_index=int(dev["index"]),
                frames_per_buffer=frames_per_buf,
                stream_callback=self._callback,
            )
            self._stream.start_stream()
            return True
        except Exception as exc:
            from .diagnostics import failure
            failure('capture.open', exc)
            if self._on_event:
                self._on_event(f"{self.source_name}_capture_unavailable: {exc}")
            self.stop()
            return False

    def _callback(self, in_data, _frame_count, _time_info, _status):
        if self._paused.is_set() or not in_data:
            return (None, pyaudio.paContinue)

        mono, _ = resample_to_16k_mono(in_data, self._src_rate, self._channels, sample_width=2)
        if len(mono) == 0:
            return (None, pyaudio.paContinue)

        ready: list[np.ndarray] = []
        with self._lock:
            self._buf_parts.append(mono)
            self._buf_len += len(mono)
            if self._buf_len >= CHUNK_SAMPLES:
                merged = (
                    self._buf_parts[0]
                    if len(self._buf_parts) == 1
                    else np.concatenate(self._buf_parts)
                )
                offset = 0
                while offset + CHUNK_SAMPLES <= len(merged):
                    ready.append(merged[offset : offset + CHUNK_SAMPLES])
                    offset += CHUNK_SAMPLES
                rem = merged[offset:]
                self._buf_parts = [rem] if len(rem) > 0 else []
                self._buf_len = len(rem)

        for piece in ready:
            rms = float(np.sqrt(np.mean(piece * piece)))
            pcm16 = (np.clip(piece, -1.0, 1.0) * 32767.0).astype(np.int16).tobytes()
            self._on_chunk(AudioChunk(source=self.source_name, pcm16=pcm16, rms=rms))

        return (None, pyaudio.paContinue)

    def is_active(self) -> bool:
        try:
            return self._stream is not None and self._stream.is_active()
        except OSError:
            return False

    def stop(self) -> None:
        if self._stream is not None:
            try:
                if self._stream.is_active():
                    self._stream.stop_stream()
            except Exception:
                pass
            try:
                self._stream.close()
            except Exception:
                pass
            self._stream = None
        if self._pa is not None:
            try:
                self._pa.terminate()
            except Exception:
                pass
            self._pa = None


class WindowsAudioCapture:
    """Native WASAPI loopback + microphone capture via non-blocking PyAudioWPatch callbacks."""

    def __init__(
        self,
        on_chunk: Callable[[AudioChunk], None],
        on_event: Callable[[str], None] | None = None,
    ) -> None:
        self._on_chunk = on_chunk
        self._on_event = on_event
        self._running = threading.Event()
        self._paused = threading.Event()
        self._runners: list[_WasapiStreamRunner] = []
        self._output_devices = None
        self._output_id = None
        self._route_lock = threading.RLock()

    @property
    def is_running(self) -> bool:
        return self._running.is_set()

    @property
    def is_paused(self) -> bool:
        return self._paused.is_set()

    def set_paused(self, paused: bool) -> None:
        if paused:
            self._paused.set()
        else:
            self._paused.clear()
        if self._on_event:
            self._on_event("paused" if paused else "resumed")

    def start(self, capture_mic: bool, capture_system: bool) -> bool:
        if not capture_mic and not capture_system:
            return False
        if pyaudio is None:
            if self._on_event:
                self._on_event("pyaudiowpatch unavailable")
            return False
        if self._running.is_set():
            return True

        if capture_system:
            from PySide6.QtMultimedia import QMediaDevices
            self._output_devices = QMediaDevices()
            self._output_id = bytes(self._output_devices.defaultAudioOutput().id())

        self._paused.clear()
        runners: list[_WasapiStreamRunner] = []
        any_ok = False

        if capture_system:
            sys_runner = _WasapiStreamRunner(
                is_loopback=True,
                on_chunk=self._on_chunk,
                on_event=self._on_event,
                paused_flag=self._paused,
            )
            runners.append(sys_runner)
            if sys_runner.start():
                any_ok = True

        if capture_mic:
            mic_runner = _WasapiStreamRunner(
                is_loopback=False,
                on_chunk=self._on_chunk,
                on_event=self._on_event,
                paused_flag=self._paused,
            )
            runners.append(mic_runner)
            if mic_runner.start():
                any_ok = True

        if not any_ok:
            self._output_devices = None
            return False

        self._runners = runners
        self._running.set()
        if self._on_event:
            self._on_event("started")
        return True

    @property
    def needs_retry(self):
        return self.is_running and any(not runner.is_active() for runner in self._runners)

    def refresh_output(self) -> None:
        """Called on the Qt thread while recording, including standby and pause."""
        with self._route_lock:
            if not self.is_running:
                return
            if self._output_devices is None:
                mic = self._runners[0]
                if not mic.is_active():
                    mic.stop()
                    if mic.start() and self._on_event:
                        self._on_event("Microphone reconnected.")
                return
            endpoint = bytes(self._output_devices.defaultAudioOutput().id())
            system = next(r for r in self._runners if r.is_loopback)
            if not endpoint:
                if self._output_id:
                    system.stop()
                self._output_id = endpoint
                return
            if endpoint == self._output_id and system.is_active():
                for runner in self._runners:
                    if not runner.is_loopback and not runner.is_active():
                        runner.stop()
                        runner.start()
                return
            # PortAudio caches the device list until its last client terminates.
            # Release both clients before looking up the new default loopback.
            for runner in self._runners:
                runner.stop()
            self._output_id = endpoint
            for runner in self._runners:
                if runner.start() and runner.is_loopback and self._on_event:
                    self._on_event("Connected to the current Windows audio output.")

    def stop(self) -> None:
        with self._route_lock:
            if not self._running.is_set():
                return
            self._running.clear()
            self._paused.clear()
            for r in self._runners:
                r.stop()
            self._runners.clear()
            if self._on_event:
                self._on_event("stopped")
            self._output_devices = None


def read_wav_16k_mono(wav_path: str) -> np.ndarray:
    with wave.open(wav_path, "rb") as wf:
        channels = wf.getnchannels()
        width = wf.getsampwidth()
        rate = wf.getframerate()
        raw = wf.readframes(wf.getnframes())
    mono, _ = resample_to_16k_mono(raw, rate, channels, sample_width=width)
    return mono
