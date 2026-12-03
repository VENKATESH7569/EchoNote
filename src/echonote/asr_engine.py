from __future__ import annotations

import io
import os
import re
import threading
import wave
from dataclasses import dataclass
from typing import Callable

import numpy as np
import requests
import sherpa_onnx

from .audio_capture import read_wav_16k_mono
from .diarizer import SpeakerDiarizer
from .model_manager import AsrFamily, ResolvedAsrPaths
from .models import SpeakerProfile


@dataclass
class VadSegmentResult:
    source: str
    speaker_id: str
    speaker_label: str
    confidence: float
    text: str
    offset_seconds: float = 0.0


_TAG_RE = re.compile(r"<\|[^>]*\|>")
_NON_SPEECH_BRACKET_RE = re.compile(
    r"\[(?:MUSIC|BLANK_AUDIO|SILENCE|APPLAUSE|LAUGHTER|NOISE|INAUDIBLE)\]",
    re.IGNORECASE,
)
_NON_SPEECH_PAREN_RE = re.compile(
    r"\((?:music|silence|applause|laughter|upbeat music)\)", re.IGNORECASE
)


def clean_asr_text(raw: str) -> str:
    s = _TAG_RE.sub("", raw)
    s = _NON_SPEECH_BRACKET_RE.sub("", s)
    s = _NON_SPEECH_PAREN_RE.sub("", s)
    s = re.sub(r"\s+", " ", s).strip()
    if s in ("", ".", ",", "-"):
        return ""
    return s


def prepare_speech_for_asr(samples: np.ndarray) -> np.ndarray:
    """Safely gain-normalizes quiet audio and pads 150ms silence boundaries."""
    if len(samples) == 0:
        return samples.astype(np.float32)
    peak = float(np.max(np.abs(samples)))
    gain = min(6.0, 0.85 / peak) if 0.008 <= peak < 0.75 else 1.0
    scaled = np.clip(samples.astype(np.float32) * gain, -1.0, 1.0)
    pad = np.zeros(2400, dtype=np.float32)
    return np.concatenate((pad, scaled, pad))


def encode_wav_bytes(samples: np.ndarray, sample_rate: int = 16000) -> bytes:
    pcm16 = (np.clip(samples, -1.0, 1.0) * 32767.0).astype(np.int16).tobytes()
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm16)
    return buf.getvalue()


