from __future__ import annotations

from PySide6.QtCore import QAbstractListModel, QModelIndex, Qt, Signal
from PySide6.QtGui import QColor, QFont
from PySide6.QtWidgets import (
    QDialog,
    QFrame,
    QHBoxLayout,
    QLabel,
    QMenu,
    QPushButton,
    QScrollArea,
    QListView,
    QVBoxLayout,
    QWidget,
)
from qfluentwidgets import (
    BodyLabel,
    CaptionLabel,
    LineEdit,
    PrimaryPushButton,
    PushButton,
    StrongBodyLabel,
    SubtitleLabel,
)

from ..models import (
    UNCERTAIN_SPEAKER_COLOR,
    UNCERTAIN_SPEAKER_ID,
    MeetingRecord,
    SpeakerProfile,
    TranscriptSegment,
    speaker_color_for_index,
)


def _rgba_pill_css(hex_color: str) -> str:
    c = QColor(hex_color)
    r, g, b = c.red(), c.green(), c.blue()
    return (
        f"QPushButton {{ background-color: rgba({r}, {g}, {b}, 0.16); "
        f"color: {hex_color}; border: 1px solid rgba({r}, {g}, {b}, 0.40); "
        f"border-radius: 6px; padding: 2px 8px; font-weight: 600; font-size: 12px; text-align: left; }}"
        f"QPushButton:hover {{ background-color: rgba({r}, {g}, {b}, 0.28); }}"
    )


def _ordered_speaker_ids(record: MeetingRecord) -> list[str]:
    def key_fn(sid: str) -> tuple[int, int, str]:
        if sid == UNCERTAIN_SPEAKER_ID:
            return (2, 9999, sid)
        parts = sid.split("_")
        if len(parts) == 2 and parts[1].isdigit():
            return (0, int(parts[1]), sid)
        return (1, 0, sid)

    return sorted(record.speakers.keys(), key=key_fn)


class TranscriptSegmentRow(QFrame):
    """Single crisp row in a speaker-attributed transcript feed."""

    reassign_requested = Signal(str, str)  # (segment_id, new_speaker_id)

    def __init__(
        self,
        segment: TranscriptSegment,
        color_hex: str,
        speaker_profiles: dict[str, SpeakerProfile] | None = None,
        editable_speaker: bool = False,
        show_speaker: bool = True,
        parent=None,
    ) -> None:
        super().__init__(parent=parent)
        self.segment = segment
        self.setObjectName("txRow")
        self.setStyleSheet(
            "#txRow { background-color: rgba(255,255,255,0.025); "
            "border: 1px solid rgba(255,255,255,0.06); border-radius: 8px; }"
        )

        lay = QHBoxLayout(self)
        lay.setContentsMargins(10, 8, 10, 8)
        lay.setSpacing(10)

        ts_lbl = QLabel(segment.clock_str, self)
        mono = QFont("Consolas", 9)
        ts_lbl.setFont(mono)
        ts_lbl.setStyleSheet("color: #8E95A5; background: transparent;")
        ts_lbl.setFixedWidth(60)
        ts_lbl.setAlignment(Qt.AlignmentFlag.AlignTop | Qt.AlignmentFlag.AlignLeft)

        lay.addWidget(ts_lbl, 0, Qt.AlignmentFlag.AlignTop)

        if show_speaker and segment.speaker_label:
            badge_text = segment.speaker_label
            if segment.speaker_id == UNCERTAIN_SPEAKER_ID:
                badge_text = "Uncertain"

            badge = QPushButton(badge_text, self)
            badge.setStyleSheet(_rgba_pill_css(color_hex))
            badge.setCursor(
                Qt.CursorShape.PointingHandCursor if editable_speaker else Qt.CursorShape.ArrowCursor
            )
            if editable_speaker and speaker_profiles is not None:
                badge.setToolTip("Click to reassign this utterance to another speaker")
                badge.clicked.connect(lambda: self._open_reassign_menu(badge, speaker_profiles))
            lay.addWidget(badge, 0, Qt.AlignmentFlag.AlignTop)

        txt_lbl = BodyLabel(segment.text, self)
        txt_lbl.setWordWrap(True)
        txt_lbl.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        lay.addWidget(txt_lbl, 1)

    def _open_reassign_menu(
        self, anchor: QPushButton, profiles: dict[str, SpeakerProfile]
    ) -> None:
        menu = QMenu(self)
        for sid, prof in profiles.items():
            if sid == self.segment.speaker_id:
                continue
            act = menu.addAction(f"Reassign to {prof.display_name}")
            act.triggered.connect(
                lambda _checked=False, target=sid: self.reassign_requested.emit(
                    self.segment.segment_id, target
                )
            )
        menu.addSeparator()
        act_new = menu.addAction("+ Assign as New Speaker")
        act_new.triggered.connect(
            lambda: self.reassign_requested.emit(self.segment.segment_id, "__new__")
        )
        menu.exec(anchor.mapToGlobal(anchor.rect().bottomLeft()))


