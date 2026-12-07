from __future__ import annotations

import struct
import zipfile
from html import escape
from pathlib import Path

from .models import MeetingAnalysis

_CONTENT_TYPES_XML = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Default Extension="png" ContentType="image/png"/>
  <Default Extension="jpg" ContentType="image/jpeg"/>
  <Default Extension="jpeg" ContentType="image/jpeg"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
</Types>
"""

_ROOT_RELS_XML = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>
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
    <w:pPr><w:spacing w:after="120" w:line="276" w:lineRule="auto"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Title">
    <w:name w:val="Title"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="44"/><w:color w:val="1E1B4B"/></w:rPr>
    <w:pPr><w:spacing w:before="80" w:after="160"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading1">
    <w:name w:val="heading 1"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="32"/><w:color w:val="312E81"/></w:rPr>
    <w:pPr><w:spacing w:before="240" w:after="120"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading2">
    <w:name w:val="heading 2"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="26"/><w:color w:val="0F766E"/></w:rPr>
    <w:pPr><w:spacing w:before="200" w:after="80"/></w:pPr>
  </w:style>
</w:styles>
"""


def _read_image_size(data: bytes) -> tuple[int, int]:
    """Reads pixel (width, height) from PNG or JPEG header, defaulting cleanly to 1200x680."""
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


def _p_text(text: str, *, style: str | None = None, bold_prefix: str = "", fill: str = "", italic: bool = False) -> str:
    style_xml = f'<w:pStyle w:val="{style}"/>' if style else ""
    shd_xml = f'<w:shd w:val="clear" w:color="auto" w:fill="{fill}"/>' if fill else ""
    ppr = f"<w:pPr>{style_xml}{shd_xml}</w:pPr>" if (style_xml or shd_xml) else ""
    runs = []
    if bold_prefix:
        runs.append(
            '<w:r><w:rPr><w:b/><w:color w:val="0F172A"/></w:rPr>'
            f'<w:t xml:space="preserve">{escape(bold_prefix)}</w:t></w:r>'
        )
    rpr = "<w:rPr><w:i/><w:color w:val=\"475569\"/></w:rPr>" if italic else ""
    runs.append(f'<w:r>{rpr}<w:t xml:space="preserve">{escape(text)}</w:t></w:r>')
    return f"<w:p>{ppr}{''.join(runs)}</w:p>"


def _p_image(rid: str, doc_pr_id: int, name: str, width_px: int, height_px: int) -> str:
    cx = 5670000  # ~6.2 inches wide inside standard 1-inch margins
    cy = max(1200000, min(6800000, int(cx * height_px / max(1, width_px))))
    esc_name = escape(name)
    return (
        "<w:p><w:pPr><w:jc w:val=\"center\"/><w:spacing w:before=\"80\" w:after=\"120\"/></w:pPr>"
        "<w:r><w:drawing>"
        "<wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\" "
        "xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\">"
        f"<wp:extent cx=\"{cx}\" cy=\"{cy}\"/>"
        "<wp:effectExtent l=\"0\" t=\"0\" r=\"0\" b=\"0\"/>"
        f"<wp:docPr id=\"{doc_pr_id}\" name=\"{esc_name}\"/>"
        "<wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" noChangeAspect=\"1\"/></wp:cNvGraphicFramePr>"
        "<a:graphic xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\">"
        "<a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\">"
        "<pic:pic xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\">"
        "<pic:nvPicPr>"
        f"<pic:cNvPr id=\"{doc_pr_id}\" name=\"{esc_name}\"/>"
        "<pic:cNvPicPr/>"
        "</pic:nvPicPr>"
        "<pic:blipFill>"
        f"<a:blip r:embed=\"{rid}\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"/>"
        "<a:stretch><a:fillRect/></a:stretch>"
        "</pic:blipFill>"
        "<pic:spPr>"
        f"<a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"{cx}\" cy=\"{cy}\"/></a:xfrm>"
        "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>"
        "</pic:spPr>"
        "</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>"
    )


