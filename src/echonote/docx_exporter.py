from __future__ import annotations

import re
import struct
import zipfile
from html import escape
from pathlib import Path
from typing import Callable

from .models import (
    BeforeAfterTable,
    DocGenOptions,
    DocxStylePreset,
    DOCX_STYLE_LABELS,
    EXPLANATION_DEPTH_LABELS,
    ExplanationDepth,
    MeetingAnalysis,
)

_XML_CTRL_RE = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f]")

_CONTENT_TYPES_XML = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Default Extension="png" ContentType="image/png"/>
  <Default Extension="jpg" ContentType="image/jpeg"/>
  <Default Extension="jpeg" ContentType="image/jpeg"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-package.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-package.wordprocessingml.styles+xml"/>
  <Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-package.wordprocessingml.settings+xml"/>
  <Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-package.wordprocessingml.header+xml"/>
  <Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-package.wordprocessingml.footer+xml"/>
</Types>
"""

_ROOT_RELS_XML = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>
"""

_SETTINGS_XML = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:updateFields w:val="true"/>
</w:settings>
"""

_STYLES_XML = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal">
    <w:name w:val="Normal"/>
    <w:rPr>
      <w:rFonts w:ascii="Calibri" w:hAnsi="Calibri"/>
      <w:sz w:val="22"/>
      <w:color w:val="1E293B"/>
    </w:rPr>
    <w:pPr><w:spacing w:after="110" w:line="276" w:lineRule="auto"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Title">
    <w:name w:val="Title"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="48"/><w:color w:val="1E1B4B"/></w:rPr>
    <w:pPr><w:spacing w:before="120" w:after="160"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Subtitle">
    <w:name w:val="Subtitle"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="26"/><w:color w:val="4F46E5"/></w:rPr>
    <w:pPr><w:spacing w:before="40" w:after="200"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading1">
    <w:name w:val="heading 1"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="32"/><w:color w:val="312E81"/></w:rPr>
    <w:pPr><w:keepNext/><w:spacing w:before="280" w:after="120"/><w:pBdr><w:bottom w:val="single" w:sz="8" w:space="4" w:color="C7D2FE"/></w:pBdr></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading2">
    <w:name w:val="heading 2"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="26"/><w:color w:val="0F766E"/></w:rPr>
    <w:pPr><w:keepNext/><w:spacing w:before="220" w:after="90"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading3">
    <w:name w:val="heading 3"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="22"/><w:color w:val="334155"/></w:rPr>
    <w:pPr><w:keepNext/><w:spacing w:before="140" w:after="60"/></w:pPr>
  </w:style>
</w:styles>
"""


def _xml_safe(text: str) -> str:
    clean = _XML_CTRL_RE.sub("", text or "")
    return escape(clean, quote=True)


def _read_image_size(data: bytes) -> tuple[int, int]:
    if len(data) >= 24 and data[:8] == b"\x89PNG\r\n\x1a\n":
        w, h = struct.unpack(">II", data[16:24])
        if w > 0 and h > 0:
            return w, h
    if len(data) >= 4 and data[:2] == b"\xff\xd8":
        idx = 2
        while idx + 9 < len(data):
            if data[idx] != 0xFF:
                idx += 1
                continue
            marker = data[idx + 1]
            if marker in (0xD8, 0xD9, 0x00, 0x01) or (0xD0 <= marker <= 0xD7):
                idx += 2
                continue
            seg_len = struct.unpack(">H", data[idx + 2 : idx + 4])[0]
            if marker in (0xC0, 0xC1, 0xC2, 0xC3) and idx + 8 < len(data):
                h, w = struct.unpack(">HH", data[idx + 5 : idx + 9])
                if w > 0 and h > 0:
                    return w, h
            if seg_len < 2:
                break
            idx += 2 + seg_len
    return 1200, 680