class LiveTranscriptModel(QAbstractListModel):
    def __init__(self, parent):
        super().__init__(parent)
        self.rows = []
        self.show_speakers = True

    def rowCount(self, parent=QModelIndex()):
        return 0 if parent.isValid() else len(self.rows)

    def data(self, index, role=Qt.ItemDataRole.DisplayRole):
        if not index.isValid() or role not in (Qt.ItemDataRole.DisplayRole, Qt.ItemDataRole.ToolTipRole):
            return None
        seg = self.rows[index.row()]
        speaker = f"   {seg.speaker_label}" if self.show_speakers and seg.speaker_label else ""
        return f"{seg.clock_str}{speaker}    {seg.text}"

    def update_rows(self, segments, show_speakers):
        count = len(self.rows)
        if (count and count <= len(segments) and self.rows[-1] is segments[count - 1]
                and show_speakers == self.show_speakers):
            tail = segments[count:]
            if tail:
                self.beginInsertRows(QModelIndex(), count, count + len(tail) - 1)
                self.rows.extend(tail)
                self.endInsertRows()
        else:
            self.beginResetModel()
            self.rows = list(segments)
            self.show_speakers = show_speakers
            self.endResetModel()


class LiveTranscriptView(QListView):
    def __init__(self, parent):
        super().__init__(parent)
        self.feed_model = LiveTranscriptModel(self)
        self.setModel(self.feed_model)
        self.setWordWrap(True)
        self.setLayoutMode(QListView.LayoutMode.Batched)
        self.setBatchSize(32)
        self.setSpacing(4)
        self.setStyleSheet("QListView { background: transparent; color: white; border: none; }")
        self.viewport().setAutoFillBackground(False)
        self.empty_label = CaptionLabel("The transcript will appear here when speech is captured.", self.viewport())
        self.empty_label.setWordWrap(True)
        self.empty_label.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        layout = QVBoxLayout(self.viewport())
        layout.setAlignment(Qt.AlignmentFlag.AlignTop)
        layout.addWidget(self.empty_label)

    def set_segments(self, segments, *, show_speakers=True, **_):
        bar = self.verticalScrollBar()
        follow = bar.value() >= bar.maximum() - 1
        self.feed_model.update_rows(segments, show_speakers)
        self.empty_label.setVisible(not segments)
        if follow:
            self.scrollToBottom()