class AsrEngine:
    """Offline neural Speech-to-Text + Voice-Based Speaker Diarization engine."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._recognizer: sherpa_onnx.OfflineRecognizer | None = None
        self._mic_vad: sherpa_onnx.VoiceActivityDetector | None = None
        self._sys_vad: sherpa_onnx.VoiceActivityDetector | None = None
        self._loaded: ResolvedAsrPaths | None = None
        self._mic_buf = np.zeros(0, dtype=np.float32)
        self._sys_buf = np.zeros(0, dtype=np.float32)
        self.diarizer = SpeakerDiarizer()

    @property
    def is_ready(self) -> bool:
        return self._recognizer is not None and self._loaded is not None

    @staticmethod
    def _create_vad(
        vad_model: str, buffer_seconds: float = 60.0
    ) -> sherpa_onnx.VoiceActivityDetector:
        silero = sherpa_onnx.SileroVadModelConfig(
            model=vad_model,
            threshold=0.35,
            min_silence_duration=0.45,
            min_speech_duration=0.22,
            window_size=512,
            max_speech_duration=18.0,
        )
        cfg = sherpa_onnx.VadModelConfig(
            silero_vad=silero,
            sample_rate=16000,
            num_threads=1,
            provider="cpu",
            debug=False,
        )
        return sherpa_onnx.VoiceActivityDetector(cfg, buffer_size_in_seconds=buffer_seconds)

    def reset_diarization(self) -> None:
        self.diarizer.reset_session()
        with self._lock:
            self._mic_buf = np.zeros(0, dtype=np.float32)
            self._sys_buf = np.zeros(0, dtype=np.float32)

    def get_detected_speakers(self) -> dict[str, SpeakerProfile]:
        return self.diarizer.get_profiles()

    def load_models(self, paths: ResolvedAsrPaths) -> None:
        with self._lock:
            threads = max(2, min(6, (os.cpu_count() or 4)))
            if paths.family == AsrFamily.PARAKEET_TRANSDUCER:
                rec = sherpa_onnx.OfflineRecognizer.from_transducer(
                    encoder=paths.encoder,
                    decoder=paths.decoder,
                    joiner=paths.joiner,
                    tokens=paths.tokens,
                    num_threads=threads,
                    provider="cpu",
                    decoding_method="greedy_search",
                    model_type="nemo_transducer",
                    debug=False,
                )
            elif paths.family == AsrFamily.MOONSHINE:
                rec = sherpa_onnx.OfflineRecognizer.from_moonshine(
                    preprocessor=paths.preprocessor,
                    encoder=paths.encoder,
                    uncached_decoder=paths.uncached_decoder,
                    cached_decoder=paths.cached_decoder,
                    merged_decoder=paths.merged_decoder,
                    tokens=paths.tokens,
                    num_threads=threads,
                    provider="cpu",
                    debug=False,
                )
            else:
                rec = sherpa_onnx.OfflineRecognizer.from_whisper(
                    encoder=paths.encoder,
                    decoder=paths.decoder,
                    tokens=paths.tokens,
                    language=paths.whisper_language,
                    task="transcribe",
                    num_threads=threads,
                    provider="cpu",
                    debug=False,
                )

            self._recognizer = rec
            self._mic_vad = self._create_vad(paths.vad_model, 60.0)
            self._sys_vad = self._create_vad(paths.vad_model, 60.0)
            self._loaded = paths
            self._mic_buf = np.zeros(0, dtype=np.float32)
            self._sys_buf = np.zeros(0, dtype=np.float32)
            if paths.speaker_model:
                self.diarizer.load_model(paths.speaker_model)

    def _decode_samples(
        self,
        samples: np.ndarray,
        groq_api_key: str = "",
        use_groq_boost: bool = False,
    ) -> str:
        prepared = prepare_speech_for_asr(samples)
        if use_groq_boost and groq_api_key.strip():
            boosted = self._transcribe_groq(prepared, groq_api_key.strip())
            if boosted:
                return boosted

        rec = self._recognizer
        if rec is None:
            return ""
        stream = rec.create_stream()
        stream.accept_waveform(16000, prepared.tolist())
        rec.decode_stream(stream)
        return clean_asr_text(stream.result.text)

    @staticmethod
    def _transcribe_groq(samples: np.ndarray, api_key: str) -> str | None:
        try:
            wav_bytes = encode_wav_bytes(samples, 16000)
            resp = requests.post(
                "https://api.groq.com/openai/v1/audio/transcriptions",
                headers={"Authorization": f"Bearer {api_key}"},
                data={"model": "whisper-large-v3-turbo", "response_format": "json"},
                files={"file": ("chunk.wav", wav_bytes, "audio/wav")},
                timeout=20,
            )
            if not resp.ok:
                return None
            return clean_asr_text(resp.json().get("text", ""))
        except Exception:
            return None

    def process_pcm16_chunk(
        self,
        source: str,
        pcm16: bytes,
        groq_api_key: str = "",
        use_groq_boost: bool = False,
        enable_diarization: bool = True,
    ) -> list[VadSegmentResult]:
        if not self.is_ready or not pcm16:
            return []
        floats = np.frombuffer(pcm16, dtype=np.int16).astype(np.float32) / 32768.0
        with self._lock:
            vad = self._sys_vad if source == "system" else self._mic_vad
            if vad is None:
                return []
            if source == "system":
                self._sys_buf = np.concatenate((self._sys_buf, floats))
                buf = self._sys_buf
            else:
                self._mic_buf = np.concatenate((self._mic_buf, floats))
                buf = self._mic_buf

            idx = 0
            while idx + 512 <= len(buf):
                vad.accept_waveform(buf[idx : idx + 512].tolist())
                idx += 512

            rem = buf[idx:]
            if source == "system":
                self._sys_buf = rem
            else:
                self._mic_buf = rem

            return self._drain_vad(
                vad, source, groq_api_key, use_groq_boost, enable_diarization
            )

    def flush_all(
        self,
        groq_api_key: str = "",
        use_groq_boost: bool = False,
        enable_diarization: bool = True,
    ) -> list[VadSegmentResult]:
        out: list[VadSegmentResult] = []
        with self._lock:
            if self._mic_vad is not None:
                self._mic_vad.flush()
                out.extend(
                    self._drain_vad(
                        self._mic_vad,
                        "mic",
                        groq_api_key,
                        use_groq_boost,
                        enable_diarization,
                    )
                )
            if self._sys_vad is not None:
                self._sys_vad.flush()
                out.extend(
                    self._drain_vad(
                        self._sys_vad,
                        "system",
                        groq_api_key,
                        use_groq_boost,
                        enable_diarization,
                    )
                )
            self._mic_buf = np.zeros(0, dtype=np.float32)
            self._sys_buf = np.zeros(0, dtype=np.float32)
        return out

    def _emit_turn(
        self,
        samples: np.ndarray,
        source: str,
        groq_api_key: str,
        use_groq_boost: bool,
        enable_diarization: bool,
        base_offset_seconds: float = 0.0,
    ) -> list[VadSegmentResult]:
        turns = (
            self.diarizer.split_on_speaker_changes(samples)
            if enable_diarization
            else [samples]
        )
        out: list[VadSegmentResult] = []
        consumed_samples = 0
        for turn in turns:
            turn_offset = base_offset_seconds + (consumed_samples / 16000.0)
            consumed_samples += len(turn)
            text = self._decode_samples(turn, groq_api_key, use_groq_boost)
            if not text:
                continue
            if enable_diarization:
                assign = self.diarizer.identify(turn, source=source)
                sid, slabel, conf = assign.speaker_id, assign.speaker_label, assign.confidence
            else:
                sid = ""
                slabel = ""
                conf = 1.0
            out.append(
                VadSegmentResult(
                    source=source,
                    speaker_id=sid,
                    speaker_label=slabel,
                    confidence=conf,
                    text=text,
                    offset_seconds=turn_offset,
                )
            )
        return out

    def _drain_vad(
        self,
        vad: sherpa_onnx.VoiceActivityDetector,
        source: str,
        groq_api_key: str,
        use_groq_boost: bool,
        enable_diarization: bool,
    ) -> list[VadSegmentResult]:
        out: list[VadSegmentResult] = []
        while not vad.empty():
            samples = np.asarray(vad.front.samples, dtype=np.float32).copy()
            start_sample = getattr(vad.front, "start", 0)
            vad.pop()
            if len(samples) < 3200:
                continue
            out.extend(
                self._emit_turn(
                    samples,
                    source,
                    groq_api_key,
                    use_groq_boost,
                    enable_diarization,
                    base_offset_seconds=max(0.0, start_sample / 16000.0),
                )
            )
        return out

    def transcribe_samples(
        self,
        samples: np.ndarray,
        on_progress: Callable[[float], None] | None = None,
        groq_api_key: str = "",
        use_groq_boost: bool = False,
        enable_diarization: bool = True,
        source: str = "file",
    ) -> list[VadSegmentResult]:
        if not self.is_ready or self._loaded is None:
            raise RuntimeError("Speech recognition model is not loaded yet.")
        self.diarizer.reset_session()
        vad = self._create_vad(self._loaded.vad_model, 120.0)

        for i in range(0, len(samples) - 511, 512):
            vad.accept_waveform(samples[i : i + 512].tolist())
            if on_progress and len(samples) > 0 and i % (512 * 80) == 0:
                on_progress((i / len(samples)) * 0.45)
        vad.flush()

        segments: list[tuple[int, np.ndarray]] = []
        while not vad.empty():
            arr = np.asarray(vad.front.samples, dtype=np.float32).copy()
            start_sample = getattr(vad.front, "start", 0)
            vad.pop()
            if len(arr) >= 3200:
                segments.append((start_sample, arr))

        out: list[VadSegmentResult] = []
        for idx, (start_sample, arr) in enumerate(segments):
            out.extend(
                self._emit_turn(
                    arr,
                    source,
                    groq_api_key,
                    use_groq_boost,
                    enable_diarization,
                    base_offset_seconds=max(0.0, start_sample / 16000.0),
                )
            )
            if on_progress and segments:
                on_progress(0.45 + ((idx + 1) / len(segments)) * 0.55)
        if enable_diarization and out:
            out, _ = self.diarizer.recluster_session(out)
        return out

    def transcribe_wav_file(
        self,
        wav_path: str,
        on_progress: Callable[[float], None] | None = None,
        groq_api_key: str = "",
        use_groq_boost: bool = False,
        enable_diarization: bool = True,
    ) -> list[VadSegmentResult]:
        samples = read_wav_16k_mono(wav_path)
        return self.transcribe_samples(
            samples=samples,
            on_progress=on_progress,
            groq_api_key=groq_api_key,
            use_groq_boost=use_groq_boost,
            enable_diarization=enable_diarization,
            source="file",
        )
