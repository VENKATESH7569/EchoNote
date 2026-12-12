from __future__ import annotations

import json
import os
import uuid
from dataclasses import asdict, dataclass, field, replace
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
    NEMOTRON_BOLT_E4B = "nemotronBoltE4B"
    NEMOTRON_3_NANO_4B = "nemotron3Nano4B"
    NEMOTRON_4_MINI_4B = "nemotron3Nano4B"  # backward-compatible alias
    QWEN3_4B = "qwen3FourB"
    QWEN25_15B = "qwen25OneHalfB"
    QWEN25_05B = "qwen25HalfB"


class DocxStylePreset(str, Enum):
    COMPLETE = "completeLearning"
    VISUAL_GUIDE = "visualGuide"
    STANDARD_SUMMARY = "standardSummary"
    DETAILED_NOTES = "detailedNotes"
    TECHNICAL_GUIDE = "technicalGuide"
    EXECUTIVE_SUMMARY = "executiveSummary"
    ACTIONS_AND_DECISIONS = "actionsAndDecisions"


DOCX_STYLE_LABELS: dict[DocxStylePreset, str] = {
    DocxStylePreset.COMPLETE: "Complete Learning Document",
    DocxStylePreset.VISUAL_GUIDE: "Visual Learning Guide",
    DocxStylePreset.STANDARD_SUMMARY: "Standard Meeting Summary",
    DocxStylePreset.DETAILED_NOTES: "Detailed Meeting Notes",
    DocxStylePreset.TECHNICAL_GUIDE: "Technical Learning Guide",
    DocxStylePreset.EXECUTIVE_SUMMARY: "Executive Summary",
    DocxStylePreset.ACTIONS_AND_DECISIONS: "Action Items and Decisions",
}


class ExplanationDepth(str, Enum):
    BEGINNER = "beginner"
    INTERMEDIATE = "intermediate"
    ADVANCED = "advanced"


EXPLANATION_DEPTH_LABELS: dict[ExplanationDepth, str] = {
    ExplanationDepth.BEGINNER: "Beginner",
    ExplanationDepth.INTERMEDIATE: "Intermediate",
    ExplanationDepth.ADVANCED: "Advanced",
}


@dataclass
class DocGenOptions:
    style: DocxStylePreset = DocxStylePreset.VISUAL_GUIDE
    depth: ExplanationDepth = ExplanationDepth.BEGINNER
    include_diagrams: bool = True
    include_examples: bool = True
    include_code: bool = True
    include_exercises: bool = False
    include_glossary: bool = False
    include_source_refs: bool = True

    public_image_terms: str = ""
    visual_manifest: str = ""

    detail: str = 'comprehensive'
    include_concepts: bool = True
    include_tables: bool = True
    include_mistakes: bool = True
    include_screenshots: bool = True
    validate_content: bool = True
    export_docx: bool = False

    def public_settings(self):
        # A meeting can be shared. Keep private paths and search terms out of its metadata.
        return {k: v for k, v in asdict(self).items() if k not in {"visual_manifest", "public_image_terms"}}

    @classmethod
    def restore(cls, values):
        settings = cls()
        for name, default in settings.public_settings().items():
            value = values.get(name, default)
            if isinstance(default, Enum):
                try:
                    value = type(default)(value)
                except ValueError:
                    continue
            if isinstance(value, type(default)):
                setattr(settings, name, value)
        return settings

    def with_preset_defaults(self) -> DocGenOptions:
        """Returns effective toggles honoring both user choices and preset focus."""
        if self.style == DocxStylePreset.EXECUTIVE_SUMMARY:
            return replace(self,
                style=self.style,
                depth=self.depth,
                include_diagrams=False,
                include_screenshots=False,
                include_examples=False,
                include_code=False,
                include_exercises=False,
                include_glossary=False,
                include_source_refs=False,
            )
        if self.style == DocxStylePreset.ACTIONS_AND_DECISIONS:
            return replace(self,
                style=self.style,
                depth=self.depth,
                include_diagrams=False,
                include_screenshots=False,
                include_examples=False,
                include_code=False,
                include_exercises=False,
                include_glossary=False,
                include_source_refs=self.include_source_refs,
            )
        if self.style == DocxStylePreset.STANDARD_SUMMARY:
            return replace(self,
                style=self.style,
                depth=self.depth,
                public_image_terms=self.public_image_terms, visual_manifest=self.visual_manifest,
                include_diagrams=self.include_diagrams,
                include_examples=self.include_examples,
                include_code=False,
                include_exercises=False,
                include_glossary=False,
                include_source_refs=False,
            )
        return self


