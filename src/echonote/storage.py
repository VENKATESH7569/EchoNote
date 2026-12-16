from __future__ import annotations

import json
import re
import shutil
from tempfile import TemporaryDirectory
from dataclasses import asdict
from datetime import datetime, timedelta
from pathlib import Path
from typing import Callable

from .diagram_generator import generate_topic_visuals
from .educational_pipeline import correct_transcript_turns
from .pdf_exporter import render_pdf
from .manuscript import build_manuscript, inspect_pdf, inspect_exports, render_word, write_markdown
from .models import (
    UNCERTAIN_SPEAKER_COLOR,
    UNCERTAIN_SPEAKER_ID,
    ActionItemEntry,
    DocGenOptions,
    DocxStylePreset,
    EchoNoteSettings,
    ExplanationDepth,
    MeetingAnalysis,
    MeetingRecord,
    SpeakerProfile,
    TopicExplanation,
    TranscriptSegment,
    default_meetings_root,
    speaker_color_for_index,
)
from .summarizer import SummarizerService

FILE_FULL = "01_Full_Meeting_Notes.md"
FILE_SUMMARY = "02_Meeting_Summary.md"
FILE_HIGHLIGHTS = "03_Important_Points_And_Todos.md"
FILE_EXPLANATION = "explanation.pdf"
FILE_EXPLANATION_MD = "explaination.md"
FILE_META = "meeting_meta.json"


def _fmt_duration(seconds: int) -> str:
    h = seconds // 3600
    m = (seconds % 3600) // 60
    s = seconds % 60
    return f"{h}h {m}m {s}s" if h > 0 else f"{m}m {s}s"


def _replace_speaker_tokens(text: str, old_to_new: dict[str, str]) -> str:
    if not old_to_new or not text:
        return text
    out = text
    # Sort longest names first so "Person 10" precedes "Person 1"
    for old_name, new_name in sorted(
        old_to_new.items(), key=lambda kv: len(kv[0]), reverse=True
    ):
        if old_name and new_name and old_name != new_name:
            out = re.sub(rf"\b{re.escape(old_name)}\b", new_name, out)
    return out


