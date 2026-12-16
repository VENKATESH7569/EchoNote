from __future__ import annotations

from PySide6.QtWidgets import QFileDialog, QFrame, QHBoxLayout, QScrollArea, QVBoxLayout, QWidget
from qfluentwidgets import (
    BodyLabel,
    CaptionLabel,
    CardWidget,
    ComboBox,
    FluentIcon as FIF,
    LineEdit,
    PasswordLineEdit,
    PrimaryPushButton,
    ProgressBar,
    PushButton,
    StrongBodyLabel,
    SwitchButton,
    TitleLabel,
)

from ..controller import EchoNoteController
from ..model_manager import ASR_PRESETS, LLM_PRESETS
from ..models import (
    DOCX_STYLE_LABELS,
    EXPLANATION_DEPTH_LABELS,
    DocxStylePreset,
    ExplanationDepth,
    LlmBackendMode,
)


class ModelsPage(QWidget):
    def __init__(self, ctrl: EchoNoteController, parent=None) -> None:
        super().__init__(parent=parent)
        self.setObjectName("models_page")
        self.ctrl = ctrl

        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        scroll = QScrollArea(self)
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        scroll.setStyleSheet("QScrollArea { background: transparent; border: none; }")
        scroll.viewport().setStyleSheet("background: transparent;")
        outer.addWidget(scroll)

        body = QWidget()
        body.setStyleSheet("background: transparent;")
        scroll.setWidget(body)
        root = QVBoxLayout(body)
        root.setContentsMargins(24, 18, 24, 24)
        root.setSpacing(14)
        root.addWidget(TitleLabel("AI Models, Speaker ID & Settings", body))

        self.update_button = PushButton("Check for updates", body)
        root.addWidget(self.update_button)
        self.update_button.hide()  # The installed Windows updater enables this action.

        from ..diagnostics import directory
        from PySide6.QtCore import QUrl
        from PySide6.QtGui import QDesktopServices
        logs = PushButton("Open diagnostic logs", body)
        logs.clicked.connect(lambda: QDesktopServices.openUrl(QUrl.fromLocalFile(str(directory()))))
        root.addWidget(logs)

        # Section 1: Offline Speech-to-Text + Voice Speaker ID
        stt_card = CardWidget(body)
        st = QVBoxLayout(stt_card)
        st.setContentsMargins(16, 14, 16, 14)
        st.setSpacing(10)
        st.addWidget(StrongBodyLabel("1. Offline speech recognition and speaker identification", stt_card))

        asr_spec = ASR_PRESETS[self.ctrl.settings.asr_preset]
        asr_ready = "Installed & Ready Offline" if self.ctrl.model_manager.is_ready(self.ctrl.settings.asr_preset) else f"Pending Download ({asr_spec.size_label})"
        st.addWidget(
            BodyLabel(
                f"Transcription model: {asr_spec.display_name} [{asr_ready}]",
                stt_card,
            )
        )

        self.asr_desc = CaptionLabel(
            f"{asr_spec.subtitle} Includes Silero VAD + NVIDIA NeMo TitaNet-Large (97 MB) speaker identification.",
            stt_card,
        )
        self.asr_desc.setWordWrap(True)
        st.addWidget(self.asr_desc)

        spk_row = QHBoxLayout()
        spk_row.addWidget(
            BodyLabel("Automatic Speaker Diarization (Person 1, Person 2, ...)", stt_card)
        )
        spk_row.addStretch(1)
        self.sw_diar = SwitchButton(stt_card)
        self.sw_diar.setChecked(self.ctrl.settings.enable_speaker_diarization)
        self.sw_diar.checkedChanged.connect(
            lambda chk: self.ctrl.update_settings(enable_speaker_diarization=chk)
        )
        spk_row.addWidget(self.sw_diar)
        st.addLayout(spk_row)

        self.dl_bar = ProgressBar(stt_card)
        self.dl_bar.hide()
        st.addWidget(self.dl_bar)

        self.btn_dl_asr = PrimaryPushButton(
            FIF.DOWNLOAD, "Download Auto-Selected Speech + Speaker ID AI", stt_card
        )
        self.btn_dl_asr.clicked.connect(self.ctrl.download_selected_model)
        st.addWidget(self.btn_dl_asr)
        root.addWidget(stt_card)

        # Section 2: Summarizer Engine (NVIDIA Nemotron 3 Ultra NIM + Nemotron 3 Nano 4B Offline)
        ai_card = CardWidget(body)
        ai = QVBoxLayout(ai_card)
        ai.setContentsMargins(16, 14, 16, 14)
        ai.setSpacing(8)
        ai.addWidget(StrongBodyLabel("2. Lesson writing and meeting summaries", ai_card))

        llm_spec = LLM_PRESETS[self.ctrl.settings.local_llm_preset]
        self.local_picker = ComboBox(ai_card)
        presets = list(LLM_PRESETS)
        for preset in presets:
            self.local_picker.addItem(LLM_PRESETS[preset].display_name)
        self.local_picker.setAccessibleName("Offline lesson model")
        self.local_picker.setCurrentIndex(presets.index(self.ctrl.settings.local_llm_preset))
        self.local_picker.currentIndexChanged.connect(
            lambda index: self.ctrl.update_settings(local_llm_preset=presets[index])
        )
        ai.addWidget(self.local_picker)
        self.local_status = CaptionLabel("", ai_card)
        ai.addWidget(self.local_status)
        self.engine_history = CaptionLabel("", ai_card)
        self.engine_history.setWordWrap(True)
        ai.addWidget(self.engine_history)
        self.ctrl.library_updated.connect(lambda _: self._refresh())

        self.llm_desc = CaptionLabel(
            f"{llm_spec.subtitle} Automatically builds explanation.pdf + visual diagrams & 4 Markdown files.",
            ai_card,
        )
        self.llm_desc.setWordWrap(True)
        ai.addWidget(self.llm_desc)

        self.llm_dl_bar = ProgressBar(ai_card)
        self.llm_dl_bar.hide()
        ai.addWidget(self.llm_dl_bar)

        self.btn_dl_llm = PrimaryPushButton(
            FIF.DOWNLOAD, f"Download Offline AI ({llm_spec.display_name})", ai_card
        )
        self.btn_dl_llm.clicked.connect(self.ctrl.download_selected_llm_model)
        ai.addWidget(self.btn_dl_llm)

        self.cmb_llm = ComboBox(ai_card)
        self._llm_modes = list(LlmBackendMode)
        labels = {
            LlmBackendMode.AUTO: "Automatic",
            LlmBackendMode.ON_DEVICE_LLM: "On-device language model",
            LlmBackendMode.OFFLINE_ML: "Offline extractive summary",
            LlmBackendMode.OLLAMA: "Ollama",
            LlmBackendMode.NVIDIA_NIM: "NVIDIA NIM",
            LlmBackendMode.GEMINI_FREE: "Google Gemini",
            LlmBackendMode.GROQ_FREE: "Groq",
        }
        for mode in self._llm_modes:
            self.cmb_llm.addItem(labels[mode])
        self.cmb_llm.setCurrentIndex(self._llm_modes.index(self.ctrl.settings.llm_backend))
        self.cmb_llm.currentIndexChanged.connect(
            lambda idx: self.ctrl.update_settings(llm_backend=self._llm_modes[idx])
        )
        ai.addWidget(self.cmb_llm)

        self.ed_nvidia = PasswordLineEdit(ai_card)
        self.ed_nvidia.setPlaceholderText("Optional Free NVIDIA NIM API Key (build.nvidia.com — Nemotron 3 Ultra 550B)")
        self.ed_nvidia.setText(self.ctrl.settings.nvidia_api_key)
        self.ed_nvidia.textChanged.connect(lambda v: self.ctrl.update_settings(nvidia_api_key=v.strip()))
        ai.addWidget(self.ed_nvidia)

        self.ed_ollama = LineEdit(ai_card)
        self.ed_ollama.setPlaceholderText("Ollama URL (e.g. http://localhost:11434)")
        self.ed_ollama.setText(self.ctrl.settings.ollama_url)
        self.ed_ollama.textChanged.connect(lambda v: self.ctrl.update_settings(ollama_url=v.strip()))
        ai.addWidget(self.ed_ollama)

        self.ed_groq = PasswordLineEdit(ai_card)
        self.ed_groq.setPlaceholderText("Optional Free Groq API Key (console.groq.com)")
        self.ed_groq.setText(self.ctrl.settings.groq_api_key)
        self.ed_groq.textChanged.connect(lambda v: self.ctrl.update_settings(groq_api_key=v.strip()))
        ai.addWidget(self.ed_groq)

        boost_row = QHBoxLayout()
        boost_row.addWidget(BodyLabel("Boost Voice-to-Text with Groq Whisper Large-v3-Turbo", ai_card))
        boost_row.addStretch(1)
        self.sw_groq_stt = SwitchButton(ai_card)
        self.sw_groq_stt.setChecked(self.ctrl.settings.use_groq_stt_boost)
        self.sw_groq_stt.checkedChanged.connect(
            lambda chk: self.ctrl.update_settings(use_groq_stt_boost=chk)
        )
        boost_row.addWidget(self.sw_groq_stt)
        ai.addLayout(boost_row)

        self.ed_gemini = PasswordLineEdit(ai_card)
        self.ed_gemini.setPlaceholderText("Optional Free Gemini API Key (aistudio.google.com)")
        self.ed_gemini.setText(self.ctrl.settings.gemini_api_key)
        self.ed_gemini.textChanged.connect(lambda v: self.ctrl.update_settings(gemini_api_key=v.strip()))
        ai.addWidget(self.ed_gemini)
        root.addWidget(ai_card)

        # Section 3: Background & Storage
        st_card = CardWidget(body)
        sc = QVBoxLayout(st_card)
        sc.setContentsMargins(16, 14, 16, 14)
        sc.setSpacing(8)
        sc.addWidget(StrongBodyLabel("3. Background Tray & Folder Storage", st_card))

        wav_row = QHBoxLayout()
        wav_row.addWidget(BodyLabel("Save Audio Backup (meeting_audio.wav)", st_card))
        wav_row.addStretch(1)
        self.sw_wav = SwitchButton(st_card)
        self.sw_wav.setChecked(self.ctrl.settings.save_audio_backup)
        self.sw_wav.checkedChanged.connect(lambda chk: self.ctrl.update_settings(save_audio_backup=chk))
        wav_row.addWidget(self.sw_wav)
        sc.addLayout(wav_row)

        tray_row = QHBoxLayout()
        tray_row.addWidget(BodyLabel("Hide to System Tray on Close", st_card))
        tray_row.addStretch(1)
        self.sw_tray = SwitchButton(st_card)
        self.sw_tray.setChecked(self.ctrl.settings.hide_to_tray_on_close)
        self.sw_tray.checkedChanged.connect(lambda chk: self.ctrl.update_settings(hide_to_tray_on_close=chk))
        tray_row.addWidget(self.sw_tray)
        sc.addLayout(tray_row)

        dir_row = QHBoxLayout()
        self.lbl_root = CaptionLabel(
            f"Meetings Folder: {self.ctrl.storage.resolve_root(self.ctrl.settings.custom_meetings_root)}",
            st_card,
        )
        btn_dir = PushButton(FIF.FOLDER, "Change Folder", st_card)
        btn_dir.clicked.connect(self._pick_root)
        dir_row.addWidget(self.lbl_root, 1)
        dir_row.addWidget(btn_dir)
        sc.addLayout(dir_row)

        root.addWidget(st_card)

        # Section 4: Learning document generator
        doc_card = CardWidget(body)
        dc = QVBoxLayout(doc_card)
        dc.setContentsMargins(16, 14, 16, 14)
        dc.setSpacing(8)
        dc.addWidget(StrongBodyLabel("4. Learning document generator", doc_card))
        doc_info = CaptionLabel(
            "Customize the style, depth, visual diagrams, worked examples, code cards, and study appendices inside explanation.pdf.",
            doc_card,
        )
        doc_info.setWordWrap(True)
        dc.addWidget(doc_info)

        style_row = QHBoxLayout()
        style_row.addWidget(BodyLabel("Document Style Preset", doc_card))
        style_row.addStretch(1)
        self.cmb_doc_style = ComboBox(doc_card)
        self._doc_styles = list(DocxStylePreset)
        for p in self._doc_styles:
            self.cmb_doc_style.addItem(DOCX_STYLE_LABELS[p])
        self.cmb_doc_style.setCurrentIndex(
            self._doc_styles.index(self.ctrl.settings.doc_style)
            if self.ctrl.settings.doc_style in self._doc_styles
            else 0
        )
        self.cmb_doc_style.setMinimumWidth(250)
        self.cmb_doc_style.currentIndexChanged.connect(
            lambda idx: self.ctrl.update_settings(doc_style=self._doc_styles[idx])
        )
        style_row.addWidget(self.cmb_doc_style)
        dc.addLayout(style_row)

        depth_row = QHBoxLayout()
        depth_row.addWidget(BodyLabel("Learning level", doc_card))
        depth_row.addStretch(1)
        self.cmb_doc_depth = ComboBox(doc_card)
        self._doc_depths = list(ExplanationDepth)
        for d in self._doc_depths:
            self.cmb_doc_depth.addItem(EXPLANATION_DEPTH_LABELS[d])
        self.cmb_doc_depth.setCurrentIndex(
            self._doc_depths.index(self.ctrl.settings.explanation_depth)
            if self.ctrl.settings.explanation_depth in self._doc_depths
            else 0
        )
        self.cmb_doc_depth.setMinimumWidth(250)
        self.cmb_doc_depth.currentIndexChanged.connect(
            lambda idx: self.ctrl.update_settings(explanation_depth=self._doc_depths[idx])
        )
        depth_row.addWidget(self.cmb_doc_depth)
        dc.addLayout(depth_row)

        detail_row = QHBoxLayout()
        detail_row.addWidget(BodyLabel("Explanation depth", doc_card))
        detail_row.addStretch(1)
        detail = ComboBox(doc_card)
        detail.addItems(["Concise", "Standard", "Comprehensive"])
        detail.setCurrentText(self.ctrl.settings.doc_detail.title())
        detail.setMinimumWidth(250)
        detail.currentTextChanged.connect(lambda text: self.ctrl.update_settings(doc_detail=text.lower()))
        detail_row.addWidget(detail)
        dc.addLayout(detail_row)

        def _add_doc_switch(title: str, value: bool, attr_name: str) -> SwitchButton:
            row = QHBoxLayout()
            row.addWidget(BodyLabel(title, doc_card))
            row.addStretch(1)
            sw = SwitchButton(doc_card)
            sw.setChecked(value)
            sw.checkedChanged.connect(
                lambda chk, key=attr_name: self.ctrl.update_settings(**{key: chk})
            )
            row.addWidget(sw)
            dc.addLayout(row)
            return sw

        self.sw_doc_diagrams = _add_doc_switch(
            "Include Visual Diagrams", self.ctrl.settings.doc_include_diagrams, "doc_include_diagrams"
        )
        self.sw_doc_examples = _add_doc_switch(
            "Include Worked Examples", self.ctrl.settings.doc_include_examples, "doc_include_examples"
        )
        self.sw_doc_code = _add_doc_switch(
            "Include Code Examples (when relevant)", self.ctrl.settings.doc_include_code, "doc_include_code"
        )
        self.sw_doc_exercises = _add_doc_switch(
            "Include Practice Exercises", self.ctrl.settings.doc_include_exercises, "doc_include_exercises"
        )
        self.sw_doc_glossary = _add_doc_switch(
            "Include Glossary", self.ctrl.settings.doc_include_glossary, "doc_include_glossary"
        )
        self.sw_doc_source_refs = _add_doc_switch(
            "Keep internal source references", self.ctrl.settings.doc_include_source_refs, "doc_include_source_refs"
        )
        _add_doc_switch("Detailed explanations", self.ctrl.settings.doc_include_concepts, "doc_include_concepts")
        _add_doc_switch("Before and after tables", self.ctrl.settings.doc_include_tables, "doc_include_tables")
        _add_doc_switch("Mistakes and fixes", self.ctrl.settings.doc_include_mistakes, "doc_include_mistakes")
        _add_doc_switch("Web reference images", self.ctrl.settings.doc_include_screenshots, "doc_include_screenshots")
        _add_doc_switch("Complete guide checks", self.ctrl.settings.doc_validate_content, "doc_validate_content")
        _add_doc_switch("Also save editable DOCX", self.ctrl.settings.doc_export_docx, "doc_export_docx")
        dc.addWidget(BodyLabel("Public topics to search on Wikimedia Commons", doc_card))
        terms = LineEdit(doc_card)
        terms.setPlaceholderText("Comma-separated topics, for example Wheatstone bridge, pulley")
        terms.setText(self.ctrl.settings.public_image_terms)
        terms.editingFinished.connect(lambda: self.ctrl.update_settings(public_image_terms=terms.text().strip()))
        dc.addWidget(terms)
        references = QHBoxLayout()
        reference_label = CaptionLabel(self.ctrl.settings.visual_manifest or "Local diagrams", doc_card)
        reference_label.setWordWrap(True)
        choose = PushButton("Choose visual references…", doc_card)
        clear = PushButton("Clear", doc_card)
        def set_reference(path):
            self.ctrl.update_settings(visual_manifest=path)
            reference_label.setText(path or "Local diagrams")
        def choose_reference():
            path, _ = QFileDialog.getOpenFileName(self, "Choose approved visual references", "", "Reference manifest (*.json)")
            if path:
                set_reference(path)
        choose.clicked.connect(choose_reference)
        clear.clicked.connect(lambda: set_reference(""))
        references.addWidget(choose)
        references.addWidget(clear)
        references.addStretch(1)
        dc.addLayout(references)
        dc.addWidget(reference_label)
        root.addWidget(doc_card)

        # Section 5: Security & Privacy Vault
        sec_card = CardWidget(body)
        sec = QVBoxLayout(sec_card)
        sec.setContentsMargins(16, 14, 16, 14)
        sec.setSpacing(8)
        sec.addWidget(StrongBodyLabel("5. Security, Privacy & Encrypted Vault", sec_card))
        sec_info = CaptionLabel(
            "API keys are encrypted at rest with Windows DPAPI per-user cryptography. "
            "Model downloads enforce strict HTTPS host allowlists, TLS verification, "
            "Zip/Tar-Slip path checks, and SSRF filtering on remote video URLs.",
            sec_card,
        )
        sec_info.setWordWrap(True)
        sec.addWidget(sec_info)

        btn_wipe = PushButton(FIF.DELETE, "Wipe Saved API Keys", sec_card)
        btn_wipe.clicked.connect(self._wipe_keys)
        sec.addWidget(btn_wipe)
        root.addWidget(sec_card)
        root.addStretch(1)

        ctrl.download_progress_changed.connect(self._on_dl)
        ctrl.llm_download_progress_changed.connect(self._on_llm_dl)
        ctrl.state_changed.connect(self._refresh_if_visible)
        self._refresh()

    def _on_dl(self, p: float, msg: str) -> None:
        self.dl_bar.show()
        self.dl_bar.setValue(int(p * 100))
        self.asr_desc.setText(msg)

    def _on_llm_dl(self, p: float, msg: str) -> None:
        self.llm_dl_bar.show()
        self.llm_dl_bar.setValue(int(p * 100))
        self.llm_desc.setText(msg)

    def showEvent(self, event):
        super().showEvent(event)
        self._refresh()

    def _refresh_if_visible(self):
        if self.isVisible():
            self._refresh()

    def _refresh(self) -> None:
        preset = self.ctrl.settings.local_llm_preset
        spec = LLM_PRESETS[preset]
        ready = self.ctrl.model_manager.is_llm_ready(preset)
        self.local_status.setText("Installed on this device" if ready else f"Download size: {spec.size_label}")
        self.local_picker.setEnabled(not self.ctrl.is_downloading_llm)
        self.btn_dl_llm.setText(f"Download {spec.display_name}")
        if not self.ctrl.is_downloading_llm:
            self.llm_desc.setText(spec.subtitle)
        latest = self.ctrl.meetings[0].engine_used if self.ctrl.meetings else "No saved meetings"
        self.engine_history.setText(f"Most recent meeting engine: {latest}")
        self.btn_dl_asr.setEnabled(not self.ctrl.is_downloading)
        if not self.ctrl.is_downloading:
            self.dl_bar.hide()
        self.btn_dl_llm.setEnabled(not self.ctrl.is_downloading_llm)
        if not self.ctrl.is_downloading_llm:
            self.llm_dl_bar.hide()

    def _pick_root(self) -> None:
        folder = QFileDialog.getExistingDirectory(self, "Choose Meetings Root Folder")
        if folder:
            self.ctrl.update_settings(custom_meetings_root=folder)
            self.lbl_root.setText(f"Meetings Folder: {folder}")

    def _wipe_keys(self) -> None:
        self.ed_nvidia.clear()
        self.ed_groq.clear()
        self.ed_gemini.clear()
        self.ctrl.wipe_saved_api_keys()
