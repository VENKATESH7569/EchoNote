from __future__ import annotations

import json
import os
import uuid
from dataclasses import asdict, dataclass, field
from datetime import datetime
from enum import Enum
from pathlib import Path

from .security import protect_secret, unprotect_secret

SPEAKER_PALETTE = [
    "#818CF8",  # Indigo
    "#34D399",  # Emerald
    "#FBBF24",  # Amber
    "#F472B6",  # Pink
    "#38BDF8",  # Sky
    "#A78BFA",  # Violet
    "#FB7185",  # Rose
    "#2DD4BF",  # Teal
]
UNCERTAIN_SPEAKER_ID = "spk_uncertain"
UNCERTAIN_SPEAKER_COLOR = "#94A3B8"


def speaker_color_for_index(index_1_based: int) -> str:
    if index_1_based <= 0:
        return UNCERTAIN_SPEAKER_COLOR
    return SPEAKER_PALETTE[(index_1_based - 1) % len(SPEAKER_PALETTE)]


class AudioCaptureMode(str, Enum):
    SYSTEM_ONLY = "systemOnly"
    SYSTEM_AND_MIC = "systemAndMic"
    MIC_ONLY = "micOnly"


class AppMode(str, Enum):
    MEETING = "meeting"
    VIDEO = "video"


class ListenerStatus(str, Enum):
    IDLE = "idle"
    STANDBY = "standby"
    LISTENING = "listening"
    PAUSED = "paused"
    PROCESSING = "processing"


class AsrPreset(str, Enum):
    PARAKEET_TDT_V2 = "parakeetTdtV2"
    PARAKEET_TDT_V3 = "parakeetTdtV3"
    WHISPER_TURBO = "whisperTurbo"
    MOONSHINE_BASE_EN = "moonshineBaseEn"
    MOONSHINE_TINY_EN = "moonshineTinyEn"


class LlmBackendMode(str, Enum):
    AUTO = "auto"
    ON_DEVICE_LLM = "onDeviceLlm"
    NVIDIA_NIM = "nvidiaNim"
    OLLAMA = "ollama"
    GEMINI_FREE = "geminiFree"
    GROQ_FREE = "groqFree"
    OFFLINE_ML = "offlineMlOnly"


class LocalLlmPreset(str, Enum):
    NEMOTRON_3_NANO_4B = "nemotron3Nano4B"
    NEMOTRON_4_MINI_4B = "nemotron3Nano4B"  # backward-compatible alias
    QWEN25_15B = "qwen25OneHalfB"
    QWEN25_05B = "qwen25HalfB"


@dataclass
class SpeakerProfile:
    speaker_id: str
    default_label: str
    custom_name: str = ""
    color_hex: str = "#818CF8"

    @property
    def display_name(self) -> str:
        clean = self.custom_name.strip()
        return clean if clean else self.default_label


@dataclass
class TranscriptSegment:
    timestamp: str
    source: str  # "mic" | "system" | "file"
    text: str
    speaker_id: str = "spk_1"
    speaker_label: str = "Person 1"
    confidence: float = 1.0
    segment_id: str = field(default_factory=lambda: uuid.uuid4().hex[:10])
    offset_seconds: float | None = None

    @property
    def clock_str(self) -> str:
        if self.offset_seconds is not None and self.offset_seconds >= 0:
            total = int(round(self.offset_seconds))
            h, rem = divmod(total, 3600)
            m, s = divmod(rem, 60)
            return f"{h:02d}:{m:02d}:{s:02d}" if h > 0 else f"{m:02d}:{s:02d}"
        try:
            dt = datetime.fromisoformat(self.timestamp)
            return dt.strftime("%H:%M:%S")
        except Exception:
            return "00:00"


@dataclass
class TopicExplanation:
    topic: str
    timestamp_range: str
    simple_meaning: str
    how_speaker_explained: str
    real_example: str
    workflow_steps: list[str] = field(default_factory=list)


@dataclass
class MeetingAnalysis:
    meeting_title: str
    folder_slug: str
    executive_summary: str
    topics_discussed: list[str]
    decisions_made: list[str]
    important_points: list[str]
    action_items: list[str]
    risks_and_blockers: list[str]
    engine_used: str
    class_overview: str = ""
    topic_explanations: list[TopicExplanation] = field(default_factory=list)


@dataclass
class MeetingRecord:
    id: str
    title: str
    folder_path: str
    folder_name: str
    started_at: str
    ended_at: str
    duration_seconds: int
    engine_used: str
    segment_count: int
    full_notes_path: str
    summary_path: str
    highlights_path: str
    explanation_path: str = ""
    note_mode: str = "meeting"
    audio_wav_path: str | None = None
    segments: list[TranscriptSegment] = field(default_factory=list)
    speakers: dict[str, SpeakerProfile] = field(default_factory=dict)

    def resolve_speaker_name(self, speaker_id: str, fallback: str = "") -> str:
        prof = self.speakers.get(speaker_id)
        if prof is not None:
            return prof.display_name
        return fallback or "Person 1"


def default_data_root() -> Path:
    base = Path(os.environ.get("LOCALAPPDATA") or Path.home() / ".local" / "share")
    return base / "EchoNotePy"