class MeetingStorage:
    @staticmethod
    def resolve_root(custom_root: str = "") -> Path:
        if custom_root.strip():
            p = Path(custom_root.strip())
            p.mkdir(parents=True, exist_ok=True)
            return p
        return default_meetings_root()

    def create_draft_folder(self, started_at: datetime, custom_root: str = "") -> Path:
        root = self.resolve_root(custom_root)
        draft = root / f"{started_at.strftime('%Y-%m-%d_%H-%M-%S-%f')}_Active_Meeting"
        draft.mkdir(parents=True, exist_ok=True)
        return draft

    def write_incremental_notes(
        self,
        folder: Path,
        started_at: datetime,
        segments: list[TranscriptSegment],
        note_mode: str = "meeting",
        *, append: bool = False,
    ) -> None:
        is_video = note_mode == "video"
        dest = folder / FILE_FULL
        lines = [] if append and dest.exists() else [
            f"# {'Complete Video Notes (Live)' if is_video else 'Full Meeting Notes (Live Recording)'}",
            "",
            f"- **Date:** {started_at.strftime('%Y-%m-%d %H:%M')}",
            *([] if append else [f"- **Segments Captured:** {len(segments)}"]),
            "",
            "---",
            "",
            f"## {'Continuous Video Notes' if is_video else 'Chronological Transcript'}",
            "",
        ]
        for seg in segments:
            if is_video or not seg.speaker_label:
                lines.append(f"- **[{seg.clock_str}]** {seg.text}")
            else:
                lines.append(f"- **[{seg.clock_str}] {seg.speaker_label}:** {seg.text}")
        with dest.open("a" if append else "w", encoding="utf-8") as output:
            output.write("\n".join(lines) + "\n")

    @staticmethod
    def ensure_speaker_profiles(
        segments: list[TranscriptSegment],
        existing: dict[str, SpeakerProfile] | None = None,
    ) -> dict[str, SpeakerProfile]:
        profiles: dict[str, SpeakerProfile] = {}
        if existing:
            for sid, prof in existing.items():
                profiles[sid] = SpeakerProfile(
                    speaker_id=prof.speaker_id,
                    default_label=prof.default_label,
                    custom_name=prof.custom_name,
                    color_hex=prof.color_hex,
                )

        next_idx = 1
        for seg in segments:
            sid = seg.speaker_id or "spk_1"
            if sid not in profiles:
                if sid == UNCERTAIN_SPEAKER_ID:
                    profiles[sid] = SpeakerProfile(
                        speaker_id=sid,
                        default_label="Uncertain",
                        color_hex=UNCERTAIN_SPEAKER_COLOR,
                    )
                else:
                    num = next_idx
                    m = re.search(r"(\d+)$", sid)
                    if m:
                        num = int(m.group(1))
                    profiles[sid] = SpeakerProfile(
                        speaker_id=sid,
                        default_label=f"Person {num}",
                        color_hex=speaker_color_for_index(num),
                    )
                    next_idx = max(next_idx + 1, num + 1)
            seg.speaker_label = profiles[sid].display_name
        return profiles

    def save_final_meeting(
        self,
        *,
        draft_folder: Path | None,
        started_at: datetime,
        ended_at: datetime,
        segments: list[TranscriptSegment],
        analysis: MeetingAnalysis,
        speakers: dict[str, SpeakerProfile] | None = None,
        audio_wav_path: str | None = None,
        custom_root: str = "",
        note_mode: str = "meeting",
        outputs: tuple[str, ...] | list[str] = ("full", "explanation", "summary", "tasks"),
        doc_options: DocGenOptions | None = None,
        on_stage_progress: Callable[[str], None] | None = None,
        resume_folder: Path | None = None,
        on_target: Callable[[Path], None] | None = None,
    ) -> MeetingRecord:
        # Validate before renaming the draft or committing to an export-only retry.
        opts = (
            doc_options
            if doc_options is not None
            else DocGenOptions.restore(analysis.guide_settings) if analysis.guide_settings
            else DocGenOptions(
                style=DocxStylePreset(analysis.doc_style)
                if analysis.doc_style in {e.value for e in DocxStylePreset}
                else DocxStylePreset.VISUAL_GUIDE,
                depth=ExplanationDepth(analysis.explanation_depth)
                if analysis.explanation_depth in {e.value for e in ExplanationDepth}
                else ExplanationDepth.BEGINNER,
            )
        ).with_preset_defaults()

        if "explanation" in outputs:
            analysis.guide_settings = opts.public_settings()
            unfinished = analysis.unfinished_lessons or [topic.topic for topic in analysis.topic_explanations
                          if topic.simple_meaning.startswith("Source outline. The local model did not finish")]
            if unfinished:
                raise ValueError("Explanation still needs lessons on " + ", ".join(unfinished)
                                 + ". Retry generation to reuse completed local chapters.")
            if opts.validate_content and opts.style == DocxStylePreset.COMPLETE:
                from .manuscript import validate_lessons
                if on_stage_progress:
                    on_stage_progress("Checking lesson coverage and worked examples")
                validate_lessons(analysis, opts)

        segments = correct_transcript_turns(segments, analysis.transcript_spellings)
        root = self.resolve_root(custom_root)
        is_video = note_mode == "video"
        resolved_speakers = (
            {} if is_video else self.ensure_speaker_profiles(segments, speakers)
        )

        if resume_folder is not None:
            target_dir = resume_folder
            draft_folder = resume_folder
        elif draft_folder and (draft_folder / FILE_META).exists():
            # Preserve existing folder when updating an already finalized meeting
            target_dir = draft_folder
        else:
            base_name = f"{started_at.strftime('%Y-%m-%d_%H-%M')}_{analysis.folder_slug}"
            target_dir = root / base_name
            idx = 2
            while target_dir.exists() and (draft_folder is None or target_dir != draft_folder):
                target_dir = root / f"{base_name}_{idx}"
                idx += 1

        if draft_folder and draft_folder.exists() and draft_folder != target_dir:
            try:
                draft_folder.rename(target_dir)
            except OSError:
                target_dir.mkdir(parents=True, exist_ok=True)
                for item in draft_folder.iterdir():
                    if item.is_file():
                        shutil.copy2(item, target_dir / item.name)
                shutil.rmtree(draft_folder, ignore_errors=True)
        else:
            target_dir.mkdir(parents=True, exist_ok=True)

        if on_target:
            on_target(target_dir)
        wav_final = target_dir / "meeting_audio.wav"
        resolved_wav = str(wav_final) if wav_final.exists() else audio_wav_path

        duration_s = max(0, int((ended_at - started_at).total_seconds()))
        full_file = target_dir / FILE_FULL
        summary_file = target_dir / FILE_SUMMARY
        highlights_file = target_dir / FILE_HIGHLIGHTS
        explanation_pdf_file = target_dir / FILE_EXPLANATION
        explanation_md_file = target_dir / FILE_EXPLANATION_MD

        if "full" in outputs:
            full_file.write_text(
                self._build_full_md(
                    analysis.meeting_title,
                    started_at,
                    ended_at,
                    duration_s,
                    analysis.engine_used,
                    segments,
                    resolved_speakers,
                    note_mode=note_mode,
                ),
                encoding="utf-8",
            )
        if "explanation" in outputs:
            supplemental = {}
            topic_visuals = generate_topic_visuals(
                supplemental=supplemental,
                visual_deadline=getattr(analysis, "_visual_deadline", None),
                target_dir=target_dir,
                title=analysis.meeting_title,
                topics=analysis.topic_explanations,
                include_diagrams=opts.include_diagrams,
                illustrate_steps=True,
                include_screenshots=opts.include_screenshots,
                trace_changes=opts.include_examples,
                visual_manifest=opts.visual_manifest,
                public_image_terms=opts.public_image_terms,
                on_progress=on_stage_progress,
            )
            overview = analysis.class_overview.strip() or analysis.executive_summary

            blocks = build_manuscript(
                analysis.meeting_title, overview, analysis,
                [(path, caption) for path, _, caption in topic_visuals], opts, supplemental=supplemental,
            )
            with TemporaryDirectory(dir=target_dir) as tmp:
                staging = Path(tmp)
                write_markdown(staging / explanation_md_file.name, blocks, asset_base=target_dir)
                render_pdf(staging / explanation_pdf_file.name, analysis.meeting_title, blocks, on_stage_progress)
                if on_stage_progress:
                    on_stage_progress("Inspecting the explanation PDF")
                destinations = [explanation_md_file, explanation_pdf_file]
                if opts.export_docx:
                    if on_stage_progress:
                        on_stage_progress("Building editable Word document and comparing exports")
                    word = explanation_pdf_file.with_suffix(".docx")
                    render_word(staging / word.name, blocks)
                    inspect_exports(staging / explanation_pdf_file.name, staging / word.name, blocks)
                    destinations.append(word)
                else:
                    inspect_pdf(staging / explanation_pdf_file.name, blocks)
                replaced = []
                try:
                    for dest in destinations:
                        if dest.exists():
                            shutil.copy2(dest, staging / (dest.name + ".backup"))
                        (staging / dest.name).replace(dest)
                        replaced.append(dest)
                except OSError:
                    for dest in reversed(replaced):
                        backup = staging / (dest.name + ".backup")
                        if backup.exists():
                            backup.replace(dest)
                        else:
                            dest.unlink(missing_ok=True)
                    raise
            if on_stage_progress:
                on_stage_progress("Documents ready")

        if "summary" in outputs:
            summary_file.write_text(
                self._build_summary_md(
                    analysis.meeting_title, started_at, duration_s, analysis, note_mode=note_mode
                ),
                encoding="utf-8",
            )
        if "tasks" in outputs:
            highlights_file.write_text(
                self._build_highlights_md(
                    analysis.meeting_title, started_at, analysis, note_mode=note_mode
                ),
                encoding="utf-8",
            )
        record = MeetingRecord(
            id=target_dir.name,
            title=analysis.meeting_title,
            folder_path=str(target_dir),
            folder_name=target_dir.name,
            started_at=started_at.isoformat(),
            ended_at=ended_at.isoformat(),
            duration_seconds=duration_s,
            engine_used=analysis.engine_used,
            segment_count=len(segments),
            full_notes_path=str(full_file) if "full" in outputs else "",
            summary_path=str(summary_file) if "summary" in outputs else "",
            highlights_path=str(highlights_file) if "tasks" in outputs else "",
            explanation_path=str(explanation_pdf_file) if "explanation" in outputs else "",
            note_mode=note_mode,
            audio_wav_path=resolved_wav,
            segments=segments,
            speakers=resolved_speakers,
        )
        self._write_meta_and_analysis(target_dir, record, analysis)
        if "full" not in outputs and draft_folder is not None:
            full_file.unlink(missing_ok=True)
        return record

    @staticmethod
    def _write_meta_and_analysis(
        target_dir: Path, record: MeetingRecord, analysis: MeetingAnalysis | None
    ) -> None:
        payload = asdict(record)
        if analysis is not None:
            payload["analysis"] = asdict(analysis)
        (target_dir / FILE_META).write_text(
            json.dumps(payload, indent=2), encoding="utf-8"
        )

    def apply_speaker_updates(
        self,
        record: MeetingRecord,
        rename_map: dict[str, str],
        segment_overrides: dict[str, str] | None = None,
        summarizer: SummarizerService | None = None,
        settings: EchoNoteSettings | None = None,
        reanalyze: bool = False,
    ) -> MeetingRecord:
        """Globally applies speaker renames and segment speaker fixes across all meeting files."""
        old_to_new: dict[str, str] = {}
        updated_speakers = self.ensure_speaker_profiles(record.segments, record.speakers)

        for sid, new_name in rename_map.items():
            clean = new_name.strip()
            prof = updated_speakers.get(sid)
            if prof is None:
                continue
            prev_label = prof.display_name
            prof.custom_name = clean
            next_label = prof.display_name
            if prev_label != next_label:
                old_to_new[prev_label] = next_label
            if prof.default_label != next_label:
                old_to_new[prof.default_label] = next_label

        # Ensure any newly overridden speaker IDs exist cleanly
        if segment_overrides:
            for seg in record.segments:
                new_sid = segment_overrides.get(seg.segment_id)
                if new_sid:
                    seg.speaker_id = new_sid
                    if new_sid not in updated_speakers:
                        num = len([k for k in updated_speakers if k != UNCERTAIN_SPEAKER_ID]) + 1
                        updated_speakers[new_sid] = SpeakerProfile(
                            speaker_id=new_sid,
                            default_label=f"Person {num}",
                            color_hex=speaker_color_for_index(num),
                        )

        for seg in record.segments:
            prof = updated_speakers.get(seg.speaker_id)
            if prof is not None:
                seg.speaker_label = prof.display_name

        # Load persisted analysis or update in-place cleanly (or re-analyze if requested)
        target_dir = Path(record.folder_path)
        meta_path = target_dir / FILE_META
        analysis: MeetingAnalysis | None = None

        if reanalyze and summarizer is not None and settings is not None:
            analysis = summarizer.analyze(record.segments, settings)
        elif meta_path.exists():
            try:
                raw_meta = json.loads(meta_path.read_text(encoding="utf-8"))
                raw_an = raw_meta.get("analysis")
                if isinstance(raw_an, dict):
                    analysis = MeetingAnalysis.from_dict(raw_an)
            except Exception:
                analysis = None

        if analysis is None and summarizer is not None:
            analysis = summarizer.analyze(record.segments, settings or EchoNoteSettings())

        if analysis is not None:
            analysis.meeting_title = _replace_speaker_tokens(analysis.meeting_title, old_to_new)
            analysis.executive_summary = _replace_speaker_tokens(analysis.executive_summary, old_to_new)
            analysis.topics_discussed = [_replace_speaker_tokens(t, old_to_new) for t in analysis.topics_discussed]
            analysis.decisions_made = [_replace_speaker_tokens(d, old_to_new) for d in analysis.decisions_made]
            analysis.important_points = [_replace_speaker_tokens(p, old_to_new) for p in analysis.important_points]
            analysis.action_items = [_replace_speaker_tokens(a, old_to_new) for a in analysis.action_items]
            analysis.risks_and_blockers = [_replace_speaker_tokens(r, old_to_new) for r in analysis.risks_and_blockers]
            analysis.class_overview = _replace_speaker_tokens(analysis.class_overview, old_to_new)
            analysis.action_item_entries = [
                ActionItemEntry(
                    task=_replace_speaker_tokens(e.task, old_to_new),
                    owner=_replace_speaker_tokens(e.owner, old_to_new),
                    deadline=e.deadline,
                    status=e.status,
                )
                for e in analysis.action_item_entries
            ]
            for te in analysis.topic_explanations:
                te.topic = _replace_speaker_tokens(te.topic, old_to_new)
                te.simple_meaning = _replace_speaker_tokens(te.simple_meaning, old_to_new)
                te.how_speaker_explained = _replace_speaker_tokens(te.how_speaker_explained, old_to_new)
                te.real_example = _replace_speaker_tokens(te.real_example, old_to_new)
                te.workflow_steps = [_replace_speaker_tokens(w, old_to_new) for w in te.workflow_steps]
                te.meeting_facts = [_replace_speaker_tokens(f, old_to_new) for f in te.meeting_facts]

        started = datetime.fromisoformat(record.started_at)
        ended = datetime.fromisoformat(record.ended_at)
        return self.save_final_meeting(
            outputs=[key for key, path in (("full", record.full_notes_path), ("summary", record.summary_path), ("tasks", record.highlights_path), ("explanation", record.explanation_path)) if path],
            draft_folder=target_dir,
            started_at=started,
            ended_at=ended,
            segments=record.segments,
            analysis=analysis
            or MeetingAnalysis(
                meeting_title=record.title,
                folder_slug=record.folder_name,
                executive_summary="",
                topics_discussed=[],
                decisions_made=[],
                important_points=[],
                action_items=[],
                risks_and_blockers=[],
                engine_used=record.engine_used,
            ),
            speakers=updated_speakers,
            audio_wav_path=record.audio_wav_path,
            note_mode=record.note_mode,
        )

    @staticmethod
    def export_combined_markdown(record: MeetingRecord, dest_path: Path) -> Path:
        parts: list[str] = []
        exp_md = Path(record.folder_path) / FILE_EXPLANATION_MD
        for p_str in (
            record.summary_path,
            record.highlights_path,
            str(exp_md),
            record.full_notes_path,
        ):
            if not p_str:
                continue
            p = Path(p_str)
            if p.exists():
                parts.append(p.read_text(encoding="utf-8").strip())
        dest_path.write_text("\n\n---\n\n".join(parts) + "\n", encoding="utf-8")
        return dest_path

    def load_all(self, custom_root: str = "") -> list[MeetingRecord]:
        root = self.resolve_root(custom_root)
        records: list[MeetingRecord] = []
        for d in root.iterdir():
            meta = d / FILE_META
            if d.is_dir() and meta.exists():
                try:
                    raw = json.loads(meta.read_text(encoding="utf-8"))
                    raw.pop("analysis", None)
                    raw_speakers = raw.pop("speakers", {}) or {}
                    speakers = {
                        k: SpeakerProfile(**v)
                        for k, v in raw_speakers.items()
                        if isinstance(v, dict)
                    }
                    segs = [TranscriptSegment(**s) for s in raw.pop("segments", [])]
                    mode = raw.get("note_mode", "meeting")
                    speakers = {} if mode == "video" else self.ensure_speaker_profiles(segs, speakers)
                    cur_exp = str(raw.get("explanation_path") or "")
                    if (not cur_exp or cur_exp.endswith(".md")) and (d / FILE_EXPLANATION).exists():
                        raw["explanation_path"] = str(d / FILE_EXPLANATION)
                    elif not cur_exp and (d / FILE_EXPLANATION_MD).exists():
                        raw["explanation_path"] = str(d / FILE_EXPLANATION_MD)
                    records.append(MeetingRecord(**raw, segments=segs, speakers=speakers))
                except Exception:
                    pass
        records.sort(key=lambda r: r.started_at, reverse=True)
        return records

    @staticmethod
    def _build_full_md(
        title: str,
        started: datetime,
        ended: datetime,
        duration_s: int,
        engine: str,
        segments: list[TranscriptSegment],
        speakers: dict[str, SpeakerProfile],
        note_mode: str = "meeting",
    ) -> str:
        is_video = note_mode == "video"
        spk_names = [
            p.display_name
            for k, p in speakers.items()
            if k != UNCERTAIN_SPEAKER_ID
        ]
        lines = [
            f"# {title} — {'Complete Video Notes' if is_video else 'Full Meeting Notes'}",
            "",
            f"- **Started:** {started.strftime('%Y-%m-%d %H:%M:%S')}",
            f"- **Ended:** {ended.strftime('%Y-%m-%d %H:%M:%S')}",
            f"- **Duration:** {_fmt_duration(duration_s)}",
            f"- **Mode:** {'Video / YouTube Note-Taker' if is_video else 'Meeting Notes Taker'}",
            f"- **AI Engine:** {engine}",
        ]
        if not is_video:
            lines.append(f"- **Speakers Detected:** {', '.join(spk_names) if spk_names else 'None'}")
        lines.extend([
            f"- **Total Segments:** {len(segments)}",
            "",
            "---",
            "",
            f"## {'Timestamped Video Notes' if is_video else 'Complete Transcript'}",
            "",
        ])
        if not segments:
            lines.append("_No speech content was recorded._")
        else:
            for s in segments:
                if is_video or not s.speaker_label:
                    lines.append(f"- **[{s.clock_str}]** {s.text}")
                else:
                    label = speakers[s.speaker_id].display_name if s.speaker_id in speakers else s.speaker_label
                    lines.append(f"- **[{s.clock_str}] {label}:** {s.text}")
            lines.extend([
                "",
                "---",
                "",
                f"## {'Continuous Video Notes' if is_video else 'Continuous Notes'}",
                "",
                " ".join(s.text.strip() for s in segments),
            ])
        return "\n".join(lines) + "\n"

    @staticmethod
    def _build_summary_md(
        title: str,
        started: datetime,
        duration_s: int,
        analysis: MeetingAnalysis,
        note_mode: str = "meeting",
    ) -> str:
        is_video = note_mode == "video"
        lines = [
            f"# {title} — {'Video Summary' if is_video else 'Meeting Summary'}",
            "",
            f"- **Date:** {started.strftime('%Y-%m-%d %H:%M')}",
            f"- **Duration:** {_fmt_duration(duration_s)}",
            f"- **Generated By:** {analysis.engine_used}",
            "",
            "## Executive Summary",
            "",
            analysis.executive_summary,
            "",
            f"## {'Key Topics Covered' if is_video else 'Key Topics Discussed'}",
            "",
            *(f"- {t}" for t in analysis.topics_discussed),
            "",
            f"## {'Key Conclusions & Insights' if is_video else 'Decisions Made'}",
            "",
            *(f"- {d}" for d in analysis.decisions_made),
        ]
        return "\n".join(lines) + "\n"

    @staticmethod
    def _build_highlights_md(
        title: str,
        started: datetime,
        analysis: MeetingAnalysis,
        note_mode: str = "meeting",
    ) -> str:
        is_video = note_mode == "video"
        lines = [
            f"# {title} — {'Key Takeaways & Actionable Steps' if is_video else 'Important Points & Things To Do'}",
            "",
            f"- **Date:** {started.strftime('%Y-%m-%d %H:%M')}",
            f"- **Generated By:** {analysis.engine_used}",
            "",
            "## Important Highlights",
            "",
            *(f"- **{p}**" for p in analysis.important_points),
            "",
            f"## {'Follow-Ups & Practical Steps' if is_video else 'Things To Do (Action Items)'}",
            "",
            *(f"- [ ] {a}" for a in analysis.action_items),
        ]
        if not analysis.action_items:
            lines.append("No explicit follow-up tasks were identified.")
        if analysis.practice_exercises:
            lines.extend(["", "## Suggested practice", ""])
            lines.extend(f"- {exercise}" for exercise in analysis.practice_exercises)
        if analysis.risks_and_blockers:
            lines.extend([
                "",
                f"## {'Caveats & Considerations' if is_video else 'Risks & Blockers'}",
                "",
                *(f"- {r}" for r in analysis.risks_and_blockers),
            ])
        return "\n".join(lines) + "\n"

    @staticmethod
    def _build_explanation_md(
        title: str,
        analysis: MeetingAnalysis,
        topic_visuals: list[tuple[str, str]],
    ) -> str:
        overview = analysis.class_overview.strip() or analysis.executive_summary
        lines = [
            f"# {title} — Simple Visual Concept Guide",
            "",
            overview,
            "",
            "---",
            "",
            "## Topics Covered & Visual Explanations",
            "",
        ]

        topics = analysis.topic_explanations
        if not topics:
            for idx, t in enumerate(analysis.topics_discussed, 1):
                lines.extend([
                    f"### {idx}. {t}",
                    "",
                    f"- **Simple Meaning:** {analysis.executive_summary}",
                ])
                if idx - 1 < len(topic_visuals):
                    rel, cap = topic_visuals[idx - 1]
                    lines.extend(["", f"![{cap}]({rel})"])
                lines.append("")
        else:
            covered_lower = [te.topic.lower() for te in topics]
            for idx, te in enumerate(topics, 1):
                lines.extend([
                    f"### {idx}. {te.topic}",
                    "",
                    f"- **In Simple Words:** {te.simple_meaning}",
                ])
                if idx - 1 < len(topic_visuals):
                    rel, cap = topic_visuals[idx - 1]
                    if rel:
                        lines.extend(["", f"![{cap}]({rel})", ""])
                if te.why_it_matters:
                    lines.append(f"- **Why It Matters:** {te.why_it_matters}")
                if te.how_speaker_explained:
                    lines.append(f"- **How It Works:** {te.how_speaker_explained}")
                if te.real_example:
                    lines.append(f"- **Worked Example:** {te.real_example}")
                if te.expected_result:
                    lines.append(f"- **Expected Result:** {te.expected_result}")
                if te.workflow_steps:
                    lines.append("- **Step-by-Step Guide:**")
                    for s_idx, step in enumerate(te.workflow_steps, 1):
                        lines.append(f"  {s_idx}. {step}")
                if te.before_after_table and te.before_after_table.before_rows:
                    ba = te.before_after_table
                    lines.extend(["", f"**{ba.before_title} -> {ba.after_title} ({ba.operation_label})**", ""])
                    if ba.after_headers:
                        lines.append("| " + " | ".join(ba.after_headers) + " |")
                        lines.append("| " + " | ".join("---" for _ in ba.after_headers) + " |")
                        for row in ba.after_rows:
                            lines.append("| " + " | ".join(row) + " |")
                        lines.append("")
                if analysis.code_relevant and te.code_examples:
                    for ce in te.code_examples:
                        lang_low = (ce.language or "").strip().lower()
                        if "power query" in lang_low or lang_low == "m":
                            fence = "sql" if ("select " in ce.code.lower() and "from " in ce.code.lower()) else "powerquery"
                        elif "sql" in lang_low:
                            fence = "sql"
                        elif "python" in lang_low:
                            fence = "python"
                        else:
                            fence = (lang_low.split()[0] if lang_low else "text") or "text"
                        lines.extend([
                            "",
                            f"**{ce.title} ({ce.language}):**",
                            f"```{fence}",
                            ce.code,
                            "```",
                        ])
                if te.common_mistakes:
                    lines.append(f"- **Common Mistakes:** {'; '.join(te.common_mistakes)}")
                if te.best_practices:
                    lines.append(f"- **Best Practices:** {'; '.join(te.best_practices)}")
                if te.key_takeaway:
                    lines.append(f"- **Key Takeaway:** {te.key_takeaway}")
                lines.append("")

            extra_topics = [
                t
                for t in analysis.topics_discussed
                if not any(t.lower() in c or c in t.lower() for c in covered_lower)
            ]
            if extra_topics:
                lines.extend([
                    "### Additional Topics Covered",
                    "",
                    *(f"- **{t}**" for t in extra_topics),
                    "",
                ])

        outcomes = [d for d in (analysis.decisions_made or []) if "no explicit decisions" not in d.lower()]
        if outcomes or analysis.important_points:
            lines.extend([
                "---",
                "",
                "## Key Principles & Core Takeaways",
                "",
                *(f"- {d}" for d in [*outcomes, *analysis.important_points]),
            ])
        lines.extend([
            "",
            "## Practice & Next Steps",
            "",
            *(f"- [ ] {a}" for a in (analysis.action_items or ["Review each visual diagram above and practice the worked examples."])),
        ])
        if analysis.risks_and_blockers:
            lines.extend([
                "",
                "## Common Pitfalls & Watch-Outs",
                "",
                *(f"- {r}" for r in analysis.risks_and_blockers),
            ])
        return "\n".join(lines) + "\n"

    @staticmethod
    def parse_notes_markdown_segments(
        raw_md: str,
        started_at: datetime | None = None,
    ) -> tuple[str, list[TranscriptSegment], dict[str, SpeakerProfile], str]:
        """Parses an uploaded Full Notes / Markdown file into timestamped TranscriptSegments."""
        base_dt = started_at or datetime.now()
        title_hint = ""
        note_mode = "meeting"
        segments: list[TranscriptSegment] = []
        speaker_ids: dict[str, str] = {}
        speakers: dict[str, SpeakerProfile] = {}

        ts_spk_re = re.compile(
            r"^(?:[-*]\s*)?(?:\*\*)?\[(\d{1,2}:\d{2}(?::\d{2})?)\](?:\*\*)?\s+(?:\*\*)?([^:*\n]{1,48}):(?:\*\*)?\s*(.+)$"
        )
        ts_only_re = re.compile(
            r"^(?:[-*]\s*)?(?:\*\*)?\[(\d{1,2}:\d{2}(?::\d{2})?)\](?:\*\*)?\s+(.+)$"
        )

        def parse_offset(clock: str) -> float:
            parts = [int(x) for x in clock.split(":")]
            if len(parts) == 3:
                return float(parts[0] * 3600 + parts[1] * 60 + parts[2])
            if len(parts) == 2:
                return float(parts[0] * 60 + parts[1])
            return 0.0

        def get_speaker_id(label: str) -> str:
            clean = label.strip() or "Person 1"
            if clean not in speaker_ids:
                sid = f"spk_{len(speaker_ids) + 1}"
                speaker_ids[clean] = sid
                speakers[sid] = SpeakerProfile(
                    speaker_id=sid,
                    default_label=clean,
                    custom_name="" if clean.startswith("Person ") else clean,
                    color_hex=speaker_color_for_index(len(speaker_ids) - 1),
                )
            return speaker_ids[clean]

        saw_timestamped_no_speaker = False
        for raw_line in raw_md.splitlines():
            line = raw_line.strip()
            if not line or line == "---":
                continue
            if line.startswith("# "):
                if not title_hint:
                    raw_t = line[2:].strip()
                    title_hint = re.sub(
                        r"\s+[—-]\s+(?:Full Meeting Notes|Complete Video Notes|Meeting Summary).*$",
                        "",
                        raw_t,
                        flags=re.IGNORECASE,
                    ).strip()
                continue
            if "mode:" in line.lower() and "video" in line.lower():
                note_mode = "video"
                continue
            if line.startswith("- **") and any(
                k in line
                for k in (
                    "Started:**",
                    "Ended:**",
                    "Duration:**",
                    "AI Engine:**",
                    "Speakers Detected:**",
                    "Total Segments:**",
                    "Segments Captured:**",
                    "Mode:**",
                    "Date:**",
                )
            ):
                continue
            if line.startswith("## "):
                low_h = line.lower()
                if any(
                    h in low_h
                    for h in ("continuous video notes", "continuous notes", "speaker breakdown", "full unbroken notes")
                ):
                    if low_h == "## continuous video notes" and not segments:
                        note_mode = "video"
                        continue
                    break
                if any(
                    h in low_h
                    for h in ("complete transcript", "timestamped video notes", "chronological transcript")
                ):
                    continue

            m_spk = ts_spk_re.match(line)
            if m_spk:
                offset = parse_offset(m_spk.group(1))
                sp_label = m_spk.group(2).strip()
                txt = m_spk.group(3).strip()
                if txt:
                    sid = get_speaker_id(sp_label)
                    segments.append(
                        TranscriptSegment(
                            timestamp=(base_dt + timedelta(seconds=offset)).isoformat(),
                            source="file",
                            speaker_id=sid,
                            speaker_label=sp_label,
                            text=txt,
                            offset_seconds=offset,
                        )
                    )
                continue

            m_ts = ts_only_re.match(line)
            if m_ts:
                saw_timestamped_no_speaker = True
                offset = parse_offset(m_ts.group(1))
                txt = m_ts.group(2).strip()
                if txt:
                    segments.append(
                        TranscriptSegment(
                            timestamp=(base_dt + timedelta(seconds=offset)).isoformat(),
                            source="video" if note_mode == "video" else "file",
                            speaker_id="spk_1",
                            speaker_label="" if note_mode == "video" else "Speaker 1",
                            text=txt,
                            offset_seconds=offset,
                        )
                    )
                continue

            clean_line = re.sub(r"^#{2,6}\s+", "", line)
            clean_line = re.sub(r"^[-*]\s+", "", clean_line).strip()
            clean_line = clean_line.replace("**", "").strip()
            if len(clean_line) >= 8 and not clean_line.lower().startswith("no speech content"):
                offset = float(len(segments) * 20)
                segments.append(
                    TranscriptSegment(
                        timestamp=(base_dt + timedelta(seconds=offset)).isoformat(),
                        source="file",
                        speaker_id="spk_1",
                        speaker_label="" if note_mode == "video" else "Speaker 1",
                        text=clean_line,
                        offset_seconds=offset,
                    )
                )

        if saw_timestamped_no_speaker and not speaker_ids:
            note_mode = "video"
            speakers = {}
        return title_hint, segments, speakers, note_mode