class TranscriptFeedWidget(QScrollArea):
    """Scrollable feed rendering timestamped, color-coded speaker utterances."""

    segment_reassigned = Signal(str, str)  # (segment_id, target_speaker_id)

    def __init__(self, editable_speakers: bool = False, parent=None) -> None:
        super().__init__(parent=parent)
        self._editable = editable_speakers
        self.setWidgetResizable(True)
        self.setFrameShape(QFrame.Shape.NoFrame)
        self.setStyleSheet("QScrollArea { background: transparent; border: none; }")
        self.viewport().setStyleSheet("background: transparent;")

        self._container = QWidget()
        self._container.setStyleSheet("background: transparent;")
        self._layout = QVBoxLayout(self._container)
        self._layout.setContentsMargins(2, 2, 6, 2)
        self._layout.setSpacing(6)
        self._empty_lbl = CaptionLabel(
            "Spoken utterances will appear here with timestamps and color-coded speaker labels.",
            self._container,
        )
        self._layout.addWidget(self._empty_lbl)
        self._layout.addStretch(1)
        self.setWidget(self._container)

    def set_segments(
        self,
        segments: list[TranscriptSegment],
        profiles: dict[str, SpeakerProfile] | None = None,
        scroll_to_bottom: bool = False,
        show_speakers: bool = True,
    ) -> None:
        while self._layout.count() > 0:
            item = self._layout.takeAt(0)
            w = item.widget()
            if w is not None:
                w.deleteLater()

        if not segments:
            self._empty_lbl = CaptionLabel(
                "No content captured yet.", self._container
            )
            self._layout.addWidget(self._empty_lbl)
            self._layout.addStretch(1)
            return

        prof_map = profiles or {}
        for seg in segments:
            if seg.speaker_id in prof_map:
                color = prof_map[seg.speaker_id].color_hex
            elif seg.speaker_id == UNCERTAIN_SPEAKER_ID:
                color = UNCERTAIN_SPEAKER_COLOR
            else:
                parts = seg.speaker_id.split("_")
                idx = int(parts[1]) if len(parts) == 2 and parts[1].isdigit() else 1
                color = speaker_color_for_index(idx)

            row = TranscriptSegmentRow(
                segment=seg,
                color_hex=color,
                speaker_profiles=prof_map,
                editable_speaker=self._editable and show_speakers,
                show_speaker=show_speakers,
                parent=self._container,
            )
            if self._editable:
                row.reassign_requested.connect(self.segment_reassigned.emit)
            self._layout.addWidget(row)

        self._layout.addStretch(1)
        if scroll_to_bottom:
            sb = self.verticalScrollBar()
            sb.setValue(sb.maximum())