@dataclass
class BeforeAfterTable:
    title: str = "Before and After Transformation"
    operation_label: str = "Transform"
    before_title: str = "Before (Input)"
    before_headers: list[str] = field(default_factory=list)
    before_rows: list[list[str]] = field(default_factory=list)
    after_title: str = "After (Output)"
    after_headers: list[str] = field(default_factory=list)
    after_rows: list[list[str]] = field(default_factory=list)


@dataclass
class DiagramNode:
    id: str
    label: str
    sublabel: str = ""
    role: str = "step"  # "input" | "process" | "decision" | "output" | "step" | "left" | "right"


@dataclass
class DiagramEdge:
    src: str
    dst: str
    label: str = ""


@dataclass
class ChartBar:
    label: str
    value: float
    unit: str = ""


@dataclass
class DiagramSpec:
    diagram_type: str = "pipeline"  # pipeline|flowchart|architecture|data_flow|decision_tree|before_after|comparison|hierarchy|sequence|chart|ipo|none
    title: str = ""
    caption: str = ""
    nodes: list[DiagramNode] = field(default_factory=list)
    edges: list[DiagramEdge] = field(default_factory=list)
    bars: list[ChartBar] = field(default_factory=list)
    before_after: BeforeAfterTable | None = None


@dataclass
class CodeExampleSpec:
    title: str
    language: str
    code: str
    purpose: str
    line_explanations: list[str] = field(default_factory=list)
    inputs_description: str = ""
    outputs_description: str = ""
    dependencies_notes: str = ""
    common_errors: list[str] = field(default_factory=list)


@dataclass
class ActionItemEntry:
    task: str
    owner: str = "Unassigned"
    deadline: str = "Not specified"
    status: str = "Open"


@dataclass
class GlossaryEntry:
    term: str
    definition: str
    context: str = ""


