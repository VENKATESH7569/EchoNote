from __future__ import annotations

from .diagnostics import failure, log

import os
from concurrent.futures import CancelledError, ThreadPoolExecutor
from copy import deepcopy
import re
import queue
import shutil
import threading
import wave
from datetime import datetime, timedelta
from pathlib import Path

from PySide6.QtCore import QObject, QTimer, Signal

from .asr_engine import AsrEngine
from .audio_capture import AudioChunk, WindowsAudioCapture
from .media_extractor import (
    download_video_source,
    extract_audio_from_media,
    is_media_url,
)
from .model_manager import ASR_PRESETS, LLM_PRESETS, ModelManager
from .models import (
    AppMode,
    AudioCaptureMode,
    DocGenOptions,
    EchoNoteSettings,
    ListenerStatus,
    LlmBackendMode,
    MeetingRecord,
    SpeakerProfile,
    TranscriptSegment,
    speaker_color_for_index,
)
from .storage import FILE_FULL, MeetingStorage
from .summarizer import SummarizerService
from .security import redact_sensitive_text


class EchoNoteController(QObject):
    """Thread-safe coordinator for audio capture, neural ASR, speaker diarization, and notes."""

    state_changed = Signal()
    rms_changed = Signal(float)
    transcript_added = Signal(object)
    status_banner_changed = Signal(str)
    download_progress_changed = Signal(float, str)
    llm_download_progress_changed = Signal(float, str)
    document_progress = Signal(str, int)
    meeting_saved = Signal(object)
    speakers_review_requested = Signal(object)
    meeting_updated = Signal(object)
    library_updated = Signal(list)
    error_occurred = Signal(str)

    def __init__(
        self,
        model_manager: ModelManager | None = None,
        storage: MeetingStorage | None = None,
        auto_download_missing: bool | None = None,
    ) -> None:
        super().__init__()
        self.settings = EchoNoteSettings.load()
        self.model_manager = model_manager or ModelManager()
        self.asr = AsrEngine()
        self.summarizer = SummarizerService(self.model_manager)
        self.storage = storage or MeetingStorage()
        self._auto_download_missing = (
            (not os.environ.get("PYTEST_CURRENT_TEST"))
            if auto_download_missing is None
            else auto_download_missing
        )
        self._generation_pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="EchoNote-Documents")
        self._generation_lock = threading.Lock()
        self._generation_count = 0
        self._failed_documents = []
        self._retry_capture = None
        self._retry_save = None
        self._active_document_cancel = None
        self.background_message = ""
        self.document_percent = -1
        self._open_explanation_id = None
        self.capture = WindowsAudioCapture(
            on_chunk=self._enqueue_chunk,
            on_event=self._on_capture_event,
        )

        self.status = ListenerStatus.IDLE
        self._status_before_pause = ListenerStatus.LISTENING
        self.current_rms = 0.0
        self.status_banner = ""
        self.is_downloading = False
        self.is_downloading_llm = False
        self.cached_live_speakers = {}
        self.segments: list[TranscriptSegment] = []
        self.meetings: list[MeetingRecord] = []

        self._session_start: datetime | None = None
        self._active_segment_start: datetime | None = None
        self._accumulated_elapsed_s = 0.0
        self._draft_folder: Path | None = None
        self._wav_writer: wave.Wave_write | None = None
        self._wav_path: Path | None = None

        self._auto_speech_frames = 0
        self._last_speech_time: datetime | None = None

        self._chunk_queue: queue.Queue[AudioChunk | None] = queue.Queue(maxsize=128)
        self._draining_recording = False
        self._worker_stop = threading.Event()
        self._worker = threading.Thread(
            target=self._chunk_worker, daemon=True, name="EchoNote-AsrWorker"
        )
        self._worker.start()

        self._settings_timer = QTimer(self)
        self._settings_timer.setSingleShot(True)
        self._settings_timer.setInterval(200)
        self._settings_timer.timeout.connect(lambda: self.settings.save())
        self._ui_timer = QTimer(self)
        self._ui_timer.setInterval(1000)
        self._ui_timer.timeout.connect(self.capture.refresh_output)
        self._ui_timer.timeout.connect(lambda: self.state_changed.emit())

    def initialize(self) -> None:
        self.refresh_library()
        if self._auto_download_missing:
            self._auto_download_missing_models()
        else:
            self.load_saved_asr_async()

    def _auto_download_missing_models(self) -> None:
        asr_missing = not self.model_manager.is_ready(self.settings.asr_preset)
        spk_missing = (
            self.settings.enable_speaker_diarization
            and not self.model_manager.resolve_speaker_model()
        )
        if asr_missing or spk_missing:
            self.download_selected_model(auto_llm_after=True, silent_errors=True)
            return

        self.load_saved_asr_async()
        if not self.model_manager.is_llm_ready(self.settings.local_llm_preset):
            try:
                free_b = shutil.disk_usage(self.model_manager.get_models_root()).free
                if free_b >= 4 * 1024 * 1024 * 1024:
                    self.download_selected_llm_model(silent_errors=True)
            except Exception:
                pass

    def _elapsed_offset_seconds(self) -> float:
        if self._session_start is None:
            return 0.0
        if self.status == ListenerStatus.PAUSED or self._active_segment_start is None:
            return max(0.0, self._accumulated_elapsed_s)
        delta = (datetime.now() - self._active_segment_start).total_seconds()
        return max(0.0, self._accumulated_elapsed_s + max(0.0, delta))

    def elapsed_seconds(self) -> int:
        return int(self._elapsed_offset_seconds())

    def live_speaker_profiles(self) -> dict[str, SpeakerProfile]:
        return self.asr.get_detected_speakers()

    def set_note_mode(self, mode: AppMode) -> None:
        if self.status in (
            ListenerStatus.LISTENING,
            ListenerStatus.PAUSED,
            ListenerStatus.STANDBY,
            ListenerStatus.PROCESSING,
        ):
            return
        self.settings.note_mode = mode
        if mode == AppMode.VIDEO and self.settings.capture_mode == AudioCaptureMode.SYSTEM_AND_MIC:
            # Video/YouTube notes should ignore room mic by default unless user explicitly chooses mic
            self.settings.capture_mode = AudioCaptureMode.SYSTEM_ONLY
        self.settings.save()
        self.state_changed.emit()

    def set_capture_mode(self, mode: AudioCaptureMode) -> None:
        if self.status in (ListenerStatus.LISTENING, ListenerStatus.PAUSED, ListenerStatus.STANDBY):
            return
        self.settings.capture_mode = mode
        self.settings.save()
        self.state_changed.emit()

    def update_settings(self, **kwargs: object) -> None:
        preset_changed = "asr_preset" in kwargs and kwargs["asr_preset"] != self.settings.asr_preset
        for k, v in kwargs.items():
            setattr(self.settings, k, v)
        if all(key == "outputs" or key.startswith("doc_") for key in kwargs):
            self._settings_timer.start()
        else:
            self.settings.save()
        if preset_changed:
            self.load_saved_asr_async()
        self.state_changed.emit()

    def wipe_saved_api_keys(self) -> None:
        self.settings.nvidia_api_key = ""
        self.settings.gemini_api_key = ""
        self.settings.groq_api_key = ""
        self.settings.save()
        self._set_banner("All saved API keys wiped from encrypted vault.")
        self.state_changed.emit()

    def load_saved_asr_async(self) -> None:
        def job() -> None:
            resolved = self.model_manager.resolve_preset(self.settings.asr_preset)
            if resolved is None:
                self._set_banner(
                    f"Download {ASR_PRESETS[self.settings.asr_preset].display_name} once for offline speech & speaker ID."
                )
                self.state_changed.emit()
                return
            try:
                self._set_banner("Loading speech & voice-diarization models...")
                if (
                    self.settings.enable_speaker_diarization
                    and (not resolved.speaker_model or "titanet_large" not in resolved.speaker_model.lower())
                ):
                    try:
                        from dataclasses import replace

                        spk_path = self.model_manager.ensure_speaker_model(
                            lambda _p, msg: self._set_banner(msg)
                        )
                        resolved = replace(resolved, speaker_model=spk_path)
                    except Exception:
                        pass
                self.asr.load_models(resolved)
                spk_note = (
                    "Neural Speaker ID active"
                    if self.asr.diarizer.has_neural_extractor
                    else "Acoustic Speaker ID active"
                )
                self._set_banner(
                    f"{ASR_PRESETS[self.settings.asr_preset].display_name} ready  •  {spk_note}"
                )
            except Exception as exc:
                self._set_banner(f"Model load error: {exc}")
            self.state_changed.emit()

        threading.Thread(target=job, daemon=True).start()

    def download_selected_model(
        self,
        _checked: bool = False,
        *,
        auto_llm_after: bool = False,
        silent_errors: bool = False,
    ) -> None:
        if self.is_downloading:
            return
        self.is_downloading = True
        self.state_changed.emit()

        def job() -> None:
            downloaded_ok = False
            try:
                resolved = self.model_manager.download_preset(
                    self.settings.asr_preset,
                    on_progress=lambda p, msg: self.download_progress_changed.emit(p, msg),
                    include_speaker_model=True,
                )
                self.asr.load_models(resolved)
                downloaded_ok = True
                self._set_banner(
                    f"{ASR_PRESETS[self.settings.asr_preset].display_name} + Speaker Diarization ready offline!"
                )
            except Exception as exc:
                if silent_errors:
                    self._set_banner(f"Auto-download paused: {exc}")
                else:
                    self.error_occurred.emit(f"Download failed: {exc}")
            finally:
                self.is_downloading = False
                self.state_changed.emit()
            if (
                auto_llm_after
                and downloaded_ok
                and not self.model_manager.is_llm_ready(self.settings.local_llm_preset)
            ):
                try:
                    free_b = shutil.disk_usage(self.model_manager.get_models_root()).free
                    if free_b >= 4 * 1024 * 1024 * 1024:
                        self.download_selected_llm_model(silent_errors=True)
                except Exception:
                    pass

        threading.Thread(target=job, daemon=True).start()

    def download_selected_llm_model(
        self, _checked: bool = False, *, silent_errors: bool = False
    ) -> None:
        if self.is_downloading_llm:
            return
        self.is_downloading_llm = True
        self.state_changed.emit()

        def job() -> None:
            try:
                spec = LLM_PRESETS[self.settings.local_llm_preset]
                self.model_manager.download_llm_preset(
                    self.settings.local_llm_preset,
                    on_progress=lambda p, msg: self.llm_download_progress_changed.emit(p, msg),
                )
                self._set_banner(f"{spec.display_name} ready offline for AI summaries!")
            except Exception as exc:
                if silent_errors:
                    self._set_banner(f"Summarizer auto-download paused: {exc}")
                else:
                    self.error_occurred.emit(f"Summarizer download failed: {exc}")
            finally:
                self.is_downloading_llm = False
                self.state_changed.emit()

        threading.Thread(target=job, daemon=True).start()

    def start_listening(self, standby: bool = False) -> None:
        if self.status != ListenerStatus.IDLE:
            return
        if self._retry_save:
            self._set_banner("Retry saving the previous recording before starting another.")
            return
        self._retry_capture = None
        try:
            self._start_capture(standby)
        except Exception as exc:
            self.capture.stop()
            self._capture_failed(standby, str(exc))

    def _capture_failed(self, standby, error):
        self.status = ListenerStatus.IDLE
        self._retry_capture = standby
        if self._wav_writer is not None:
            self._wav_writer.close()
            self._wav_writer = None
        self._set_banner(f"Recording could not start. {error} Check the device and retry.")
        self.state_changed.emit()

    def _start_capture(self, standby):
        if not self.asr.is_ready:
            resolved = self.model_manager.resolve_preset(self.settings.asr_preset)
            if resolved is not None:
                self.asr.load_models(resolved)

        self.asr.reset_diarization()
        self.segments.clear()
        self.cached_live_speakers = {}
        self._auto_speech_frames = 0
        self._last_speech_time = None

        if standby:
            self.status = ListenerStatus.STANDBY
            self._session_start = None
            self._active_segment_start = None
            self._accumulated_elapsed_s = 0.0
            self._draft_folder = None

        ok = self.capture.start(
            capture_mic=self.settings.capture_mic,
            capture_system=self.settings.capture_system,
        )
        if not ok:
            self._capture_failed(standby, "Windows audio capture is unavailable.")
            return
        else:
            if not standby:
                self._begin_active_session()
            self._ui_timer.start()
            mode_txt = (
                "System Audio Only (Mic OFF)"
                if self.settings.capture_mode == AudioCaptureMode.SYSTEM_ONLY
                else "System + Mic"
                if self.settings.capture_mode == AudioCaptureMode.SYSTEM_AND_MIC
                else "Mic Only"
            )
            self._set_banner(f"Recording live — Source: {mode_txt}")
        self.state_changed.emit()

    def _begin_active_session(self) -> None:
        now = datetime.now()
        self._session_start = now
        self._active_segment_start = now
        self._accumulated_elapsed_s = 0.0
        self.status = ListenerStatus.LISTENING
        self._draft_folder = self.storage.create_draft_folder(
            now, self.settings.custom_meetings_root
        )
        if self.settings.save_audio_backup and self._draft_folder is not None:
            self._wav_path = self._draft_folder / "meeting_audio.wav"
            wf = wave.open(str(self._wav_path), "wb")
            wf.setnchannels(1)
            wf.setsampwidth(2)
            wf.setframerate(16000)
            self._wav_writer = wf

    def toggle_pause(self) -> None:
        if self.status in (ListenerStatus.LISTENING, ListenerStatus.STANDBY):
            self._status_before_pause = self.status
            if self._active_segment_start is not None:
                self._accumulated_elapsed_s += (
                    datetime.now() - self._active_segment_start
                ).total_seconds()
                self._active_segment_start = None
            self.current_rms = 0.0
            self.rms_changed.emit(0.0)
            self.capture.set_paused(True)
            self.status = ListenerStatus.PAUSED
            self._set_banner("Meeting paused. Click Resume when ready.")
        elif self.status == ListenerStatus.PAUSED:
            self.capture.set_paused(False)
            self.status = self._status_before_pause
            if self.status == ListenerStatus.LISTENING:
                self._active_segment_start = datetime.now()
            self._set_banner("Resumed listening to meeting.")
        self.state_changed.emit()

    def cancel_document_generation(self):
        with self._generation_lock:
            if self._active_document_cancel is not None:
                self._active_document_cancel.set()

    @property
    def retry_label(self):
        if self.status in (ListenerStatus.STANDBY, ListenerStatus.LISTENING, ListenerStatus.PAUSED) and self.capture.needs_retry:
            return "Reconnect audio"
        if self.status != ListenerStatus.IDLE:
            return ""
        if self._retry_save:
            return "Retry saving recording"
        if self._retry_capture is not None:
            return "Retry audio capture"
        if self._failed_documents and not self._generation_count:
            return "Retry: " + self._failed_documents[0][0]
        return ""

    def retry_failed(self):
        log.info('retry.requested')
        if not self.retry_label:
            return
        if self.capture.needs_retry:
            self.capture.refresh_output()
            self.state_changed.emit()
        elif self._retry_save:
            retry = self._retry_save
            self._retry_save = None
            self.status = ListenerStatus.PROCESSING
            self.state_changed.emit()
            threading.Thread(target=retry, daemon=True).start()
        elif self._retry_capture is not None:
            self.start_listening(self._retry_capture)
        else:
            label, work, open_document = self._failed_documents.pop(0)
            return self._enqueue_documents(label, work, open_document=open_document)

    def _save_documents(self, progress, **kwargs):
        # Preserve the analysis and exact destination across export failures.
        def save(report):
            def ready(folder):
                kwargs["resume_folder"] = folder
                if hasattr(report, "retry"):
                    report.retry = save
                log.info("export.start")

            log.info("documents.validate")
            return self.storage.save_final_meeting(
                **kwargs, on_stage_progress=report, on_target=ready,
            )
        return save(progress)

    def _enqueue_documents(self, label, work, *, open_document=False):
        with self._generation_lock:
            self._generation_count += 1
            if self._generation_count == 1:
                self.background_message = label
        self.state_changed.emit()

        cancelled = threading.Event()

        def check_cancel():
            if cancelled.is_set():
                raise CancelledError()

        def progress(message):
            check_cancel()
            safe = redact_sensitive_text(message)
            percent = self.document_percent
            section = re.search(r"section (\d+)/(\d+)", safe, re.I)
            media = re.search(r"\((\d+)%\)", safe)
            topic = re.search(r"topic (\d+)/(\d+)", safe, re.I)
            if topic:
                index, total = map(int, topic.groups())
                percent = max(percent, 58 + 31 * (index - 1) // max(1, total))
            elif section:
                index, total = map(int, section.groups())
                start, span = (45, 13) if "Auditing" in safe else (25, 20)
                percent = max(percent, start + span * (index - 1) // max(1, total))
            elif media:
                percent = max(percent, min(24, int(media[1]) // 4))
            elif "selected notes" in safe or "Using timestamped" in safe:
                percent = max(percent, 25)
            elif "Checking explicit" in safe or "overview of all sections" in safe:
                percent = max(percent, 85)
            elif "diagram" in safe.lower():
                percent = max(percent, 90)
            elif "pdf" in safe.lower() or safe == "Document ready":
                percent = max(percent, 95)
            if (self.background_message, self.document_percent) != (safe, percent):
                self.background_message, self.document_percent = safe, percent
                self.document_progress.emit(safe, percent)

        progress.check_cancel = check_cancel
        progress.retry = work

        def run():
            with self._generation_lock:
                self._active_document_cancel = cancelled
            self.document_percent = 0
            result = label
            finished = False
            try:
                log.info('documents.start')
                self.document_progress.emit(label, 0)
                progress(label)
                record = work(progress)
                log.info('documents.saved')
                progress.retry = lambda _: record
                if open_document:
                    self._open_explanation_id = record.id
                self.refresh_library()
                self.meeting_saved.emit(record)
                if record.speakers and record.segments:
                    self.speakers_review_requested.emit(record)
                finished = True
                result = f'Saved "{record.title}" in Meetings.'
            except CancelledError:
                result = "Document generation cancelled."
            except Exception as exc:
                failure('documents', exc)
                with self._generation_lock:
                    self._failed_documents.append((label, progress.retry, open_document))
                result = redact_sensitive_text(f"{label}: {exc}")
                self.error_occurred.emit(result)
            finally:
                with self._generation_lock:
                    self._active_document_cancel = None
                    self._generation_count -= 1
                    self.background_message = result
                    self.document_percent = 100 if finished else -1
                self.document_progress.emit(result, self.document_percent)
                self.state_changed.emit()

        return self._generation_pool.submit(run)

    def stop_and_save_async(self) -> None:
        if self.status in (ListenerStatus.IDLE, ListenerStatus.PROCESSING):
            return
        was_standby = self.status == ListenerStatus.STANDBY
        ended_at = datetime.now()
        self._draining_recording = self.status == ListenerStatus.LISTENING
        self.status = ListenerStatus.PROCESSING
        self._ui_timer.stop()
        self._set_banner("Saving the complete transcript…")
        self.state_changed.emit()

        def job() -> None:
            self.capture.stop()
            self._chunk_queue.join()
            self._draining_recording = False
            if self._wav_writer is not None:
                try:
                    self._wav_writer.close()
                except Exception:
                    pass
                self._wav_writer = None

            if was_standby or self._session_start is None:
                self.status = ListenerStatus.IDLE
                self.current_rms = 0.0
                self.rms_changed.emit(0.0)
                self._set_banner("Background standby stopped.")
                self.state_changed.emit()
                return

            is_video = self.settings.note_mode == AppMode.VIDEO
            diarize = (not is_video) and self.settings.enable_speaker_diarization
            if self.asr.is_ready:
                rem = self.asr.flush_all(
                    groq_api_key=self.settings.groq_api_key,
                    use_groq_boost=self.settings.use_groq_stt_boost,
                    enable_diarization=diarize,
                )
                offset_s = self._elapsed_offset_seconds()
                for r in rem:
                    seg = TranscriptSegment(
                        timestamp=datetime.now().isoformat(),
                        source=r.source,
                        speaker_id=r.speaker_id,
                        speaker_label=r.speaker_label,
                        confidence=r.confidence,
                        text=r.text,
                        offset_seconds=offset_s,
                    )
                    self.segments.append(seg)
                    self.transcript_added.emit(seg)

            segs_copy = list(self.segments)
            if (not is_video) and self.settings.enable_speaker_diarization and segs_copy:
                segs_copy, speakers = self.asr.diarizer.recluster_session(segs_copy)
                self.segments = list(segs_copy)
            else:
                speakers = {} if is_video else self.asr.get_detected_speakers()
            opts = self.settings.build_doc_options()
            if self._draft_folder is None:
                self._draft_folder = self.storage.create_draft_folder(
                    self._session_start, self.settings.custom_meetings_root
                )
            self.storage.write_incremental_notes(
                self._draft_folder, self._session_start, segs_copy, self.settings.note_mode.value
            )
            source_markdown = (self._draft_folder / FILE_FULL).read_text(encoding="utf-8")
            folder, started_at = self._draft_folder, self._session_start
            wav_path = str(self._wav_path) if self._wav_path else None
            settings = deepcopy(self.settings)
            speakers = deepcopy(speakers)
            segs_copy = deepcopy(segs_copy)

            def generate(progress):
                analysis = self.summarizer.analyze(
                    segs_copy,
                    settings,
                    video_mode=is_video,
                    prefer_local_review=True,
                    require_review=settings.llm_backend == LlmBackendMode.ON_DEVICE_LLM,
                    source_markdown=source_markdown,
                    doc_options=opts,
                    on_stage_progress=progress,
                )
                return self._save_documents(progress,
                    outputs=settings.outputs,
                    draft_folder=folder,
                    started_at=started_at,
                    ended_at=ended_at,
                    segments=segs_copy,
                    analysis=analysis,
                    speakers=speakers,
                    audio_wav_path=wav_path,
                    custom_root=settings.custom_meetings_root,
                    note_mode=settings.note_mode.value,
                    doc_options=opts,
                )

            self._draft_folder = None
            self._session_start = None
            self._active_segment_start = None
            self._accumulated_elapsed_s = 0.0
            self._wav_path = None
            self.current_rms = 0.0
            self.rms_changed.emit(0.0)
            self.status = ListenerStatus.IDLE
            self._set_banner("Transcript saved. Ready for another meeting.")
            self._enqueue_documents(f"Generating notes for {folder.name}", generate)

        def save_with_feedback() -> None:
            try:
                job()
            except Exception as exc:
                self._draining_recording = False
                self.status = ListenerStatus.IDLE
                self.current_rms = 0.0
                self.rms_changed.emit(0.0)
                failure('transcript.save', exc)
                self._retry_save = save_with_feedback
                message = f"Save interrupted: {exc}"
                if self._draft_folder and (self._draft_folder / FILE_FULL).is_file():
                    message += f" Open the saved notes to retry: {self._draft_folder / FILE_FULL}"
                self._set_banner(message)
                self.error_occurred.emit(message)
                self.state_changed.emit()

        threading.Thread(target=save_with_feedback, daemon=True).start()

    def import_wav_async(self, wav_path: str) -> None:
        self.import_media_async(wav_path)

    def import_media_async(self, source: str, force_video_mode: bool | None = None) -> None:
        if self.status != ListenerStatus.IDLE:
            return
        is_url = is_media_url(source)
        is_video = (
            (self.settings.note_mode == AppMode.VIDEO)
            if force_video_mode is None
            else force_video_mode
        )
        settings = deepcopy(self.settings)

        def job(progress):
            asr = AsrEngine()
            temp_dl: Path | None = None
            try:
                media_path = source.strip()
                progress_callback = lambda _p, msg: progress(msg)
                video = download_video_source(media_path, progress_callback, prefer_captions=is_video) if is_url else None
                title_hint = video.title if video else ""
                now = datetime.now()
                diarize = (not is_video) and settings.enable_speaker_diarization
                if video and video.captions:
                    progress("Using timestamped YouTube captions")
                    media_duration_s = round(video.duration)
                    speakers = {}
                    segs = [TranscriptSegment((now + timedelta(seconds=t)).isoformat(),
                              "video", text, speaker_id="", speaker_label="", offset_seconds=t)
                            for t, text in video.captions]
                else:
                    if video and video.audio:
                        temp_dl = video.audio
                        media_path = str(temp_dl)
                    resolved = self.model_manager.resolve_preset(settings.asr_preset)
                    if resolved is None:
                        raise RuntimeError("Download a speech model in AI & Models first.")
                    asr.load_models(resolved)
                    samples, extracted_title = extract_audio_from_media(
                        media_path,
                        on_progress=lambda _p, msg: progress(msg),
                    )
                    if not title_hint and is_video:
                        title_hint = extracted_title

                    res = asr.transcribe_samples(
                        samples,
                        on_progress=lambda p: progress(
                            f"{'Generating video notes' if is_video else 'Transcribing & identifying speakers'} ({int(p * 100)}%)..."
                        ),
                        groq_api_key=settings.groq_api_key,
                        use_groq_boost=settings.use_groq_stt_boost,
                        enable_diarization=diarize,
                        source="video" if is_video else "file",
                    )
                    media_duration_s = max(1, int(round(len(samples) / 16000.0)))
                    segs = [
                        TranscriptSegment(
                            timestamp=(now + timedelta(seconds=r.offset_seconds)).isoformat(),
                            source=r.source,
                            speaker_id=r.speaker_id,
                            speaker_label=r.speaker_label,
                            confidence=r.confidence,
                            text=r.text,
                            offset_seconds=r.offset_seconds,
                        )
                        for r in res
                    ]
                    # transcribe_samples already assigns and reclusters every recognized turn.
                    speakers = asr.get_detected_speakers() if diarize else {}
                del asr
                def generate(progress):
                    progress.retry = generate
                    progress("Generating selected notes and explanations...")
                    opts = settings.build_doc_options()
                    analysis = self.summarizer.analyze(
                        segs,
                        settings,
                        title_hint=title_hint,
                        video_mode=is_video,
                        prefer_local_review=True,
                        doc_options=opts,
                        on_stage_progress=progress,
                    )
                    record = self._save_documents(progress,
                        outputs=settings.outputs,
                        draft_folder=None,
                        started_at=now,
                        ended_at=now + timedelta(seconds=media_duration_s),
                        segments=segs,
                        analysis=analysis,
                        speakers=speakers,
                        audio_wav_path=media_path if not is_url and Path(media_path).suffix.lower() == ".wav" else None,
                        custom_root=settings.custom_meetings_root,
                        note_mode=AppMode.VIDEO.value if is_video else AppMode.MEETING.value,
                        doc_options=opts,
                    )
                    return record
                return generate(progress)
            finally:
                if temp_dl is not None:
                    shutil.rmtree(temp_dl.parent, ignore_errors=True)
        self._enqueue_documents("Importing media", job)

    def create_from_notes_markdown(
        self,
        md_path: str | Path,
        doc_options: DocGenOptions | None = None,
        *, settings=None, progress=None, source_text: str | None = None,
    ) -> MeetingRecord:
        """Converts an uploaded Full Notes / Markdown file into a full folder with explanation.pdf & diagrams."""
        settings = settings or deepcopy(self.settings)
        progress = progress or self._set_banner
        p = Path(md_path)
        raw_md = source_text if source_text is not None else p.read_text(encoding="utf-8")
        now = datetime.now()
        title_hint, segs, speakers, detected_mode = MeetingStorage.parse_notes_markdown_segments(
            raw_md, started_at=now
        )
        if not title_hint:
            title_hint = p.stem.replace("_", " ").strip() or "Uploaded Class Notes"
        is_video = detected_mode == AppMode.VIDEO.value
        if not segs:
            raise ValueError("The uploaded Markdown file contains no readable notes or sentences.")

        max_offset = max((s.offset_seconds or 0.0) for s in segs)
        duration_s = max(60, int(round(max_offset)) if max_offset > 0 else len(segs) * 20)
        opts = doc_options or settings.build_doc_options()
        analysis = self.summarizer.analyze(
            segs,
            settings,
            title_hint=title_hint,
            source_markdown=raw_md,
            require_review=doc_options is not None,
            video_mode=is_video,
            doc_options=opts,
            on_stage_progress=progress,
        )
        record = self._save_documents(progress,
            outputs=settings.outputs,
            draft_folder=None,
            started_at=now,
            ended_at=now + timedelta(seconds=duration_s),
            segments=segs,
            analysis=analysis,
            speakers=speakers,
            custom_root=settings.custom_meetings_root,
            note_mode=detected_mode,
            doc_options=opts,
        )
        return record

    def create_from_notes_markdown_async(
        self,
        md_path: str | Path,
        doc_options: DocGenOptions | None = None,
        *, guide_requested: bool = False, source_text: str | None = None,
    ) -> None:
        if self.status != ListenerStatus.IDLE:
            return
        settings = deepcopy(self.settings)
        if guide_requested and "explanation" not in settings.outputs:
            settings.outputs.append("explanation")
        self._enqueue_documents(
            f"Generating notes for {Path(md_path).name}",
            lambda progress: self.create_from_notes_markdown(
                md_path, doc_options=doc_options, settings=settings, progress=progress, source_text=source_text
            ),
            open_document="explanation" in settings.outputs,
        )

    def apply_speaker_updates_async(
        self,
        record: MeetingRecord,
        rename_map: dict[str, str],
        segment_overrides: dict[str, str] | None = None,
        reanalyze: bool = False,
    ) -> None:
        def job() -> None:
            updated = self.storage.apply_speaker_updates(
                record=record,
                rename_map=rename_map,
                segment_overrides=segment_overrides,
                summarizer=self.summarizer,
                settings=self.settings,
                reanalyze=reanalyze,
            )
            self.refresh_library()
            self.meeting_updated.emit(updated)

        threading.Thread(target=job, daemon=True).start()

    def reassign_segment_speaker(
        self,
        record: MeetingRecord,
        segment_id: str,
        target_speaker_id: str,
    ) -> MeetingRecord:
        if target_speaker_id == "__new__":
            existing_nums = [
                int(k.split("_")[1])
                for k in record.speakers
                if k.startswith("spk_") and k.split("_")[1].isdigit()
            ]
            next_num = (max(existing_nums) + 1) if existing_nums else 1
            target_speaker_id = f"spk_{next_num}"
            record.speakers[target_speaker_id] = SpeakerProfile(
                speaker_id=target_speaker_id,
                default_label=f"Person {next_num}",
                color_hex=speaker_color_for_index(next_num),
            )

        updated = self.storage.apply_speaker_updates(
            record=record,
            rename_map={},
            segment_overrides={segment_id: target_speaker_id},
            summarizer=self.summarizer,
            settings=self.settings,
            reanalyze=True,
        )
        self.refresh_library()
        self.meeting_updated.emit(updated)
        return updated

    def resummarize_async(self, record: MeetingRecord) -> None:
        def job() -> None:
            updated = self.storage.apply_speaker_updates(
                record=record,
                rename_map={},
                segment_overrides=None,
                summarizer=self.summarizer,
                settings=self.settings,
                reanalyze=True,
            )
            self.refresh_library()
            self.meeting_updated.emit(updated)

        threading.Thread(target=job, daemon=True).start()

    def delete_meeting(self, record: MeetingRecord) -> None:
        shutil.rmtree(record.folder_path, ignore_errors=True)
        self.refresh_library()

    def flush_ui_library(self) -> int:
        """Hides all currently visible meeting folders from the UI without deleting files on disk."""
        hidden = set(self.settings.hidden_meeting_folders)
        count = 0
        for rec in self.meetings:
            if rec.folder_name not in hidden:
                hidden.add(rec.folder_name)
                count += 1
        self.settings.hidden_meeting_folders = sorted(hidden)
        self.settings.save()
        self.refresh_library()
        return count

    def refresh_library(self) -> None:
        all_records = self.storage.load_all(self.settings.custom_meetings_root)
        hidden = set(self.settings.hidden_meeting_folders)
        self.meetings = [r for r in all_records if r.folder_name not in hidden]
        self.library_updated.emit(self.meetings)

    def _enqueue_chunk(self, chunk: AudioChunk) -> None:
        if chunk.source == "mic" and not self.settings.capture_mic:
            return
        if chunk.source == "system" and not self.settings.capture_system:
            return
        if self.status in (ListenerStatus.IDLE, ListenerStatus.PAUSED, ListenerStatus.PROCESSING):
            return
        try:
            self._chunk_queue.put_nowait(chunk)
        except queue.Full:
            pass

    def _chunk_worker(self) -> None:
        while not self._worker_stop.is_set():
            try:
                chunk = self._chunk_queue.get(timeout=0.3)
            except queue.Empty:
                continue
            try:
                if chunk is None:
                    break
                self._process_chunk(chunk)
            except Exception as exc:
                failure('transcription', exc)
                self.error_occurred.emit(str(exc))
            finally:
                self._chunk_queue.task_done()

    def _process_chunk(self, chunk: AudioChunk) -> None:
        if chunk.source == "mic" and not self.settings.capture_mic:
            return
        if chunk.source == "system" and not self.settings.capture_system:
            return
        if self.status in (ListenerStatus.IDLE, ListenerStatus.PAUSED) or (
            self.status == ListenerStatus.PROCESSING and not self._draining_recording
        ):
            return

        self.current_rms = chunk.rms
        self.rms_changed.emit(chunk.rms)

        if self.status == ListenerStatus.STANDBY:
            if chunk.rms >= 0.018:
                self._auto_speech_frames += 1
                if self._auto_speech_frames >= 8:
                    self._begin_active_session()
                    self._last_speech_time = datetime.now()
                    self._set_banner("Speech detected — recording notes & identifying speakers.")
                    self.state_changed.emit()
            else:
                self._auto_speech_frames = max(0, self._auto_speech_frames - 1)
            return

        if self.status != ListenerStatus.LISTENING and not self._draining_recording:
            return

        if self._wav_writer is not None and chunk.pcm16:
            try:
                self._wav_writer.writeframes(chunk.pcm16)
            except Exception:
                pass

        if chunk.rms >= 0.014:
            self._last_speech_time = datetime.now()

        diarize = (self.settings.note_mode != AppMode.VIDEO) and self.settings.enable_speaker_diarization
        if self.asr.is_ready and chunk.pcm16:
            recognized = self.asr.process_pcm16_chunk(
                chunk.source,
                chunk.pcm16,
                groq_api_key=self.settings.groq_api_key,
                use_groq_boost=self.settings.use_groq_stt_boost,
                enable_diarization=diarize,
            )
            if recognized:
                self.cached_live_speakers = self.asr.get_detected_speakers() if diarize else {}
                self._last_speech_time = datetime.now()
                offset_s = self._elapsed_offset_seconds()
                first_new = len(self.segments)
                for r in recognized:
                    seg = TranscriptSegment(
                        timestamp=datetime.now().isoformat(),
                        source=r.source,
                        speaker_id=r.speaker_id,
                        speaker_label=r.speaker_label,
                        confidence=r.confidence,
                        text=r.text,
                        offset_seconds=offset_s,
                    )
                    self.segments.append(seg)
                    self.transcript_added.emit(seg)
                if self._draft_folder and self._session_start:
                    self.storage.write_incremental_notes(
                        self._draft_folder,
                        self._session_start,
                        self.segments[first_new:],
                        note_mode=self.settings.note_mode.value, append=True,
                    )
                self.state_changed.emit()

    def _on_capture_event(self, evt: str) -> None:
        if evt and evt not in ("started", "stopped", "paused", "resumed"):
            self._set_banner(evt)

    def _set_banner(self, msg: str) -> None:
        safe = redact_sensitive_text(msg)
        self.status_banner = safe
        self.status_banner_changed.emit(safe)

    def shutdown(self) -> None:
        if self._settings_timer.isActive():
            self._settings_timer.stop()
            self.settings.save()
        self._ui_timer.stop()
        self.capture.stop()
        self._generation_pool.shutdown(wait=True)
        self.summarizer.shutdown()
        self._worker_stop.set()
        try:
            self._chunk_queue.put_nowait(None)
        except queue.Full:
            pass