def write_explanation_docx(
    out_path: Path,
    *,
    title: str,
    overview: str,
    analysis: MeetingAnalysis,
    topic_images: list[tuple[Path, str]],
) -> Path:
    """Writes a standalone OOXML .docx study guide with inline visual PNG/JPEG diagrams for every topic."""
    media_entries: list[tuple[str, str, bytes]] = []  # (rid, archive_rel_target, bytes)
    body_parts: list[str] = []
    next_rid = 2
    next_pic_id = 1

    def embed_image(img_path: Path, caption: str) -> None:
        nonlocal next_rid, next_pic_id
        if not img_path.exists():
            return
        raw = img_path.read_bytes()
        if len(raw) < 64:
            return
        ext = img_path.suffix.lower().lstrip(".")
        if ext not in ("png", "jpg", "jpeg"):
            return
        rid = f"rId{next_rid}"
        next_rid += 1
        media_name = f"media/img_{len(media_entries) + 1}.{ext}"
        media_entries.append((rid, media_name, raw))
        w, h = _read_image_size(raw)
        body_parts.append(_p_image(rid, next_pic_id, img_path.name, w, h))
        next_pic_id += 1
        if caption:
            body_parts.append(_p_text(caption, italic=True))

    clean_title = title.strip() or "Complete Topic Guide & Visual Explanations"
    body_parts.append(_p_text(clean_title, style="Title"))
    body_parts.append(
        _p_text(
            "Simple Plain-English Topic Guide & Visual Diagrams",
            style="Heading2",
        )
    )
    body_parts.append(_p_text(overview.strip() or analysis.executive_summary))

    topics = analysis.topic_explanations
    if topics:
        body_parts.append(_p_text("Topics Covered & Visual Explanations", style="Heading1"))
        for idx, te in enumerate(topics, 1):
            body_parts.append(_p_text(f"{idx}. {te.topic}", style="Heading2"))
            body_parts.append(_p_text(te.simple_meaning, bold_prefix="Simple Meaning: "))
            if idx - 1 < len(topic_images):
                img_path, caption = topic_images[idx - 1]
                embed_image(img_path, caption)
            for ext in ("png", "jpg", "jpeg"):
                ref_p = out_path.parent / "diagrams" / f"topic_{idx}_ref.{ext}"
                if ref_p.exists():
                    embed_image(ref_p, f"Reference Illustration — {te.topic}")
                    break
            if te.how_speaker_explained:
                body_parts.append(
                    _p_text(te.how_speaker_explained, bold_prefix="How It Works: ")
                )
            if te.real_example:
                body_parts.append(
                    _p_text(te.real_example, bold_prefix="Worked Example: ", fill="EEF2FF")
                )
            if te.workflow_steps:
                body_parts.append(_p_text("Step-by-Step Guide:", bold_prefix=""))
                for s_idx, step in enumerate(te.workflow_steps, 1):
                    body_parts.append(_p_text(f"  {s_idx}. {step}"))
    elif topic_images:
        for img_path, caption in topic_images:
            embed_image(img_path, caption)

    # Other key concepts, conclusions, practical rules & takeaways from the material
    outcomes = [d for d in (analysis.decisions_made or []) if "no explicit decisions" not in d.lower()]
    if outcomes:
        body_parts.append(_p_text("Key Principles & Rules to Remember", style="Heading1"))
        for item in outcomes:
            body_parts.append(_p_text(f"• {item}"))

    if analysis.important_points:
        body_parts.append(_p_text("Core Takeaways", style="Heading1"))
        for pt in analysis.important_points:
            body_parts.append(_p_text(f"• {pt}"))

    if analysis.action_items:
        body_parts.append(_p_text("Practice & Next Steps", style="Heading1"))
        for act in analysis.action_items:
            body_parts.append(_p_text(f"☐ {act}"))

    if analysis.risks_and_blockers:
        body_parts.append(_p_text("Common Mistakes & Watch-Outs", style="Heading1"))
        for risk in analysis.risks_and_blockers:
            body_parts.append(_p_text(f"• {risk}", fill="FEF3C7"))

    document_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        "<w:body>"
        + "".join(body_parts)
        + '<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>'
        '<w:pgMar w:top="1080" w:right="1080" w:bottom="1080" w:left="1080"/></w:sectPr>'
        "</w:body></w:document>"
    )

    rels_parts = [
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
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
        zf.writestr("word/_rels/document.xml.rels", doc_rels_xml)
        zf.writestr("word/document.xml", document_xml)
        for _, target, img_bytes in media_entries:
            zf.writestr(f"word/{target}", img_bytes)
    return out_path