@dataclass
class QAItem:
    question: str
    answer: str
    topic: str = ""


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
    original_text: str | None = None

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
    subtopics: list[str] = field(default_factory=list)
    why_it_matters: str = ""
    expected_result: str = ""
    before_after_table: BeforeAfterTable | None = None
    real_world_use_cases: list[str] = field(default_factory=list)
    common_mistakes: list[str] = field(default_factory=list)
    best_practices: list[str] = field(default_factory=list)
    key_takeaway: str = ""
    code_examples: list[CodeExampleSpec] = field(default_factory=list)
    meeting_facts: list[str] = field(default_factory=list)
    educational_notes: list[str] = field(default_factory=list)
    related_topics: list[str] = field(default_factory=list)
    diagram_spec: DiagramSpec | None = None
    technical_corrections: list[str] = field(default_factory=list)
    source_lines: dict[str, str] = field(default_factory=dict)
    illustration_brief: str = ""
    worked_tables: list[dict] = field(default_factory=list)
    paragraphs: list[str] = field(default_factory=list)
    implementation: str | None = None
    show_code: bool = True
    show_interface: bool = True
    figure_contains_example: bool = False


    @classmethod
    def from_dict(cls, data: dict) -> TopicExplanation:
        ba_raw = data.get("before_after_table")
        ba_obj = BeforeAfterTable(**ba_raw) if isinstance(ba_raw, dict) else None
        ds_raw = data.get("diagram_spec")
        ds_obj: DiagramSpec | None = None
        if isinstance(ds_raw, dict):
            ds_ba = ds_raw.get("before_after")
            ds_obj = DiagramSpec(
                diagram_type=str(ds_raw.get("diagram_type", "pipeline")),
                title=str(ds_raw.get("title", "")),
                caption=str(ds_raw.get("caption", "")),
                nodes=[
                    DiagramNode(**n)
                    for n in (ds_raw.get("nodes") or [])
                    if isinstance(n, dict)
                ],
                edges=[
                    DiagramEdge(**e)
                    for e in (ds_raw.get("edges") or [])
                    if isinstance(e, dict)
                ],
                bars=[
                    ChartBar(**b)
                    for b in (ds_raw.get("bars") or [])
                    if isinstance(b, dict)
                ],
                before_after=BeforeAfterTable(**ds_ba) if isinstance(ds_ba, dict) else None,
            )
        codes = [
            CodeExampleSpec(**c)
            for c in (data.get("code_examples") or [])
            if isinstance(c, dict)
        ]
        return cls(
            topic=str(data.get("topic", "Core Topic")),
            timestamp_range=str(data.get("timestamp_range", "00:00")),
            simple_meaning=str(data.get("simple_meaning", "")),
            how_speaker_explained=str(data.get("how_speaker_explained", "")),
            real_example=str(data.get("real_example", "")),
            workflow_steps=[str(w) for w in (data.get("workflow_steps") or [])],
            subtopics=[str(s) for s in (data.get("subtopics") or [])],
            why_it_matters=str(data.get("why_it_matters", "")),
            expected_result=str(data.get("expected_result", "")),
            before_after_table=ba_obj,
            real_world_use_cases=[str(u) for u in (data.get("real_world_use_cases") or [])],
            common_mistakes=[str(m) for m in (data.get("common_mistakes") or [])],
            best_practices=[str(b) for b in (data.get("best_practices") or [])],
            key_takeaway=str(data.get("key_takeaway", "")),
            code_examples=codes,
            source_lines=dict(data.get("source_lines") or {}),
            illustration_brief=str(data.get("illustration_brief") or ""),
            paragraphs=list(data.get("paragraphs") or []),
            implementation=data.get("implementation"),
            show_code=bool(data.get("show_code", True)),
            show_interface=bool(data.get("show_interface", True)),
            figure_contains_example=bool(data.get("figure_contains_example", False)),
            worked_tables=list(data.get("worked_tables") or []),
            technical_corrections=[str(c) for c in data.get("technical_corrections") or []],
            meeting_facts=[str(f) for f in (data.get("meeting_facts") or [])],
            educational_notes=[str(n) for n in (data.get("educational_notes") or [])],
            related_topics=[str(r) for r in (data.get("related_topics") or [])],
            diagram_spec=ds_obj,
        )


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
    domain: str = "General Knowledge & Training"
    meeting_purpose: str = ""
    target_audience: str = "Learners and Practitioners"
    action_item_entries: list[ActionItemEntry] = field(default_factory=list)
    business_rules: list[str] = field(default_factory=list)
    qa_items: list[QAItem] = field(default_factory=list)
    best_practices_summary: list[str] = field(default_factory=list)
    learning_outcomes: list[str] = field(default_factory=list)
    practice_exercises: list[str] = field(default_factory=list)
    glossary: list[GlossaryEntry] = field(default_factory=list)
    transcript_spellings: dict[str, str] = field(default_factory=dict)
    stt_repairs: list[str] = field(default_factory=list)
    uncertain_interpretations: list[str] = field(default_factory=list)
    unfinished_lessons: list[str] = field(default_factory=list)
    code_relevant: bool = False
    guide_settings: dict = field(default_factory=dict)
    doc_style: str = DocxStylePreset.VISUAL_GUIDE.value
    explanation_depth: str = ExplanationDepth.BEGINNER.value

    @classmethod
    def from_dict(cls, data: dict) -> MeetingAnalysis:
        return cls(
            meeting_title=str(data.get("meeting_title", "Meeting Notes")),
            folder_slug=str(data.get("folder_slug", "Meeting_Notes")),
            executive_summary=str(data.get("executive_summary", "")),
            topics_discussed=[str(x) for x in (data.get("topics_discussed") or [])],
            decisions_made=[str(x) for x in (data.get("decisions_made") or [])],
            important_points=[str(x) for x in (data.get("important_points") or [])],
            action_items=[str(x) for x in (data.get("action_items") or [])],
            risks_and_blockers=[str(x) for x in (data.get("risks_and_blockers") or [])],
            engine_used=str(data.get("engine_used", "Offline ML")),
            class_overview=str(data.get("class_overview", "")),
            topic_explanations=[
                TopicExplanation.from_dict(te)
                for te in (data.get("topic_explanations") or [])
                if isinstance(te, dict)
            ],
            domain=str(data.get("domain", "General Knowledge & Training")),
            meeting_purpose=str(data.get("meeting_purpose", "")),
            target_audience=str(data.get("target_audience", "Learners and Practitioners")),
            action_item_entries=[
                ActionItemEntry(**a)
                for a in (data.get("action_item_entries") or [])
                if isinstance(a, dict)
            ],
            business_rules=[str(x) for x in (data.get("business_rules") or [])],
            qa_items=[
                QAItem(**q)
                for q in (data.get("qa_items") or [])
                if isinstance(q, dict)
            ],
            best_practices_summary=[str(x) for x in (data.get("best_practices_summary") or [])],
            learning_outcomes=[str(x) for x in (data.get("learning_outcomes") or [])],
            practice_exercises=[str(x) for x in (data.get("practice_exercises") or [])],
            glossary=[
                GlossaryEntry(**g)
                for g in (data.get("glossary") or [])
                if isinstance(g, dict)
            ],
            transcript_spellings=dict(data.get("transcript_spellings") or {}),
            stt_repairs=[str(x) for x in (data.get("stt_repairs") or [])],
            unfinished_lessons=[str(x) for x in (data.get("unfinished_lessons") or [])],
            uncertain_interpretations=[str(x) for x in (data.get("uncertain_interpretations") or [])],
            code_relevant=bool(data.get("code_relevant", False)),
            guide_settings=dict(data.get("guide_settings") or {}),
            doc_style=str(data.get("doc_style", DocxStylePreset.VISUAL_GUIDE.value)),
            explanation_depth=str(data.get("explanation_depth", ExplanationDepth.BEGINNER.value)),
        )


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
    local_llm_preset: LocalLlmPreset = LocalLlmPreset.QWEN3_4B
    llm_backend: LlmBackendMode = LlmBackendMode.AUTO
    ollama_url: str = "http://localhost:11434"
    ollama_model: str = "llama3.2:latest"
    nvidia_api_key: str = ""
    nvidia_model: str = "nvidia/nemotron-3-ultra-550b-a55b"
    gemini_api_key: str = ""
    gemini_model: str = "gemini-2.5-flash"
    groq_api_key: str = ""
    groq_model: str = "llama-3.3-70b-versatile"
    doc_style: DocxStylePreset = DocxStylePreset.VISUAL_GUIDE
    explanation_depth: ExplanationDepth = ExplanationDepth.BEGINNER
    outputs: list[str] = field(default_factory=lambda: ["full", "explanation"])
    doc_detail: str = 'comprehensive'
    doc_include_concepts: bool = True
    doc_include_tables: bool = True
    doc_include_mistakes: bool = True
    doc_include_screenshots: bool = True
    doc_validate_content: bool = True
    doc_export_docx: bool = False
    doc_include_diagrams: bool = True
    doc_include_examples: bool = True
    doc_include_code: bool = True
    doc_include_exercises: bool = False
    doc_include_glossary: bool = False
    doc_include_source_refs: bool = True

    public_image_terms: str = ""
    visual_manifest: str = ""
    guide_request_limit: int = 160
    guide_token_limit: int = 3072
    guide_retry_limit: int = 2

    def build_doc_options(self) -> DocGenOptions:
        return DocGenOptions(
            style=self.doc_style,
            depth=self.explanation_depth,
            public_image_terms=self.public_image_terms, visual_manifest=self.visual_manifest,
            detail=self.doc_detail,
            include_concepts=self.doc_include_concepts,
            include_tables=self.doc_include_tables,
            include_mistakes=self.doc_include_mistakes,
            include_screenshots=self.doc_include_screenshots,
            validate_content=self.doc_validate_content,
            export_docx=self.doc_export_docx,
            include_diagrams=self.doc_include_diagrams,
            include_examples=self.doc_include_examples,
            include_code=self.doc_include_code,
            include_exercises=self.doc_include_exercises,
            include_glossary=self.doc_include_glossary,
            include_source_refs=self.doc_include_source_refs,
        )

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
        raw["doc_style"] = self.doc_style.value
        raw["explanation_depth"] = self.explanation_depth.value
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
            raw_local_llm = str(data.get("local_llm_preset", LocalLlmPreset.QWEN3_4B.value))
            if raw_local_llm in ("nemotron4Mini4B", ""):
                raw_local_llm = LocalLlmPreset.NEMOTRON_3_NANO_4B.value
            raw_nvidia_model = str(data.get("nvidia_model", "nvidia/nemotron-3-ultra-550b-a55b")).strip()
            if raw_nvidia_model in ("", "nvidia/llama-3.3-nemotron-super-49b-v1.5"):
                raw_nvidia_model = "nvidia/nemotron-3-ultra-550b-a55b"
            try:
                doc_style = DocxStylePreset(str(data.get("doc_style", DocxStylePreset.VISUAL_GUIDE.value)))
            except Exception:
                doc_style = DocxStylePreset.VISUAL_GUIDE
            try:
                exp_depth = ExplanationDepth(str(data.get("explanation_depth", ExplanationDepth.BEGINNER.value)))
            except Exception:
                exp_depth = ExplanationDepth.BEGINNER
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
                public_image_terms=str(data.get("public_image_terms", "")),
                visual_manifest=str(data.get("visual_manifest", "")),
                guide_request_limit=max(1, min(1000, int(data.get("guide_request_limit", 160)))),
                guide_token_limit=max(128, min(8192, int(data.get("guide_token_limit", 3072)))),
                guide_retry_limit=max(1, min(3, int(data.get("guide_retry_limit", 2)))),
                doc_style=doc_style,
                explanation_depth=exp_depth,
                outputs=list(data.get("outputs", ["full", "explanation"])),
                doc_detail=str(data.get("doc_detail", 'comprehensive')),
                doc_include_concepts=bool(data.get("doc_include_concepts", True)),
                doc_include_tables=bool(data.get("doc_include_tables", True)),
                doc_include_mistakes=bool(data.get("doc_include_mistakes", True)),
                doc_include_screenshots=bool(data.get("doc_include_screenshots", True)),
                doc_validate_content=bool(data.get("doc_validate_content", True)),
                doc_export_docx=bool(data.get("doc_export_docx", False)),
                doc_include_diagrams=bool(data.get("doc_include_diagrams", True)),
                doc_include_examples=bool(data.get("doc_include_examples", True)),
                doc_include_code=bool(data.get("doc_include_code", True)),
                doc_include_exercises=bool(data.get("doc_include_exercises", False)),
                doc_include_glossary=bool(data.get("doc_include_glossary", False)),
                doc_include_source_refs=bool(data.get("doc_include_source_refs", True)),
            )
        except Exception:
            return cls()