def _p_text(
    text: str,
    *,
    style: str | None = None,
    bold_prefix: str = "",
    fill: str = "",
    border_color: str = "",
    italic: bool = False,
    mono: bool = False,
    center: bool = False,
    color: str = "",
) -> str:
    style_xml = f'<w:pStyle w:val="{style}"/>' if style else ""
    shd_xml = f'<w:shd w:val="clear" w:color="auto" w:fill="{fill}"/>' if fill else ""
    bdr_xml = (
        f'<w:pBdr><w:left w:val="single" w:sz="18" w:space="8" w:color="{border_color}"/></w:pBdr>'
        if border_color
        else ""
    )
    jc_xml = '<w:jc w:val="center"/>' if center else ""
    ind_xml = '<w:ind w:left="140" w:right="140"/>' if (fill or border_color) else ""
    ppr = (
        f"<w:pPr>{style_xml}{jc_xml}{shd_xml}{bdr_xml}{ind_xml}</w:pPr>"
        if (style_xml or jc_xml or shd_xml or bdr_xml or ind_xml)
        else ""
    )
    runs: list[str] = []
    if bold_prefix:
        runs.append(
            '<w:r><w:rPr><w:b/><w:color w:val="0F172A"/></w:rPr>'
            f'<w:t xml:space="preserve">{_xml_safe(bold_prefix)}</w:t></w:r>'
        )
    rpr_parts = []
    if mono:
        rpr_parts.append('<w:rFonts w:ascii="Consolas" w:hAnsi="Consolas"/><w:sz w:val="19"/>')
    if italic:
        rpr_parts.append('<w:i/>')
    if color:
        rpr_parts.append(f'<w:color w:val="{color}"/>')
    elif italic:
        rpr_parts.append('<w:color w:val="475569"/>')
    rpr = f"<w:rPr>{''.join(rpr_parts)}</w:rPr>" if rpr_parts else ""

    lines = (text or "").splitlines() or [""]
    for li, line in enumerate(lines):
        if li > 0:
            runs.append("<w:r><w:br/></w:r>")
        runs.append(f'<w:r>{rpr}<w:t xml:space="preserve">{_xml_safe(line)}</w:t></w:r>')
    return f"<w:p>{ppr}{''.join(runs)}</w:p>"


def _p_page_break() -> str:
    return '<w:p><w:r><w:br w:type="page"/></w:r></w:p>'


def _p_toc_field() -> str:
    return (
        "<w:p>"
        '<w:r><w:fldChar w:fldCharType="begin"/></w:r>'
        '<w:r><w:instrText xml:space="preserve"> TOC \\o "1-3" \\h \\z \\u </w:instrText></w:r>'
        '<w:r><w:fldChar w:fldCharType="separate"/></w:r>'
        '<w:r><w:rPr><w:i/><w:color w:val="64748B"/></w:rPr>'
        '<w:t>Right-click and choose "Update Field" in Microsoft Word to refresh dynamic page numbers.</w:t></w:r>'
        '<w:r><w:fldChar w:fldCharType="end"/></w:r>'
        "</w:p>"
    )