def default_meetings_root() -> Path:
    docs = Path.home() / "Documents" / "EchoNote_Meetings"
    docs.mkdir(parents=True, exist_ok=True)
    return docs


@dataclass
class EchoNoteSettings:
    note_mode: AppMode = AppMode.MEETING
    capture_mode: AudioCaptureMode = AudioCaptureMode.SYSTEM_AND_MIC
    auto_detect_meetings: bool = False
    save_audio_backup: bool = False
    hide_to_tray_on_close: bool = True
    custom_meetings_root: str = ""
    asr_preset: AsrPreset = AsrPreset.PARAKEET_TDT_V2
    use_groq_stt_boost: bool = False
    enable_speaker_diarization: bool = True
    hidden_meeting_folders: list[str] = field(default_factory=list)
    local_llm_preset: LocalLlmPreset = LocalLlmPreset.NEMOTRON_3_NANO_4B
    llm_backend: LlmBackendMode = LlmBackendMode.AUTO
    ollama_url: str = "http://localhost:11434"
    ollama_model: str = "llama3.2:latest"
    nvidia_api_key: str = ""
    nvidia_model: str = "nvidia/nemotron-3-ultra-550b-a55b"
    gemini_api_key: str = ""
    gemini_model: str = "gemini-2.5-flash"
    groq_api_key: str = ""
    groq_model: str = "llama-3.3-70b-versatile"

    @property
    def capture_mic(self) -> bool:
        return self.capture_mode in (
            AudioCaptureMode.SYSTEM_AND_MIC,
            AudioCaptureMode.MIC_ONLY,
        )

    @property
    def capture_system(self) -> bool:
        return self.capture_mode in (
            AudioCaptureMode.SYSTEM_ONLY,
            AudioCaptureMode.SYSTEM_AND_MIC,
        )

    @classmethod
    def config_path(cls) -> Path:
        root = default_data_root()
        root.mkdir(parents=True, exist_ok=True)
        return root / "settings.json"

    def save(self) -> None:
        raw = asdict(self)
        raw["note_mode"] = self.note_mode.value
        raw["capture_mode"] = self.capture_mode.value
        raw["asr_preset"] = self.asr_preset.value
        raw["local_llm_preset"] = self.local_llm_preset.value
        raw["llm_backend"] = self.llm_backend.value
        raw["nvidia_api_key"] = protect_secret(self.nvidia_api_key)
        raw["gemini_api_key"] = protect_secret(self.gemini_api_key)
        raw["groq_api_key"] = protect_secret(self.groq_api_key)
        self.config_path().write_text(json.dumps(raw, indent=2), encoding="utf-8")

    @classmethod
    def load(cls) -> EchoNoteSettings:
        p = cls.config_path()
        if not p.exists():
            return cls()
        try:
            data = json.loads(p.read_text(encoding="utf-8"))
            raw_local_llm = str(data.get("local_llm_preset", LocalLlmPreset.NEMOTRON_3_NANO_4B.value))
            if raw_local_llm in ("nemotron4Mini4B", ""):
                raw_local_llm = LocalLlmPreset.NEMOTRON_3_NANO_4B.value
            raw_nvidia_model = str(data.get("nvidia_model", "nvidia/nemotron-3-ultra-550b-a55b")).strip()
            if raw_nvidia_model in ("", "nvidia/llama-3.3-nemotron-super-49b-v1.5"):
                raw_nvidia_model = "nvidia/nemotron-3-ultra-550b-a55b"
            return cls(
                note_mode=AppMode(
                    data.get("note_mode", AppMode.MEETING.value)
                ),
                capture_mode=AudioCaptureMode(
                    data.get("capture_mode", AudioCaptureMode.SYSTEM_AND_MIC.value)
                ),
                auto_detect_meetings=bool(data.get("auto_detect_meetings", False)),
                save_audio_backup=bool(data.get("save_audio_backup", False)),
                hide_to_tray_on_close=bool(data.get("hide_to_tray_on_close", True)),
                custom_meetings_root=str(data.get("custom_meetings_root", "")),
                asr_preset=AsrPreset.PARAKEET_TDT_V2,
                use_groq_stt_boost=bool(data.get("use_groq_stt_boost", False)),
                enable_speaker_diarization=bool(
                    data.get("enable_speaker_diarization", True)
                ),
                hidden_meeting_folders=[
                    str(x) for x in (data.get("hidden_meeting_folders") or [])
                ],
                local_llm_preset=LocalLlmPreset(raw_local_llm),
                llm_backend=LlmBackendMode(
                    data.get("llm_backend", LlmBackendMode.AUTO.value)
                ),
                ollama_url=str(data.get("ollama_url", "http://localhost:11434")),
                ollama_model=str(data.get("ollama_model", "llama3.2:latest")),
                nvidia_api_key=unprotect_secret(str(data.get("nvidia_api_key", ""))),
                nvidia_model=raw_nvidia_model,
                gemini_api_key=unprotect_secret(str(data.get("gemini_api_key", ""))),
                gemini_model=str(data.get("gemini_model", "gemini-2.5-flash")),
                groq_api_key=unprotect_secret(str(data.get("groq_api_key", ""))),
                groq_model=str(data.get("groq_model", "llama-3.3-70b-versatile")),
            )
        except Exception:
            return cls()