class ManageSpeakersPanel(QWidget):
    """Post-meeting & Library panel for globally renaming detected speakers."""

    apply_clicked = Signal(dict)  # {speaker_id: new_custom_name}
    skip_clicked = Signal()

    def __init__(self, show_skip: bool = True, parent=None) -> None:
        super().__init__(parent=parent)
        self._inputs: dict[str, LineEdit] = {}

        root = QVBoxLayout(self)
        root.setContentsMargins(0, 0, 0, 0)
        root.setSpacing(10)

        self.header_lbl = StrongBodyLabel("Manage Speakers", self)
        self.desc_lbl = CaptionLabel(
            "Assign real participant names below. Applying updates changes speaker names across the full transcript, summary, action items, and exported files.",
            self,
        )
        self.desc_lbl.setWordWrap(True)
        root.addWidget(self.header_lbl)
        root.addWidget(self.desc_lbl)

        self._rows_area = QScrollArea(self)
        self._rows_area.setWidgetResizable(True)
        self._rows_area.setFrameShape(QFrame.Shape.NoFrame)
        self._rows_area.setStyleSheet("QScrollArea { background: transparent; border: none; }")
        self._rows_area.viewport().setStyleSheet("background: transparent;")
        self._rows_container = QWidget()
        self._rows_container.setStyleSheet("background: transparent;")
        self._rows_lay = QVBoxLayout(self._rows_container)
        self._rows_lay.setContentsMargins(0, 0, 6, 0)
        self._rows_lay.setSpacing(10)
        self._rows_area.setWidget(self._rows_container)
        root.addWidget(self._rows_area, 1)

        btn_row = QHBoxLayout()
        btn_row.setSpacing(10)
        self.btn_apply = PrimaryPushButton("Apply Changes", self)
        self.btn_skip = PushButton("Skip for Now", self)
        self.btn_skip.setVisible(show_skip)
        btn_row.addWidget(self.btn_apply)
        btn_row.addWidget(self.btn_skip)
        btn_row.addStretch(1)
        root.addLayout(btn_row)

        self.btn_apply.clicked.connect(self._emit_apply)
        self.btn_skip.clicked.connect(self.skip_clicked.emit)

    def load_record(self, record: MeetingRecord) -> None:
        self._inputs.clear()
        while self._rows_lay.count() > 0:
            item = self._rows_lay.takeAt(0)
            w = item.widget()
            if w is not None:
                w.deleteLater()

        counts: dict[str, int] = {}
        samples: dict[str, str] = {}
        for s in record.segments:
            counts[s.speaker_id] = counts.get(s.speaker_id, 0) + 1
            if s.speaker_id not in samples:
                samples[s.speaker_id] = s.text[:72] + ("..." if len(s.text) > 72 else "")

        sids = _ordered_speaker_ids(record)
        if not sids:
            self._rows_lay.addWidget(CaptionLabel("No distinct speakers detected yet.", self._rows_container))
            self._rows_lay.addStretch(1)
            self.btn_apply.setEnabled(False)
            return

        self.btn_apply.setEnabled(True)
        for sid in sids:
            prof = record.speakers[sid]
            row = QFrame(self._rows_container)
            row.setObjectName("spkEditRow")
            row.setStyleSheet(
                "#spkEditRow { background-color: #1D212B; "
                "border: 1px solid rgba(255,255,255,0.12); border-radius: 10px; }"
            )
            rl = QHBoxLayout(row)
            rl.setContentsMargins(14, 10, 14, 10)
            rl.setSpacing(12)

            badge = QPushButton(prof.default_label, row)
            badge.setStyleSheet(_rgba_pill_css(prof.color_hex))
            badge.setFixedWidth(108)

            info_col = QVBoxLayout()
            info_col.setSpacing(3)
            cnt = counts.get(sid, 0)
            cnt_lbl = QLabel(f"{cnt} utterance{'s' if cnt != 1 else ''}", row)
            cnt_lbl.setStyleSheet("color: #CBD5E1; font-size: 12px; font-weight: 600; background: transparent;")
            info_col.addWidget(cnt_lbl)
            if sid in samples:
                samp = QLabel(f'"{samples[sid]}"', row)
                samp.setWordWrap(True)
                samp.setStyleSheet("color: #94A3B8; font-size: 11px; background: transparent;")
                info_col.addWidget(samp)

            edit = LineEdit(row)
            edit.setPlaceholderText("Enter name (e.g. Venkatesh)")
            edit.setText(prof.custom_name)
            edit.setClearButtonEnabled(True)
            edit.setFixedWidth(230)
            edit.setMinimumHeight(34)
            edit.setStyleSheet(
                "LineEdit, QLineEdit { background-color: #12151C; color: #F8FAFC; "
                "border: 1px solid #3E4658; border-radius: 6px; padding: 4px 10px; font-size: 13px; }"
                "LineEdit:focus, QLineEdit:focus { border: 1px solid #818CF8; background-color: #0F1219; }"
            )
            edit.returnPressed.connect(self._emit_apply)
            self._inputs[sid] = edit

            rl.addWidget(badge)
            rl.addLayout(info_col, 1)
            rl.addWidget(edit)
            self._rows_lay.addWidget(row)

        self._rows_lay.addStretch(1)

    def _emit_apply(self) -> None:
        rename_map = {sid: ed.text().strip() for sid, ed in self._inputs.items()}
        self.apply_clicked.emit(rename_map)


class ManageSpeakersDialog(QDialog):
    """Post-meeting modal opened cleanly after recording completes."""

    def __init__(self, record: MeetingRecord, on_apply_cb, parent=None) -> None:
        super().__init__(parent=parent)
        self.setWindowTitle("Manage Speakers — Assign Names")
        self.resize(680, 460)
        self.setStyleSheet("QDialog { background-color: #16181E; color: #F1F5F9; }")

        lay = QVBoxLayout(self)
        lay.setContentsMargins(20, 18, 20, 18)
        lay.setSpacing(12)
        lay.addWidget(SubtitleLabel(f"Speakers Detected — {record.title}", self))

        self.panel = ManageSpeakersPanel(show_skip=True, parent=self)
        self.panel.load_record(record)
        self.panel.apply_clicked.connect(lambda m: self._handle_apply(on_apply_cb, m))
        self.panel.skip_clicked.connect(self.reject)
        lay.addWidget(self.panel, 1)

    def _handle_apply(self, cb, rename_map: dict[str, str]) -> None:
        cb(rename_map)
        self.accept()
