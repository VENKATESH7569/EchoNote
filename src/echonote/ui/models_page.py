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
from ..models import LlmBackendMode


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

        # Section 1: Offline Speech-to-Text + Voice Speaker ID
        stt_card = CardWidget(body)
        st = QVBoxLayout(stt_card)
        st.setContentsMargins(16, 14, 16, 14)
        st.setSpacing(10)
        st.addWidget(StrongBodyLabel("1. Free On-Device Speech & Voice Diarization (Sherpa-ONNX)", stt_card))

        self.cmb_asr = ComboBox(stt_card)
        self._preset_order = list(ASR_PRESETS.keys())
        for p in self._preset_order:
            spec = ASR_PRESETS[p]
            ready = "Installed" if self.ctrl.model_manager.is_ready(p) else spec.size_label
            self.cmb_asr.addItem(f"{spec.display_name} [{ready}]")
        self.cmb_asr.setCurrentIndex(self._preset_order.index(self.ctrl.settings.asr_preset))
        self.cmb_asr.currentIndexChanged.connect(self._on_asr_changed)
        st.addWidget(self.cmb_asr)

        self.asr_desc = CaptionLabel(ASR_PRESETS[self.ctrl.settings.asr_preset].subtitle, stt_card)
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
            FIF.DOWNLOAD, "Download Selected Speech + Speaker ID Models", stt_card
        )
        self.btn_dl_asr.clicked.connect(self.ctrl.download_selected_model)
        st.addWidget(self.btn_dl_asr)
        root.addWidget(stt_card)

        # Section 2: Summarizer Engine (NVIDIA Nemotron 4B Offline + NIM/Ollama/Gemini/Groq)
        ai_card = CardWidget(body)
        ai = QVBoxLayout(ai_card)
        ai.setContentsMargins(16, 14, 16, 14)
        ai.setSpacing(8)
        ai.addWidget(StrongBodyLabel("2. AI Summarizer & NVIDIA Nemotron 4 / Cloud API", ai_card))

        self.cmb_local_llm = ComboBox(ai_card)
        self._llm_preset_order = list(LLM_PRESETS.keys())
        for p in self._llm_preset_order:
            spec = LLM_PRESETS[p]
            ready = "Installed" if self.ctrl.model_manager.is_llm_ready(p) else spec.size_label
            self.cmb_local_llm.addItem(f"{spec.display_name} [{ready}]")
        self.cmb_local_llm.setCurrentIndex(
            self._llm_preset_order.index(self.ctrl.settings.local_llm_preset)
        )
        self.cmb_local_llm.currentIndexChanged.connect(self._on_llm_preset_changed)
        ai.addWidget(self.cmb_local_llm)

        self.llm_desc = CaptionLabel(
            LLM_PRESETS[self.ctrl.settings.local_llm_preset].subtitle, ai_card
        )
        self.llm_desc.setWordWrap(True)
        ai.addWidget(self.llm_desc)

        self.llm_dl_bar = ProgressBar(ai_card)
        self.llm_dl_bar.hide()
        ai.addWidget(self.llm_dl_bar)

        self.btn_dl_llm = PrimaryPushButton(
            FIF.DOWNLOAD, "Download Offline Summarizer LLM (NVIDIA Nemotron 4B)", ai_card
        )
        self.btn_dl_llm.clicked.connect(self.ctrl.download_selected_llm_model)
        ai.addWidget(self.btn_dl_llm)

        self.cmb_llm = ComboBox(ai_card)
        self._llm_modes = list(LlmBackendMode)
        for m in self._llm_modes:
            self.cmb_llm.addItem(m.value)
        self.cmb_llm.setCurrentIndex(self._llm_modes.index(self.ctrl.settings.llm_backend))
        self.cmb_llm.currentIndexChanged.connect(
            lambda idx: self.ctrl.update_settings(llm_backend=self._llm_modes[idx])
        )
        ai.addWidget(self.cmb_llm)

        self.ed_nvidia = PasswordLineEdit(ai_card)
        self.ed_nvidia.setPlaceholderText("Optional Free NVIDIA NIM API Key (build.nvidia.com — Nemotron Cloud)")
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

        # Section 4: Security & Privacy Vault
        sec_card = CardWidget(body)
        sec = QVBoxLayout(sec_card)
        sec.setContentsMargins(16, 14, 16, 14)
        sec.setSpacing(8)
        sec.addWidget(StrongBodyLabel("4. Security, Privacy & Encrypted Vault", sec_card))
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
        ctrl.state_changed.connect(self._refresh)

    def _on_asr_changed(self, idx: int) -> None:
        preset = self._preset_order[idx]
        self.asr_desc.setText(ASR_PRESETS[preset].subtitle)
        self.ctrl.update_settings(asr_preset=preset)

    def _on_llm_preset_changed(self, idx: int) -> None:
        preset = self._llm_preset_order[idx]
        self.llm_desc.setText(LLM_PRESETS[preset].subtitle)
        self.ctrl.update_settings(local_llm_preset=preset)

    def _on_dl(self, p: float, msg: str) -> None:
        self.dl_bar.show()
        self.dl_bar.setValue(int(p * 100))
        self.asr_desc.setText(msg)

    def _on_llm_dl(self, p: float, msg: str) -> None:
        self.llm_dl_bar.show()
        self.llm_dl_bar.setValue(int(p * 100))
        self.llm_desc.setText(msg)

    def _refresh(self) -> None:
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