def _tbl_xml(
    headers: list[str],
    rows: list[list[str]],
    *,
    col_widths_dxa: list[int] | None = None,
    header_fill: str = "312E81",
) -> str:
    n_cols = max(1, len(headers) if headers else (len(rows[0]) if rows else 1))
    total_w = 9720  # ~6.75 in inside 0.75-1.0in margins
    if col_widths_dxa and len(col_widths_dxa) == n_cols:
        widths = col_widths_dxa
    else:
        widths = [total_w // n_cols] * n_cols

    grid = "".join(f'<w:gridCol w:w="{cw}"/>' for cw in widths)
    tbl_pr = (
        "<w:tblPr>"
        f'<w:tblW w:w="{sum(widths)}" w:type="dxa"/>'
        '<w:tblBorders>'
        '<w:top w:val="single" w:sz="6" w:space="0" w:color="CBD5E1"/>'
        '<w:left w:val="single" w:sz="6" w:space="0" w:color="CBD5E1"/>'
        '<w:bottom w:val="single" w:sz="8" w:space="0" w:color="94A3B8"/>'
        '<w:right w:val="single" w:sz="6" w:space="0" w:color="CBD5E1"/>'
        '<w:insideH w:val="single" w:sz="4" w:space="0" w:color="E2E8F0"/>'
        '<w:insideV w:val="single" w:sz="4" w:space="0" w:color="E2E8F0"/>'
        "</w:tblBorders>"
        '<w:tblCellMar><w:top w:w="80" w:type="dxa"/><w:left w:w="120" w:type="dxa"/><w:bottom w:w="80" w:type="dxa"/><w:right w:w="120" w:type="dxa"/></w:tblCellMar>'
        "</w:tblPr>"
    )

    tr_parts: list[str] = []
    if headers:
        cells = []
        for ci in range(n_cols):
            val = headers[ci] if ci < len(headers) else ""
            cells.append(
                "<w:tc>"
                f'<w:tcPr><w:tcW w:w="{widths[ci]}" w:type="dxa"/><w:shd w:val="clear" w:color="auto" w:fill="{header_fill}"/></w:tcPr>'
                f'<w:p><w:pPr><w:spacing w:after="40"/></w:pPr><w:r><w:rPr><w:b/><w:sz w:val="20"/><w:color w:val="FFFFFF"/></w:rPr>'
                f'<w:t xml:space="preserve">{_xml_safe(val)}</w:t></w:r></w:p>'
                "</w:tc>"
            )
        tr_parts.append(f"<w:tr><w:trPr><w:tblHeader/></w:trPr>{''.join(cells)}</w:tr>")

    for ri, row in enumerate(rows):
        bg = "F8FAFC" if ri % 2 == 1 else "FFFFFF"
        cells = []
        for ci in range(n_cols):
            val = row[ci] if ci < len(row) else ""
            cells.append(
                "<w:tc>"
                f'<w:tcPr><w:tcW w:w="{widths[ci]}" w:type="dxa"/><w:shd w:val="clear" w:color="auto" w:fill="{bg}"/></w:tcPr>'
                f'<w:p><w:pPr><w:spacing w:after="40"/></w:pPr><w:r><w:rPr><w:sz w:val="20"/><w:color w:val="1E293B"/></w:rPr>'
                f'<w:t xml:space="preserve">{_xml_safe(val)}</w:t></w:r></w:p>'
                "</w:tc>"
            )
        tr_parts.append(f"<w:tr><w:trPr><w:cantSplit/></w:trPr>{''.join(cells)}</w:tr>")

    return f"<w:tbl>{tbl_pr}<w:tblGrid>{grid}</w:tblGrid>{''.join(tr_parts)}</w:tbl>"


def _p_image(rid: str, doc_pr_id: int, name: str, width_px: int, height_px: int) -> str:
    cx = 5670000
    cy = max(1200000, min(6800000, int(cx * height_px / max(1, width_px))))
    esc_name = _xml_safe(name)
    return (
        '<w:p><w:pPr><w:jc w:val="center"/><w:spacing w:before="100" w:after="80"/></w:pPr>'
        "<w:r><w:drawing>"
        '<wp:inline distT="0" distB="0" distL="0" distR="0" '
        'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing">'
        f'<wp:extent cx="{cx}" cy="{cy}"/>'
        '<wp:effectExtent l="0" t="0" r="0" b="0"/>'
        f'<wp:docPr id="{doc_pr_id}" name="{esc_name}"/>'
        '<wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/></wp:cNvGraphicFramePr>'
        '<a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
        '<a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        "<pic:nvPicPr>"
        f'<pic:cNvPr id="{doc_pr_id}" name="{esc_name}"/>'
        "<pic:cNvPicPr/>"
        "</pic:nvPicPr>"
        "<pic:blipFill>"
        f'<a:blip r:embed="{rid}" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"/>'
        "<a:stretch><a:fillRect/></a:stretch>"
        "</pic:blipFill>"
        "<pic:spPr>"
        f'<a:xfrm><a:off x="0" y="0"/><a:ext cx="{cx}" cy="{cy}"/></a:xfrm>'
        '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>'
        "</pic:spPr>"
        "</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>"
    )


def _header_xml(clean_title: str) -> str:
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:p><w:pPr><w:jc w:val="right"/></w:pPr>'
        f'<w:r><w:rPr><w:i/><w:sz w:val="18"/><w:color w:val="64748B"/></w:rPr>'
        f'<w:t xml:space="preserve">EchoNote Learning Guide  |  {_xml_safe(clean_title[:56])}</w:t></w:r>'
        "</w:p></w:hdr>"
    )


