from __future__ import annotations

from PySide6.QtCore import Qt, Signal
from PySide6.QtWidgets import QFileDialog, QHBoxLayout, QLabel, QVBoxLayout, QWidget
from qfluentwidgets import (
    BodyLabel,
    CaptionLabel,
    CardWidget,
    ElevatedCardWidget,
    FluentIcon as FIF,
    InfoBar,
    LineEdit,
    PrimaryPushButton,
    ProgressBar,
    PushButton,
    SegmentedWidget,
    StrongBodyLabel,
    SubtitleLabel,
    SwitchButton,
    CheckBox,
    TitleLabel,
)

from ..controller import EchoNoteController
from ..media_extractor import MEDIA_FILE_FILTER
from ..model_manager import ASR_PRESETS
from ..models import AppMode, AudioCaptureMode, ListenerStatus
from .doc_options_dialog import prompt_doc_options
from .speaker_widgets import LiveTranscriptView


class ListenerPage(QWidget):
    open_models_requested = Signal()

    def __init__(self, ctrl: EchoNoteController, hide_to_tray_cb, parent=None) -> None:
        super().__init__(parent=parent)
        self.setObjectName("listener_page")
        self.ctrl = ctrl
        self._hide_to_tray_cb = hide_to_tray_cb
        self._last_seg_count = -1

        root = QVBoxLayout(self)
        root.setContentsMargins(24, 18, 24, 18)
        root.setSpacing(14)

        # Header + Status Pill
        header = QHBoxLayout()
        title_box = QVBoxLayout()
        title_box.setSpacing(2)
        title_box.addWidget(TitleLabel("Live Meeting Listener", self))
        title_box.addWidget(
            CaptionLabel(
                "Offline neural speech-to-text with automatic voice speaker diarization and selected notes and workflows.",
                self,
            )
        )
        header.addLayout(title_box)
        header.addStretch(1)

        self.status_pill = QLabel("Ready", self)
        self.status_pill.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self._apply_pill_style("#64748B")
        header.addWidget(self.status_pill)
        root.addLayout(header)

        # One-time setup card
        self.setup_card = CardWidget(self)
        sc_lay = QVBoxLayout(self.setup_card)
        sc_lay.setContentsMargins(16, 12, 16, 12)
        sc_lay.setSpacing(8)
        self.setup_title = StrongBodyLabel(
            "One-Time Setup: Download Free Speech & Speaker ID Models", self.setup_card
        )
        self.setup_desc = BodyLabel("", self.setup_card)
        self.setup_desc.setWordWrap(True)
        self.setup_progress = ProgressBar(self.setup_card)
        self.setup_progress.hide()
        sc_btns = QHBoxLayout()
        self.btn_download = PrimaryPushButton(
            FIF.DOWNLOAD, "Download Top Offline Speech AI", self.setup_card
        )
        self.btn_models = PushButton(FIF.SETTING, "AI & Storage Settings", self.setup_card)
        sc_btns.addWidget(self.btn_download)
        sc_btns.addWidget(self.btn_models)
        sc_btns.addStretch(1)
        sc_lay.addWidget(self.setup_title)
        sc_lay.addWidget(self.setup_desc)
        sc_lay.addWidget(self.setup_progress)
        sc_lay.addLayout(sc_btns)
        root.addWidget(self.setup_card)

        # Main Session Control Card
        self.hero_card = ElevatedCardWidget(self)
        hc = QVBoxLayout(self.hero_card)
        hc.setContentsMargins(20, 16, 20, 16)
        hc.setSpacing(12)

        top_row = QHBoxLayout()
        status_col = QVBoxLayout()
        status_col.setSpacing(2)
        self.status_title = SubtitleLabel("Ready to Listen", self.hero_card)
        self.status_sub = CaptionLabel("Select your audio source and start listening.", self.hero_card)
        status_col.addWidget(self.status_title)
        status_col.addWidget(self.status_sub)
        self.background_status = CaptionLabel("", self.hero_card)
        status_col.addWidget(self.background_status)
        self.job_bar = ProgressBar(self.hero_card)
        self.job_bar.setRange(0, 100)
        status_col.addWidget(self.job_bar)
        self.cancel_documents = PushButton("Cancel document generation", self.hero_card)
        self.cancel_documents.clicked.connect(self.ctrl.cancel_document_generation)
        status_col.addWidget(self.cancel_documents)
        self.retry_button = PushButton("Retry", self.hero_card)
        self.retry_button.clicked.connect(self.ctrl.retry_failed)
        status_col.addWidget(self.retry_button)
        top_row.addLayout(status_col)
        top_row.addStretch(1)
        self.timer_label = TitleLabel("00:00:00", self.hero_card)
        top_row.addWidget(self.timer_label)
        hc.addLayout(top_row)

        self.level_bar = ProgressBar(self.hero_card)
        self.level_bar.setRange(0, 100)
        self.level_bar.setValue(2)
        hc.addWidget(self.level_bar)

        # Mode Switcher: Meeting Notes Taker vs Video / YouTube Note-Taker
        mode_row = QHBoxLayout()
        mode_row.addWidget(StrongBodyLabel("Note-Taking Mode", self.hero_card))
        mode_row.addSpacing(8)
        self.mode_seg = SegmentedWidget(self.hero_card)
        self.mode_seg.addItem(
            routeKey=AppMode.MEETING.value,
            text="Meeting Notes Taker (Speakers)",
            onClick=lambda: self._select_app_mode(AppMode.MEETING),
        )
        self.mode_seg.addItem(
            routeKey=AppMode.VIDEO.value,
            text="Video / YouTube Note-Taker",
            onClick=lambda: self._select_app_mode(AppMode.VIDEO),
        )
        mode_row.addWidget(self.mode_seg, 1)
        hc.addLayout(mode_row)

        # Video URL / File quick-import bar (visible in Video Note-Taker mode)
        self.video_bar = QWidget(self.hero_card)
        vb_lay = QHBoxLayout(self.video_bar)
        vb_lay.setContentsMargins(0, 0, 0, 0)
        vb_lay.setSpacing(8)
        self.url_input = LineEdit(self.video_bar)
        self.url_input.setPlaceholderText("Paste YouTube or video URL (https://...) to generate 4 note files + explaination.md...")
        self.url_input.setClearButtonEnabled(True)
        self.btn_from_url = PrimaryPushButton(FIF.LINK, "Notes from URL", self.video_bar)
        self.btn_from_video = PushButton(FIF.VIDEO, "Open Video File", self.video_bar)
        vb_lay.addWidget(self.url_input, 1)
        vb_lay.addWidget(self.btn_from_url)
        vb_lay.addWidget(self.btn_from_video)
        hc.addWidget(self.video_bar)

        # Audio Source Selector
        src_row = QHBoxLayout()
        src_row.addWidget(StrongBodyLabel("Audio Source", self.hero_card))
        src_row.addSpacing(8)
        self.source_seg = SegmentedWidget(self.hero_card)
        self.source_seg.addItem(
            routeKey=AudioCaptureMode.SYSTEM_ONLY.value,
            text="System Only (Mic OFF)",
            onClick=lambda: self._select_mode(AudioCaptureMode.SYSTEM_ONLY),
        )
        self.source_seg.addItem(
            routeKey=AudioCaptureMode.SYSTEM_AND_MIC.value,
            text="System + User Mic",
            onClick=lambda: self._select_mode(AudioCaptureMode.SYSTEM_AND_MIC),
        )
        self.source_seg.addItem(
            routeKey=AudioCaptureMode.MIC_ONLY.value,
            text="User Mic Only",
            onClick=lambda: self._select_mode(AudioCaptureMode.MIC_ONLY),
        )
        src_row.addWidget(self.source_seg, 1)
        hc.addLayout(src_row)

        self.source_hint = CaptionLabel("", self.hero_card)
        self.source_hint.setWordWrap(True)
        hc.addWidget(self.source_hint)

        # Primary Controls
        btn_row = QHBoxLayout()
        btn_row.setSpacing(10)
        self.btn_start = PrimaryPushButton(FIF.MICROPHONE, "Start Meeting Listener", self.hero_card)
        self.btn_pause = PushButton(FIF.PAUSE, "Pause Listening", self.hero_card)
        self.btn_stop = PrimaryPushButton(FIF.SAVE, "Stop & Save Notes", self.hero_card)
        self.btn_tray = PushButton(FIF.MINIMIZE, "Hide to Tray", self.hero_card)
        self.btn_import = PushButton(FIF.FOLDER_ADD, "Transcribe .WAV", self.hero_card)
        self.btn_upload_notes = PushButton(FIF.DOCUMENT, "Upload Notes (.md)", self.hero_card)

        btn_row.addWidget(self.btn_start)
        btn_row.addWidget(self.btn_pause)
        btn_row.addWidget(self.btn_stop)
        btn_row.addWidget(self.btn_tray)
        btn_row.addWidget(self.btn_import)
        btn_row.addWidget(self.btn_upload_notes)
        btn_row.addStretch(1)
        hc.addLayout(btn_row)

        output_row = QHBoxLayout()
        output_row.addWidget(StrongBodyLabel("Generate", self.hero_card))
        self.output_boxes = {}
        for key, title in (("full", "Full notes"), ("explanation", "Explanation"),
                           ("summary", "Summary"), ("tasks", "Things to do")):
            box = CheckBox(title, self.hero_card)
            self.output_boxes[key] = box
            box.setChecked(key in ctrl.settings.outputs)
            box.clicked.connect(self._save_outputs)
            output_row.addWidget(box)
        output_row.addStretch()
        hc.addLayout(output_row)

        ad_row = QHBoxLayout()
        ad_row.addWidget(BodyLabel("Auto-Detect Meetings in Background (Standby)", self.hero_card))
        ad_row.addStretch(1)
        self.sw_autodetect = SwitchButton(self.hero_card)
        self.sw_autodetect.setChecked(self.ctrl.settings.auto_detect_meetings)
        self.sw_autodetect.checkedChanged.connect(
            lambda chk: self.ctrl.update_settings(auto_detect_meetings=chk)
        )
        ad_row.addWidget(self.sw_autodetect)
        hc.addLayout(ad_row)

        root.addWidget(self.hero_card)

        # Live Speaker-Attributed Transcript Card
        tx_card = CardWidget(self)
        tx_lay = QVBoxLayout(tx_card)
        tx_lay.setContentsMargins(16, 12, 16, 12)
        tx_lay.setSpacing(8)
        tx_head = QHBoxLayout()
        self.tx_title = StrongBodyLabel("Live Transcript (Auto-Diarized)", tx_card)
        tx_head.addWidget(self.tx_title)
        tx_head.addStretch(1)
        self.spk_count_lbl = CaptionLabel("0 speakers detected", tx_card)
        tx_head.addWidget(self.spk_count_lbl)
        tx_lay.addLayout(tx_head)

        self.transcript_feed = LiveTranscriptView(tx_card)
        tx_lay.addWidget(self.transcript_feed, 1)
        root.addWidget(tx_card, 1)

        # Signals
        self.btn_download.clicked.connect(self.ctrl.download_selected_model)
        self.btn_models.clicked.connect(self.open_models_requested.emit)
        self.btn_start.clicked.connect(
            lambda: self.ctrl.start_listening(standby=self.ctrl.settings.auto_detect_meetings)
        )
        self.btn_pause.clicked.connect(self.ctrl.toggle_pause)
        self.btn_stop.clicked.connect(self.ctrl.stop_and_save_async)
        self.btn_tray.clicked.connect(self._hide_to_tray_cb)
        self.btn_import.clicked.connect(self._pick_media)
        self.btn_upload_notes.clicked.connect(self._pick_notes_markdown)
        self.btn_from_url.clicked.connect(self._import_video_url)
        self.btn_from_video.clicked.connect(self._pick_media)
        self.url_input.returnPressed.connect(self._import_video_url)

        ctrl.state_changed.connect(self.refresh)
        ctrl.document_progress.connect(self._show_job)
        ctrl.rms_changed.connect(self._on_rms)
        ctrl.download_progress_changed.connect(self._on_dl_progress)
        ctrl.status_banner_changed.connect(lambda _: self.refresh())
        ctrl.error_occurred.connect(
            lambda err: InfoBar.error("EchoNote", err, parent=self, duration=5000)
        )

        self.refresh()

    def _apply_pill_style(self, hex_color: str) -> None:
        self.status_pill.setStyleSheet(
            f"background-color: rgba(255,255,255,0.04); color: {hex_color}; "
            f"border: 1px solid {hex_color}; border-radius: 12px; "
            f"padding: 4px 12px; font-weight: 600; font-size: 12px;"
        )

    def _select_app_mode(self, mode: AppMode) -> None:
        self.ctrl.set_note_mode(mode)
        self._last_seg_count = -1
        self.refresh()

    def _select_mode(self, mode: AudioCaptureMode) -> None:
        self.ctrl.set_capture_mode(mode)
        self.refresh()

    def _pick_media(self) -> None:
        is_video = self.ctrl.settings.note_mode == AppMode.VIDEO
        title = "Select Video or Audio File" if is_video else "Select Meeting Audio/Video File"
        path, _ = QFileDialog.getOpenFileName(self, title, "", MEDIA_FILE_FILTER)
        if path:
            self.ctrl.import_media_async(path)

    def _pick_notes_markdown(self) -> None:
        path, _ = QFileDialog.getOpenFileName(
            self,
            "Upload Full Notes (.md) to Create explanation.pdf",
            "",
            "Markdown Notes (*.md *.txt *.markdown);;All Files (*.*)",
        )
        if path:
            chosen = prompt_doc_options(self, self.ctrl.settings.build_doc_options())
            if chosen is not None:
                self.ctrl.create_from_notes_markdown_async(path, doc_options=chosen)

    def _import_video_url(self) -> None:
        url = self.url_input.text().strip()
        if not url:
            InfoBar.warning("Video URL Required", "Paste a YouTube or video URL first.", parent=self, duration=3000)
            return
        self.ctrl.import_media_async(url, force_video_mode=True)

    def _on_rms(self, rms: float) -> None:
        val = int(max(2, min(100, rms * 450)))
        self.level_bar.setValue(val)

    def _on_dl_progress(self, progress: float, msg: str) -> None:
        self.setup_progress.show()
        self.setup_progress.setValue(int(progress * 100))
        self.setup_desc.setText(msg)

    def _save_outputs(self):
        selected = [key for key, box in self.output_boxes.items() if box.isChecked()]
        if selected:
            self.ctrl.update_settings(outputs=selected)
        else:
            self.sender().setChecked(True)

    def _show_job(self, message, percent):
        active = 0 <= percent < 100
        self.background_status.setText(f"{message}  ·  About {100-percent}% remaining" if active else message)
        self.background_status.setVisible(bool(message))
        self.job_bar.setVisible(active)
        self.cancel_documents.setVisible(active)
        if active:
            self.job_bar.setValue(percent)

    def refresh(self) -> None:
        self._show_job(self.ctrl.background_message, self.ctrl.document_percent)
        self.retry_button.setText(self.ctrl.retry_label)
        self.retry_button.setVisible(bool(self.ctrl.retry_label))
        s = self.ctrl.settings
        st = self.ctrl.status
        is_video = s.note_mode == AppMode.VIDEO
        is_active = st in (
            ListenerStatus.LISTENING,
            ListenerStatus.PAUSED,
            ListenerStatus.STANDBY,
        )

        spec = ASR_PRESETS[s.asr_preset]
        self.setup_card.setVisible(not self.ctrl.asr.is_ready)
        if not self.ctrl.is_downloading:
            self.setup_progress.hide()
            self.setup_desc.setText(
                f"Auto-Selected Top Stack: {spec.display_name} ({spec.size_label}) + 97 MB NVIDIA NeMo TitaNet-Large Speaker ID."
            )
            self.btn_download.setText(f"Download Offline Speech AI ({spec.size_label})")
            self.btn_download.setEnabled(True)
        else:
            self.btn_download.setEnabled(False)

        self.mode_seg.setCurrentItem(s.note_mode.value)
        self.mode_seg.setEnabled(not is_active and st != ListenerStatus.PROCESSING)
        self.video_bar.setVisible(is_video)
        self.url_input.setEnabled(not is_active and st != ListenerStatus.PROCESSING)
        self.btn_from_url.setEnabled(not is_active and st != ListenerStatus.PROCESSING)
        self.btn_from_video.setEnabled(not is_active and st != ListenerStatus.PROCESSING)

        self.source_seg.setCurrentItem(s.capture_mode.value)
        self.source_seg.setEnabled(not is_active and st != ListenerStatus.PROCESSING)
        self.sw_autodetect.setEnabled(not is_active and st != ListenerStatus.PROCESSING)

        if s.capture_mode == AudioCaptureMode.SYSTEM_ONLY:
            self.source_hint.setText(
                "System Audio Only: microphone is OFF — your voice & room background noise are never recorded."
            )
        elif s.capture_mode == AudioCaptureMode.SYSTEM_AND_MIC:
            self.source_hint.setText(
                "System + User Mic: captures both computer meeting participants and your microphone voice."
            )
        else:
            self.source_hint.setText(
                "User Mic Only: records only your microphone voice (computer playback ignored)."
            )

        secs = self.ctrl.elapsed_seconds()
        hh, rem = divmod(secs, 3600)
        mm, ss = divmod(rem, 60)
        self.timer_label.setText(f"{hh:02d}:{mm:02d}:{ss:02d}")

        if st == ListenerStatus.IDLE:
            self.level_bar.setRange(0, 100)
            self.status_title.setText(
                "Video / YouTube Note-Taker Ready" if is_video else "Meeting Notes Taker Ready"
            )
            self.status_sub.setText(
                self.ctrl.status_banner
                or (
                    "Play any video on your PC, paste a YouTube URL, or open a local video file."
                    if is_video
                    else "Idle — click Start when your meeting begins"
                )
            )
            self.status_pill.setText("Ready")
            self._apply_pill_style("#94A3B8")
        elif st == ListenerStatus.STANDBY:
            self.level_bar.setRange(0, 100)
            self.status_title.setText("Standby Auto-Detect Active")
            self.status_sub.setText("Waiting for audio playback or speech to start automatically...")
            self.status_pill.setText("Standby")
            self._apply_pill_style("#14B8A6")
        elif st == ListenerStatus.LISTENING:
            self.level_bar.setRange(0, 100)
            self.status_title.setText(
                "Capturing Continuous Video Notes" if is_video else "Recording & Identifying Speakers"
            )
            self.status_sub.setText(
                f"{len(self.ctrl.segments)} segments  •  {self.ctrl.status_banner}"
            )
            self.status_pill.setText("Recording")
            self._apply_pill_style("#EF4444")
        elif st == ListenerStatus.PAUSED:
            self.level_bar.setRange(0, 100)
            self.status_title.setText("Note-Taker Paused")
            self.status_sub.setText(f"Paused at {hh:02d}:{mm:02d}:{ss:02d} — click Resume to continue")
            self.status_pill.setText("Paused")
            self._apply_pill_style("#F59E0B")
        elif st == ListenerStatus.PROCESSING:
            self.level_bar.setRange(0, 0)
            self.status_title.setText("Saving the recording")
            self.status_sub.setText(self.ctrl.status_banner or "Finishing the transcript...")
            self.status_pill.setText("Processing")
            self._apply_pill_style("#6366F1")

        self.btn_start.setText("Start Video Listener" if is_video else "Start Meeting Listener")
        self.btn_import.setText("Import Video / Audio" if is_video else "Import Audio / Video")
        self.btn_start.setVisible(not is_active and st != ListenerStatus.PROCESSING)
        self.btn_pause.setVisible(is_active)
        self.btn_stop.setVisible(is_active)
        self.btn_tray.setVisible(is_active)
        self.btn_import.setEnabled(not is_active and st != ListenerStatus.PROCESSING)
        self.btn_upload_notes.setEnabled(not is_active and st != ListenerStatus.PROCESSING)

        if st == ListenerStatus.PAUSED:
            self.btn_pause.setIcon(FIF.PLAY)
            self.btn_pause.setText("Resume Listening")
        else:
            self.btn_pause.setIcon(FIF.PAUSE)
            self.btn_pause.setText("Pause Listening")

        profiles = self.ctrl.cached_live_speakers
        if is_video:
            self.tx_title.setText("Live Video Notes (No Speaker Labels)")
            self.spk_count_lbl.setText("Video Note Mode")
        else:
            self.tx_title.setText("Live Transcript (Auto-Diarized)")
            real_speakers = [k for k in profiles if k != "spk_uncertain"]
            self.spk_count_lbl.setText(
                f"{len(real_speakers)} speaker{'s' if len(real_speakers) != 1 else ''} detected"
            )

        if (len(self.ctrl.segments) != self._last_seg_count or
                (self.ctrl.segments and self.transcript_feed.feed_model.rows and
                 self.ctrl.segments[0] is not self.transcript_feed.feed_model.rows[0])):
            self._last_seg_count = len(self.ctrl.segments)
            self.transcript_feed.set_segments(
                self.ctrl.segments,
                profiles=profiles,
                scroll_to_bottom=True,
                show_speakers=not is_video,
            )
