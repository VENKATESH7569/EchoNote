from __future__ import annotations

import os
from pathlib import Path

from PySide6.QtCore import Qt, QUrl
from PySide6.QtWidgets import QFileDialog, QHBoxLayout, QListWidgetItem, QStackedWidget, QVBoxLayout, QWidget
from qfluentwidgets import (
    CaptionLabel,
    CardWidget,
    FluentIcon as FIF,
    InfoBar,
    ListWidget,
    PushButton,
    SearchLineEdit,
    SegmentedWidget,
    SubtitleLabel,
    TextEdit,
    TitleLabel,
)

from ..controller import EchoNoteController
from ..models import UNCERTAIN_SPEAKER_ID, ListenerStatus, MeetingRecord
from ..storage import FILE_EXPLANATION, FILE_EXPLANATION_MD, MeetingStorage
from .doc_options_dialog import prompt_doc_options
from .speaker_widgets import ManageSpeakersPanel, TranscriptFeedWidget


class LibraryPage(QWidget):
    def __init__(self, ctrl: EchoNoteController, parent=None) -> None:
        super().__init__(parent=parent)
        self.setObjectName("library_page")
        self.ctrl = ctrl
        self._records: list[MeetingRecord] = []
        self._selected: MeetingRecord | None = None
        self._active_tab = "transcript"

        root = QVBoxLayout(self)
        root.setContentsMargins(24, 18, 24, 18)
        root.setSpacing(12)
        root.addWidget(TitleLabel("Meetings Library", self))

        split = QHBoxLayout()
        split.setSpacing(14)

        # Left meeting list panel
        left_card = CardWidget(self)
        left_lay = QVBoxLayout(left_card)
        left_lay.setContentsMargins(12, 12, 12, 12)
        left_lay.setSpacing(8)
        self.search_box = SearchLineEdit(left_card)
        self.search_box.setPlaceholderText("Search meetings or speakers...")
        self.search_box.textChanged.connect(self._render_list)
        self.list_widget = ListWidget(left_card)
        self.list_widget.currentRowChanged.connect(self._on_select_row)
        self.btn_flush_ui = PushButton(FIF.BROOM, "Flush UI", left_card)
        self.btn_flush_ui.setToolTip(
            "Clears all listed folders from the app UI only (keeps files & folders safely on disk)."
        )
        self.btn_flush_ui.clicked.connect(self._flush_ui)
        left_lay.addWidget(self.search_box)
        left_lay.addWidget(self.list_widget, 1)
        left_lay.addWidget(self.btn_flush_ui)
        split.addWidget(left_card, 1)

        # Right detail view
        right_card = CardWidget(self)
        right_lay = QVBoxLayout(right_card)
        right_lay.setContentsMargins(16, 14, 16, 14)
        right_lay.setSpacing(10)

        self.detail_title = SubtitleLabel("Select a Meeting", right_card)
        self.detail_meta = CaptionLabel(
            "Full transcript, summary, highlights/todos, explanation.pdf visual topic guide, and Manage Speakers.",
            right_card,
        )
        self.stage_status_lbl = CaptionLabel("", right_card)
        self.stage_status_lbl.setWordWrap(True)
        self.stage_status_lbl.hide()

        self.doc_tabs = SegmentedWidget(right_card)
        self.doc_tabs.addItem("transcript", "01 Full Notes", lambda: self._switch_tab("transcript"))
        self.doc_tabs.addItem("summary", "02 Summary", lambda: self._switch_tab("summary"))
        self.doc_tabs.addItem("highlights", "03 Highlights && Todos", lambda: self._switch_tab("highlights"))
        self.doc_tabs.addItem("explanation", "04 Explanation", lambda: self._switch_tab("explanation"))
        self.doc_tabs.addItem("speakers", "Manage Speakers", lambda: self._switch_tab("speakers"))
        self.doc_tabs.setCurrentItem("transcript")

        self.stack = QStackedWidget(right_card)
        self.transcript_feed = TranscriptFeedWidget(editable_speakers=True, parent=right_card)
        self.transcript_feed.segment_reassigned.connect(self._on_segment_reassigned)

        self.markdown_view = TextEdit(right_card)
        self.markdown_view.setReadOnly(True)

        self.manage_speakers_panel = ManageSpeakersPanel(show_skip=False, parent=right_card)
        self.manage_speakers_panel.apply_clicked.connect(self._on_speakers_renamed)

        self.stack.addWidget(self.transcript_feed)      # index 0
        self.stack.addWidget(self.markdown_view)        # index 1
        self.stack.addWidget(self.manage_speakers_panel)  # index 2

        actions = QHBoxLayout()
        actions.setSpacing(8)
        self.btn_upload_notes = PushButton(FIF.DOCUMENT, "Upload Notes (.md)", right_card)
        self.btn_make_guide = PushButton(FIF.DOCUMENT, "Generate learning guide", right_card)
        self.btn_open_docx = PushButton(FIF.DOCUMENT, "Open PDF", right_card)
        self.btn_word = PushButton("Open Word", right_card)
        self.btn_word.clicked.connect(self._open_word)
        self.btn_open_folder = PushButton(FIF.FOLDER, "Open Folder", right_card)
        self.btn_export = PushButton(FIF.SHARE, "Export (.md)", right_card)
        self.btn_resummarize = PushButton(FIF.SYNC, "Re-summarize", right_card)
        self.btn_delete = PushButton(FIF.DELETE, "Delete", right_card)
        actions.addWidget(self.btn_upload_notes)
        actions.addWidget(self.btn_open_docx)
        actions.addWidget(self.btn_word)
        actions.addWidget(self.btn_open_folder)
        actions.addWidget(self.btn_export)
        actions.addWidget(self.btn_resummarize)
        actions.addWidget(self.btn_delete)
        actions.addStretch(1)

        right_lay.addWidget(self.detail_title)
        right_lay.addWidget(self.detail_meta)
        right_lay.addWidget(self.stage_status_lbl)
        right_lay.addWidget(self.doc_tabs)
        right_lay.addWidget(self.stack, 1)
        right_lay.addWidget(self.btn_make_guide)
        right_lay.addLayout(actions)
        split.addWidget(right_card, 2)

        root.addLayout(split, 1)

        self.btn_upload_notes.clicked.connect(self._upload_notes_md)
        self.btn_make_guide.clicked.connect(self._generate_guide)
        self.btn_open_docx.clicked.connect(self._open_explanation_docx)
        self.btn_open_folder.clicked.connect(self._open_folder)
        self.btn_export.clicked.connect(self._export_md)
        self.btn_resummarize.clicked.connect(self._resummarize)
        self.btn_delete.clicked.connect(self._delete)

        ctrl.library_updated.connect(self._on_library_updated)
        ctrl.meeting_updated.connect(self._on_meeting_updated)
        ctrl.status_banner_changed.connect(self._on_stage_banner)
        ctrl.state_changed.connect(self._on_ctrl_state)
        self._on_library_updated(ctrl.meetings)

    def select_meeting_by_id(self, meeting_id: str, tab: str | None = None) -> None:
        if tab:
            self._active_tab = tab
            self.doc_tabs.setCurrentItem(tab)
        filtered = self._filtered_records()
        for idx, rec in enumerate(filtered):
            if rec.id == meeting_id:
                self.list_widget.setCurrentRow(idx)
                self._selected = rec
                self._render_detail()
                break

    def _on_stage_banner(self, msg: str) -> None:
        if self.ctrl.status == ListenerStatus.PROCESSING and msg.strip():
            self.stage_status_lbl.setText(f"Processing: {msg}")
            self.stage_status_lbl.show()
        else:
            self.stage_status_lbl.hide()

    def _on_ctrl_state(self) -> None:
        busy = self.ctrl.status == ListenerStatus.PROCESSING
        self.btn_upload_notes.setEnabled(not busy)
        if not busy:
            self.stage_status_lbl.hide()

    def _on_library_updated(self, records: list[MeetingRecord]) -> None:
        prev_id = self._selected.id if self._selected else None
        self._records = list(records)
        self._render_list(select_id=prev_id)

    def _on_meeting_updated(self, record: MeetingRecord) -> None:
        self._selected = record
        self._render_detail()
        InfoBar.success("Speakers Updated", "Names applied across transcript, summary & notes.", parent=self, duration=3000)

    def _filtered_records(self) -> list[MeetingRecord]:
        q = self.search_box.text().strip().lower()
        if not q:
            return self._records
        out = []
        for r in self._records:
            spk_str = " ".join(p.display_name.lower() for p in r.speakers.values())
            if q in r.title.lower() or q in r.folder_name.lower() or q in spk_str:
                out.append(r)
        return out

    def _render_list(self, select_id: str | None = None) -> None:
        self.list_widget.clear()
        filtered = self._filtered_records()
        target_row = 0
        for i, r in enumerate(filtered):
            if r.note_mode == "video":
                badge_txt = "Video Notes"
            else:
                n_spk = len([k for k in r.speakers if k != UNCERTAIN_SPEAKER_ID])
                badge_txt = f"{n_spk} speaker{'s' if n_spk != 1 else ''}" if n_spk else "Meeting"
            item = QListWidgetItem(f"{r.title}\n{r.folder_name} • {r.segment_count} segments • {badge_txt}")
            item.setData(Qt.ItemDataRole.UserRole, r.id)
            self.list_widget.addItem(item)
            if select_id and r.id == select_id:
                target_row = i
        self.btn_flush_ui.setEnabled(bool(self._records))
        if filtered:
            self.list_widget.setCurrentRow(target_row)
            self._selected = filtered[target_row]
        else:
            self._selected = None
        self._render_detail()

    def _on_select_row(self, row: int) -> None:
        filtered = self._filtered_records()
        if 0 <= row < len(filtered):
            self._selected = filtered[row]
        else:
            self._selected = None
        self._render_detail()

    def _switch_tab(self, tab: str) -> None:
        self._active_tab = tab
        self._render_detail()

    def _render_detail(self) -> None:
        rec = self._selected
        has = rec is not None
        self.btn_make_guide.setVisible(has and self._active_tab == "explanation")
        self.btn_open_docx.setEnabled(has)
        self.btn_word.setVisible(bool(rec and rec.explanation_path and self._active_tab == "explanation"
                                      and Path(rec.explanation_path).with_suffix(".docx").is_file()))
        self.btn_open_folder.setEnabled(has)
        self.btn_export.setEnabled(has)
        self.btn_resummarize.setEnabled(has)
        self.btn_delete.setEnabled(has)
        if not rec:
            self.detail_title.setText("No Meeting Selected")
            self.detail_meta.setText("Record or import a meeting to inspect notes and manage speakers.")
            self.transcript_feed.set_segments([])
            self.markdown_view.setPlainText("")
            return

        is_video = rec.note_mode == "video"
        if is_video and self._active_tab == "speakers":
            self._active_tab = "transcript"
            self.doc_tabs.setCurrentItem("transcript")

        if "speakers" in self.doc_tabs.items:
            self.doc_tabs.items["speakers"].setVisible(not is_video)

        self.detail_title.setText(rec.title)
        if is_video:
            self.detail_meta.setText(f"{rec.folder_name}  •  {rec.engine_used}  •  Video Note-Taker")
        else:
            names = [
                p.display_name
                for k, p in rec.speakers.items()
                if k != UNCERTAIN_SPEAKER_ID
            ]
            spk_summary = ", ".join(names) if names else "1 speaker"
            self.detail_meta.setText(f"{rec.folder_name}  •  {rec.engine_used}  •  Speakers: {spk_summary}")

        if self._active_tab == "transcript":
            self.stack.setCurrentIndex(0)
            self.transcript_feed.set_segments(
                rec.segments,
                profiles=rec.speakers,
                scroll_to_bottom=False,
                show_speakers=not is_video,
            )
        elif self._active_tab == "speakers":
            self.stack.setCurrentIndex(2)
            self.manage_speakers_panel.load_record(rec)
        else:
            self.stack.setCurrentIndex(1)
            if self._active_tab == "summary":
                path_str = rec.summary_path
            elif self._active_tab == "explanation":
                md_preview = Path(rec.folder_path) / FILE_EXPLANATION_MD
                path_str = str(md_preview) if md_preview.exists() else rec.explanation_path
            else:
                path_str = rec.highlights_path
            p = Path(path_str)
            self.markdown_view.document().setBaseUrl(
                QUrl.fromLocalFile(str(Path(rec.folder_path)) + os.sep)
            )
            if p.suffix.lower() in {".pdf", ".docx"}:
                self.markdown_view.setPlainText("Use Open guide document to read this guide.")
            elif p.is_file():
                self.markdown_view.setMarkdown(p.read_text(encoding="utf-8"))
            else:
                self.markdown_view.setPlainText("This output is unavailable for this meeting.")

    def _on_speakers_renamed(self, rename_map: dict[str, str]) -> None:
        if self._selected:
            self.ctrl.apply_speaker_updates_async(self._selected, rename_map)

    def _on_segment_reassigned(self, segment_id: str, target_speaker_id: str) -> None:
        if self._selected:
            self._selected = self.ctrl.reassign_segment_speaker(
                self._selected, segment_id, target_speaker_id
            )
            self._render_detail()

    def _open_folder(self) -> None:
        if self._selected:
            os.startfile(self._selected.folder_path)  # noqa: S606

    def _open_word(self):
        if self._selected and self._selected.explanation_path:
            path = Path(self._selected.explanation_path).with_suffix(".docx")
            if path.is_file():
                os.startfile(str(path))

    def _open_explanation_docx(self) -> None:
        if not self._selected:
            return
        docx_p = Path(
            self._selected.explanation_path
            if self._selected.explanation_path
            else str(Path(self._selected.folder_path) / FILE_EXPLANATION)
        )
        if docx_p.exists():
            os.startfile(str(docx_p))  # noqa: S606
        else:
            InfoBar.warning("Not Found", "explanation.pdf not generated yet — click Re-summarize.", parent=self, duration=3000)

    def _export_md(self) -> None:
        if not self._selected:
            return
        default_name = f"{self._selected.folder_name}.md"
        path, _ = QFileDialog.getSaveFileName(
            self, "Export Complete Meeting Notes", default_name, "Markdown (*.md)"
        )
        if path:
            MeetingStorage.export_combined_markdown(self._selected, Path(path))
            InfoBar.success("Exported", f"Saved combined notes to {Path(path).name}", parent=self, duration=3000)

    def _resummarize(self) -> None:
        if self._selected:
            self.ctrl.resummarize_async(self._selected)

    def _generate_guide(self) -> None:
        if self._selected:
            chosen = prompt_doc_options(self, self.ctrl.settings.build_doc_options())
            if chosen:
                record = self._selected
                source = None if record.full_notes_path else "\n".join(
                    f"- **[{seg.clock_str}] {seg.speaker_label}:** {seg.text}" for seg in record.segments
                )
                self.ctrl.create_from_notes_markdown_async(record.full_notes_path or record.title,
                    doc_options=chosen, guide_requested=True, source_text=source)

    def _upload_notes_md(self) -> None:
        path, _ = QFileDialog.getOpenFileName(
            self,
            "Upload Full Notes (.md) to Create explanation.pdf",
            "",
            "Markdown Notes (*.md *.txt *.markdown);;All Files (*.*)",
        )
        if path:
            chosen = prompt_doc_options(self, self.ctrl.settings.build_doc_options())
            if chosen is not None:
                self.ctrl.create_from_notes_markdown_async(path, doc_options=chosen, guide_requested=True)

    def _flush_ui(self) -> None:
        cleared = self.ctrl.flush_ui_library()
        self._selected = None
        self._render_detail()
        InfoBar.info(
            "Flushed from UI",
            f"Removed {cleared} item(s) from the UI list. Folders on disk were kept untouched.",
            parent=self,
            duration=3500,
        )

    def _delete(self) -> None:
        if self._selected:
            self.ctrl.delete_meeting(self._selected)
            self._selected = None
