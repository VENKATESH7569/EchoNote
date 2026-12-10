from __future__ import annotations

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QDialog, QHBoxLayout, QVBoxLayout
from qfluentwidgets import (
    BodyLabel,
    isDarkTheme,
    CaptionLabel,
    ComboBox,
    PrimaryPushButton,
    PushButton,
    SubtitleLabel,
    SwitchButton,
)

from ..models import (
    DOCX_STYLE_LABELS,
    EXPLANATION_DEPTH_LABELS,
    DocGenOptions,
    DocxStylePreset,
    ExplanationDepth,
)


class DocOptionsDialog(QDialog):
    """Per-upload dialog for customizing DOCX style, explanation depth, and sections."""

    def __init__(self, initial: DocGenOptions | None = None, parent=None) -> None:
        super().__init__(parent=parent)
        opts = initial or DocGenOptions()
        self.initial = opts
        self.setWindowTitle("Customize Learning Guide & DOCX")
        self.resize(520, 470)
        self.setMinimumWidth(450)
        if isDarkTheme():
            self.setStyleSheet("QDialog { background-color: #202020; }")

        lay = QVBoxLayout(self)
        lay.setContentsMargins(20, 18, 20, 18)
        lay.setSpacing(12)

        lay.addWidget(SubtitleLabel("Create a learning document", self))
        desc = CaptionLabel(
            "Choose a format and reading level. A language model teaches each topic using the class notes as evidence. Offline mode uses the installed local model.",
            self,
        )
        desc.setWordWrap(True)
        lay.addWidget(desc)

        style_row = QHBoxLayout()
        style_row.addWidget(BodyLabel("Document Style", self))
        style_row.addStretch(1)
        self.cmb_style = ComboBox(self)
        self._styles = list(DocxStylePreset)
        for p in self._styles:
            self.cmb_style.addItem(DOCX_STYLE_LABELS[p])
        self.cmb_style.setCurrentIndex(
            self._styles.index(opts.style) if opts.style in self._styles else 0
        )
        self.cmb_style.setMinimumWidth(240)
        style_row.addWidget(self.cmb_style)
        lay.addLayout(style_row)

        depth_row = QHBoxLayout()
        depth_row.addWidget(BodyLabel("Explanation Depth", self))
        depth_row.addStretch(1)
        self.cmb_depth = ComboBox(self)
        self._depths = list(ExplanationDepth)
        for d in self._depths:
            self.cmb_depth.addItem(EXPLANATION_DEPTH_LABELS[d])
        self.cmb_depth.setCurrentIndex(
            self._depths.index(opts.depth) if opts.depth in self._depths else 0
        )
        self.cmb_depth.setMinimumWidth(240)
        depth_row.addWidget(self.cmb_depth)
        lay.addLayout(depth_row)

        def _add_toggle(label: str, checked: bool) -> SwitchButton:
            row = QHBoxLayout()
            lbl = BodyLabel(label, self)
            lbl.setAlignment(Qt.AlignmentFlag.AlignVCenter | Qt.AlignmentFlag.AlignLeft)
            row.addWidget(lbl)
            row.addStretch(1)
            sw = SwitchButton(self)
            sw.setAccessibleName(label)
            sw.setChecked(checked)
            row.addWidget(sw)
            lay.addLayout(row)
            return sw

        self.sw_diagrams = _add_toggle("Include Visual Diagrams", opts.include_diagrams)
        self.sw_examples = _add_toggle("Include Worked Examples", opts.include_examples)
        self.sw_code = _add_toggle("Include Code Examples (when relevant)", opts.include_code)
        self.sw_exercises = _add_toggle("Include Practice Exercises", opts.include_exercises)
        self.sw_glossary = _add_toggle("Include Glossary", opts.include_glossary)
        self.sw_source_refs = _add_toggle("Keep internal source references", opts.include_source_refs)

        self.preset_hint = CaptionLabel("", self)
        self.preset_hint.setWordWrap(True)
        lay.addWidget(self.preset_hint)
        self.cmb_style.currentIndexChanged.connect(self._update_hint)
        self._update_hint()

        lay.addStretch(1)
        btn_row = QHBoxLayout()
        btn_row.addStretch(1)
        self.btn_cancel = PushButton("Cancel", self)
        self.btn_generate = PrimaryPushButton("Generate PDF guide", self)
        self.btn_cancel.clicked.connect(self.reject)
        self.btn_generate.clicked.connect(self.accept)
        btn_row.addWidget(self.btn_cancel)
        btn_row.addWidget(self.btn_generate)
        lay.addLayout(btn_row)

    def _update_hint(self) -> None:
        style = self._styles[max(0, self.cmb_style.currentIndex())]
        compact = style in (DocxStylePreset.EXECUTIVE_SUMMARY, DocxStylePreset.ACTIONS_AND_DECISIONS)
        standard = style == DocxStylePreset.STANDARD_SUMMARY
        for control in (self.sw_examples, self.sw_diagrams):
            control.setEnabled(not compact)
        for control in (self.sw_code, self.sw_exercises, self.sw_glossary):
            control.setEnabled(not compact and not standard)
        self.sw_source_refs.setEnabled(style not in (DocxStylePreset.EXECUTIVE_SUMMARY, DocxStylePreset.STANDARD_SUMMARY))
        if style == DocxStylePreset.EXECUTIVE_SUMMARY:
            self.preset_hint.setText(
                "Executive Summary keeps the DOCX compact and automatically omits diagrams, worked examples, code cards, exercises, and glossary."
            )
        elif style == DocxStylePreset.ACTIONS_AND_DECISIONS:
            self.preset_hint.setText(
                "Action Items and Decisions highlights decisions, owners, and deadlines with a compact topic overview."
            )
        elif style == DocxStylePreset.STANDARD_SUMMARY:
            self.preset_hint.setText(
                "Standard Meeting Summary keeps core topics, examples, and optional diagrams while omitting code/exercise appendices."
            )
        else:
            self.preset_hint.setText(
                "Examples are labeled as illustrative. Internal references link the analysis to the full notes."
            )

    def selected_options(self) -> DocGenOptions:
        return DocGenOptions(
            public_image_terms=self.initial.public_image_terms,
            visual_manifest=self.initial.visual_manifest,
            style=self._styles[max(0, self.cmb_style.currentIndex())],
            depth=self._depths[max(0, self.cmb_depth.currentIndex())],
            include_diagrams=self.sw_diagrams.isChecked(),
            include_examples=self.sw_examples.isChecked(),
            include_code=self.sw_code.isChecked(),
            include_exercises=self.sw_exercises.isChecked(),
            include_glossary=self.sw_glossary.isChecked(),
            include_source_refs=self.sw_source_refs.isChecked(),
        )


def prompt_doc_options(parent, initial: DocGenOptions | None = None) -> DocGenOptions | None:
    dlg = DocOptionsDialog(initial=initial, parent=parent)
    if dlg.exec() == QDialog.DialogCode.Accepted:
        return dlg.selected_options()
    return None