def _footer_xml() -> str:
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:p><w:pPr><w:jc w:val="center"/></w:pPr>'
        '<w:r><w:rPr><w:sz w:val="18"/><w:color w:val="64748B"/></w:rPr>'
        '<w:t xml:space="preserve">Generated by EchoNote  •  Page </w:t></w:r>'
        '<w:r><w:fldChar w:fldCharType="begin"/></w:r>'
        '<w:r><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r>'
        '<w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>'
        '<w:r><w:rPr><w:sz w:val="18"/><w:color w:val="64748B"/></w:rPr><w:t xml:space="preserve"> of </w:t></w:r>'
        '<w:r><w:fldChar w:fldCharType="begin"/></w:r>'
        '<w:r><w:instrText xml:space="preserve"> NUMPAGES </w:instrText></w:r>'
        '<w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>'
        "</w:p></w:ftr>"
    )


def write_explanation_docx(
    out_path: Path,
    *,
    title: str,
    overview: str,
    analysis: MeetingAnalysis,
    topic_images: list[tuple[Path, str]],
    options: DocGenOptions | None = None,
    on_progress: Callable[[str], None] | None = None,
) -> Path:
    """Writes a 16-section structured, editable OOXML .docx training guide with tables, callouts & visuals."""
    if on_progress is not None:
        try:
            on_progress("Formatting DOCX...")
        except Exception:
            pass

    if options is None:
        try:
            style_enum = DocxStylePreset(analysis.doc_style)
        except Exception:
            style_enum = DocxStylePreset.VISUAL_GUIDE
        try:
            depth_enum = ExplanationDepth(analysis.explanation_depth)
        except Exception:
            depth_enum = ExplanationDepth.BEGINNER
        opts = DocGenOptions(style=style_enum, depth=depth_enum).with_preset_defaults()
    else:
        opts = options.with_preset_defaults()

    # Reserve rId1=styles, rId2=header1, rId3=footer1, rId4=settings
    media_entries: list[tuple[str, str, bytes]] = []
    body_parts: list[str] = []
    next_rid = 5
    next_pic_id = 1

    def embed_image(img_path: Path, caption: str) -> None:
        nonlocal next_rid, next_pic_id
        if not opts.include_diagrams:
            return
        if not img_path.exists() or img_path.suffix.lower() not in (".png", ".jpg", ".jpeg"):
            return
        raw = img_path.read_bytes()
        if len(raw) < 256:
            return
        if not (raw.startswith(b"\x89PNG\r\n\x1a\n") or raw.startswith(b"\xff\xd8")):
            return
        rid = f"rId{next_rid}"
        next_rid += 1
        ext = img_path.suffix.lower().lstrip(".")
        media_name = f"media/img_{len(media_entries) + 1}.{ext}"
        media_entries.append((rid, media_name, raw))
        w, h = _read_image_size(raw)
        body_parts.append(_p_image(rid, next_pic_id, img_path.name, w, h))
        next_pic_id += 1
        if caption:
            body_parts.append(_p_text(caption, italic=True, center=True))

    clean_title = title.strip() or "Visual Concept Learning Guide"
    style_label = DOCX_STYLE_LABELS.get(opts.style, "Visual Learning Guide")
    depth_label = EXPLANATION_DEPTH_LABELS.get(opts.depth, "Beginner")

    # SECTION 1: Cover Page
    body_parts.append(_p_text("ECHONOTE LEARNING & KNOWLEDGE GUIDE", bold_prefix="", color="4F46E5"))
    body_parts.append(_p_text(clean_title, style="Title"))
    body_parts.append(_p_text(f"{style_label}  •  {depth_label} Depth  •  {analysis.domain}", style="Subtitle"))
    body_parts.append(_p_text(overview.strip() or analysis.executive_summary, fill="EEF2FF", border_color="4F46E5"))

    # SECTION 2: Meeting Overview Table
    body_parts.append(_p_text("Session & Document Overview", style="Heading1"))
    body_parts.append(
        _tbl_xml(
            ["Attribute", "Details"],
            [
                ["Subject Domain", analysis.domain or "General Technical Knowledge"],
                ["Primary Purpose", analysis.meeting_purpose or clean_title],
                ["Target Audience", analysis.target_audience or "Learners and Practitioners"],
                ["Document Preset", f"{style_label} ({depth_label} Level)"],
                ["AI Processing Engine", analysis.engine_used],
                ["Topics Covered", str(len(analysis.topic_explanations) or len(analysis.topics_discussed))],
            ],
            col_widths_dxa=[2800, 6920],
            header_fill="1E293B",
        )
    )
    if opts.style not in (DocxStylePreset.EXECUTIVE_SUMMARY, DocxStylePreset.ACTIONS_AND_DECISIONS):
        body_parts.append(_p_page_break())

    # SECTION 3: Executive Summary
    body_parts.append(_p_text("Executive Summary", style="Heading1"))
    for para in (analysis.executive_summary or "").split("\n\n"):
        if para.strip():
            body_parts.append(_p_text(para.strip()))

    # SECTION 4: Table of Contents
    if opts.style not in (DocxStylePreset.EXECUTIVE_SUMMARY, DocxStylePreset.ACTIONS_AND_DECISIONS):
        body_parts.append(_p_text("Table of Contents", style="Heading1"))
        body_parts.append(_p_toc_field())

    # SECTION 5: Topics & Subtopics Overview Table
    topics = analysis.topic_explanations
    if topics:
        body_parts.append(_p_text("Topics & Subtopics Overview", style="Heading1"))
        body_parts.append(
            _tbl_xml(
                ["#", "Concept Title", "Subtopics", "Key Takeaway"],
                [
                    [
                        str(i),
                        te.topic,
                        ", ".join(te.subtopics[:3]) if te.subtopics else "Core workflow",
                        te.key_takeaway or te.simple_meaning[:95],
                    ]
                    for i, te in enumerate(topics, 1)
                ],
                col_widths_dxa=[600, 2900, 2600, 3620],
                header_fill="312E81",
            )
        )

    # SECTION 6-11: Detailed Concept Explanations (excluded only in compact Executive / Actions presets)
    show_deep_topics = opts.style not in (
        DocxStylePreset.EXECUTIVE_SUMMARY,
        DocxStylePreset.ACTIONS_AND_DECISIONS,
    )
    if show_deep_topics and topics:
        body_parts.append(_p_text("Topics Covered & Visual Explanations", style="Heading1"))
        for idx, te in enumerate(topics, 1):
            body_parts.append(_p_text(f"{idx}. {te.topic}", style="Heading2"))
            if te.related_topics:
                body_parts.append(
                    _p_text(
                        ", ".join(te.related_topics),
                        bold_prefix="Connected Topics: ",
                        italic=True,
                    )
                )

            body_parts.append(_p_text(te.simple_meaning, bold_prefix="Simple Meaning: "))

            if te.why_it_matters and opts.style != DocxStylePreset.STANDARD_SUMMARY:
                body_parts.append(_p_text(te.why_it_matters, bold_prefix="Why It Matters: "))

            if opts.include_diagrams and idx - 1 < len(topic_images):
                img_path, caption = topic_images[idx - 1]
                if str(img_path) and img_path.exists():
                    embed_image(img_path, caption)
                for ext in ("png", "jpg", "jpeg"):
                    ref_p = out_path.parent / "diagrams" / f"topic_{idx}_ref.{ext}"
                    if ref_p.exists():
                        embed_image(ref_p, f"Reference Illustration — {te.topic}")
                        break

            if te.how_speaker_explained:
                body_parts.append(_p_text(te.how_speaker_explained, bold_prefix="How It Works: "))

            if te.workflow_steps:
                body_parts.append(_p_text("Step-by-Step Mechanism", style="Heading3"))
                for s_idx, step in enumerate(te.workflow_steps, 1):
                    body_parts.append(_p_text(f"  {s_idx}. {step}"))

            if opts.include_examples and te.real_example:
                body_parts.append(
                    _p_text(te.real_example, bold_prefix="Worked Example: ", fill="EEF2FF", border_color="4F46E5")
                )
            if opts.include_examples and te.expected_result:
                body_parts.append(
                    _p_text(te.expected_result, bold_prefix="Expected Result: ", fill="ECFDF5", border_color="059669")
                )

            if opts.include_examples and te.before_after_table is not None:
                ba: BeforeAfterTable = te.before_after_table
                body_parts.append(_p_text(f"Before & After: {ba.operation_label}", style="Heading3"))
                if ba.before_rows:
                    body_parts.append(_p_text(ba.before_title, bold_prefix="Input State — "))
                    body_parts.append(_tbl_xml(ba.before_headers, ba.before_rows, header_fill="334155"))
                if ba.after_rows:
                    body_parts.append(_p_text(ba.after_title, bold_prefix="Output State — "))
                    body_parts.append(_tbl_xml(ba.after_headers, ba.after_rows, header_fill="0D9488"))

            if opts.include_code and analysis.code_relevant and te.code_examples:
                for ce in te.code_examples:
                    body_parts.append(_p_text(f"{ce.title} ({ce.language})", style="Heading3"))
                    body_parts.append(_p_text(ce.purpose, bold_prefix="Purpose: "))
                    body_parts.append(_p_text(ce.code, fill="F1F5F9", border_color="475569", mono=True))
                    if ce.inputs_description or ce.outputs_description:
                        body_parts.append(
                            _p_text(
                                f"Inputs: {ce.inputs_description or 'N/A'}  |  Outputs: {ce.outputs_description or 'N/A'}",
                                bold_prefix="Data Contract: ",
                            )
                        )
                    if ce.line_explanations:
                        for le in ce.line_explanations:
                            body_parts.append(_p_text(f"• {le}"))
                    if ce.common_errors:
                        for err in ce.common_errors:
                            body_parts.append(_p_text(err, bold_prefix="Common Error: ", fill="FEF2F2", border_color="DC2626"))

            if te.real_world_use_cases and opts.style != DocxStylePreset.STANDARD_SUMMARY:
                body_parts.append(_p_text("Real-World Use Cases", style="Heading3"))
                for uc in te.real_world_use_cases:
                    body_parts.append(_p_text(f"• {uc}"))

            if te.common_mistakes or te.best_practices:
                if te.common_mistakes:
                    body_parts.append(_p_text("Common Mistakes to Avoid", style="Heading3"))
                    for cm in te.common_mistakes:
                        body_parts.append(_p_text(f"• {cm}", fill="FEF3C7", border_color="D97706"))
                if te.best_practices:
                    body_parts.append(_p_text("Recommended Best Practices", style="Heading3"))
                    for bp in te.best_practices:
                        body_parts.append(_p_text(f"• {bp}"))

            if te.key_takeaway:
                body_parts.append(
                    _p_text(te.key_takeaway, bold_prefix="Key Takeaway: ", fill="F0FDFA", border_color="0D9488")
                )

            if opts.include_source_refs and (te.meeting_facts or te.educational_notes):
                body_parts.append(_p_text("Session Notes vs. Added Educational Guide", style="Heading3"))
                for mf in te.meeting_facts:
                    body_parts.append(_p_text(mf, bold_prefix="[From Session] "))
                for en in te.educational_notes:
                    body_parts.append(_p_text(en, bold_prefix="[Educational Guide] ", italic=True))

    # SECTION 12: Core Takeaways, Q&A & Business Rules
    outcomes = [d for d in (analysis.decisions_made or []) if "no explicit decisions" not in d.lower()]
    if analysis.important_points or analysis.learning_outcomes:
        body_parts.append(_p_text("Core Takeaways & Learning Outcomes", style="Heading1"))
        for lo in analysis.learning_outcomes:
            body_parts.append(_p_text(f"✓ {lo}"))
        for pt in analysis.important_points:
            body_parts.append(_p_text(f"• {pt}"))

    if analysis.business_rules and show_deep_topics:
        body_parts.append(_p_text("Business Rules & Constraints", style="Heading1"))
        for rule in analysis.business_rules:
            body_parts.append(_p_text(f"• {rule}"))

    if analysis.qa_items and show_deep_topics:
        body_parts.append(_p_text("Questions & Clarifications", style="Heading1"))
        for qa in analysis.qa_items:
            body_parts.append(_p_text(qa.question, bold_prefix="Q: "))
            body_parts.append(_p_text(qa.answer, bold_prefix="A: ", fill="F8FAFC"))

    if analysis.risks_and_blockers:
        body_parts.append(_p_text("Risks, Pitfalls & Watch-Outs", style="Heading1"))
        for r in analysis.risks_and_blockers:
            body_parts.append(_p_text(f"• {r}", fill="FEF3C7", border_color="D97706"))

    # SECTION 13: Decisions & Genuine Action Items Table
    body_parts.append(_p_text("Decisions & Genuine Action Items", style="Heading1"))
    if outcomes:
        body_parts.append(_p_text("Confirmed Decisions", style="Heading2"))
        for d in outcomes:
            body_parts.append(_p_text(f"• {d}"))
    body_parts.append(_p_text("Verified Action Items", style="Heading2"))
    if analysis.action_item_entries:
        body_parts.append(
            _tbl_xml(
                ["Action Item", "Owner", "Deadline", "Status"],
                [
                    [e.task, e.owner, e.deadline, e.status]
                    for e in analysis.action_item_entries
                ],
                col_widths_dxa=[4820, 1800, 1800, 1300],
                header_fill="0F766E",
            )
        )
    else:
        for act in analysis.action_items:
            body_parts.append(_p_text(f"• {act}"))

    # SECTION 14: Practice Exercises
    if opts.include_exercises and analysis.practice_exercises and show_deep_topics:
        body_parts.append(_p_text("Practice Exercises", style="Heading1"))
        for ex_i, ex in enumerate(analysis.practice_exercises, 1):
            body_parts.append(_p_text(f"{ex_i}. {ex}"))

    # SECTION 15: Glossary
    if opts.include_glossary and analysis.glossary and show_deep_topics:
        body_parts.append(_p_text("Glossary of Key Terms", style="Heading1"))
        body_parts.append(
            _tbl_xml(
                ["Term", "Plain-English Definition", "Context"],
                [[g.term, g.definition, g.context] for g in analysis.glossary],
                col_widths_dxa=[2200, 5320, 2200],
                header_fill="1E293B",
            )
        )

    # SECTION 16: Source Traceability & STT Repairs
    if opts.include_source_refs and (analysis.stt_repairs or analysis.uncertain_interpretations):
        body_parts.append(_p_text("Transcript Cleaning & Source Traceability", style="Heading1"))
        if analysis.stt_repairs:
            body_parts.append(_p_text("Context-Verified Terminology Corrections:", bold_prefix=""))
            for rep in analysis.stt_repairs:
                body_parts.append(_p_text(f"• {rep}"))
        if analysis.uncertain_interpretations:
            body_parts.append(_p_text("Ambiguous Phrases Flagged Without Guessing:", bold_prefix=""))
            for unc in analysis.uncertain_interpretations:
                body_parts.append(_p_text(f"• {unc}", fill="FEF3C7"))

    document_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        "<w:body>"
        + "".join(body_parts)
        + '<w:sectPr>'
        '<w:headerReference w:type="default" r:id="rId2"/>'
        '<w:footerReference w:type="default" r:id="rId3"/>'
        '<w:pgSz w:w="12240" w:h="15840"/>'
        '<w:pgMar w:top="1080" w:right="1080" w:bottom="1080" w:left="1080" w:header="540" w:footer="540"/>'
        "</w:sectPr>"
        "</w:body></w:document>"
    )

    rels_parts = [
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>',
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/>',
        '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>',
        '<Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>',
    ]
    for rid, target, _ in media_entries:
        rels_parts.append(
            f'<Relationship Id="{rid}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="{target}"/>'
        )
    doc_rels_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        + "".join(rels_parts)
        + "</Relationships>"
    )

    out_path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(out_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("[Content_Types].xml", _CONTENT_TYPES_XML)
        zf.writestr("_rels/.rels", _ROOT_RELS_XML)
        zf.writestr("word/styles.xml", _STYLES_XML)
        zf.writestr("word/settings.xml", _SETTINGS_XML)
        zf.writestr("word/header1.xml", _header_xml(clean_title))
        zf.writestr("word/footer1.xml", _footer_xml())
        zf.writestr("word/_rels/document.xml.rels", doc_rels_xml)
        zf.writestr("word/document.xml", document_xml)
        for _, target, img_bytes in media_entries:
            zf.writestr(f"word/{target}", img_bytes)
    return out_path
