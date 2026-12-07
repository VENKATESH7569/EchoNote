from __future__ import annotations

import html
import os
import re
import threading
from pathlib import Path
from urllib.parse import quote

import requests

from .models import SpeakerProfile, TopicExplanation, TranscriptSegment
from .security import validate_https_download_url

_QT_APP_REF = None

_PALETTE = [
    ("#4F46E5", "#EEF2FF", "#312E81"),  # Indigo
    ("#0D9488", "#F0FDFA", "#134E4A"),  # Teal
    ("#2563EB", "#EFF6FF", "#1E3A8A"),  # Blue
    ("#D97706", "#FFFBEB", "#78350F"),  # Amber
    ("#7C3AED", "#F5F3FF", "#4C1D95"),  # Violet
    ("#059669", "#ECFDF5", "#064E3B"),  # Emerald
]


def _trunc(text: str, max_len: int) -> str:
    clean = " ".join((text or "").split()).strip()
    if len(clean) <= max_len:
        return clean
    return clean[: max(0, max_len - 1)].rstrip() + "…"


def _ensure_qt_font_ready() -> bool:
    """Checks or initializes offscreen QApplication safely for headless PNG rendering."""
    global _QT_APP_REF
    try:
        from PySide6.QtGui import QGuiApplication

        if QGuiApplication.instance() is not None:
            return True
        if threading.current_thread() is not threading.main_thread():
            return False
        os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
        try:
            from PySide6.QtWidgets import QApplication

            _QT_APP_REF = QApplication(["echonote-diagram", "-platform", "offscreen"])
        except Exception:
            _QT_APP_REF = QGuiApplication(["echonote-diagram", "-platform", "offscreen"])
        return QGuiApplication.instance() is not None
    except Exception:
        return False


def _detect_visual_kind(te: TopicExplanation) -> str:
    hay = f"{te.topic} {te.simple_meaning} {te.real_example}".lower()
    if any(
        k in hay
        for k in (
            "group by",
            "power query",
            "pivot",
            "sql",
            "table",
            "join",
            "vlookup",
            "xlookup",
            "aggregate",
            "dataframe",
            "pandas",
            "excel",
            "column",
            "rows",
            "dataset",
        )
    ):
        return "table_transform"
    if any(k in hay for k in (" vs ", "versus", "compare", "comparison", "difference between", "tradeoff")):
        return "comparison"
    return "process"


def _sample_table_data(te: TopicExplanation) -> tuple[str, list[list[str]], str, list[list[str]]]:
    hay = f"{te.topic} {te.simple_meaning} {te.real_example}".lower()
    if "join" in hay or "lookup" in hay:
        return (
            "Table A + Table B",
            [
                ["ID", "Name", "DeptID"],
                ["101", "Asha", "D1 -> Eng"],
                ["102", "Ravi", "D2 -> Sales"],
                ["103", "Meera", "D1 -> Eng"],
            ],
            "Match on Key ID",
            [
                ["ID", "Name", "Department"],
                ["101", "Asha", "Eng"],
                ["102", "Ravi", "Sales"],
                ["103", "Meera", "Eng"],
            ],
        )
    if "pivot" in hay:
        return (
            "Long Raw Table",
            [
                ["Month", "Region", "Sales"],
                ["Jan", "North", "200"],
                ["Jan", "South", "150"],
                ["Feb", "North", "240"],
            ],
            "Pivot Region Columns",
            [
                ["Month", "North", "South"],
                ["Jan", "200", "150"],
                ["Feb", "240", "0"],
            ],
        )
    # Default Group By / Aggregation visual (Power Query Group By, SQL GROUP BY, etc.)
    return (
        "Input Table (Raw Rows)",
        [
            ["Category", "Item", "Sales"],
            ["Fruit", "Apple", "10"],
            ["Fruit", "Banana", "20"],
            ["Veg", "Carrot", "15"],
        ],
        "Group By Category (Sum)",
        [
            ["Category", "Total Sales"],
            ["Fruit", "30  (10+20)"],
            ["Veg", "15"],
        ],
    )


def _render_topic_png(out_path: Path, te: TopicExplanation, idx: int) -> bool:
    if not _ensure_qt_font_ready():
        return False
    try:
        from PySide6.QtCore import QRectF, Qt
        from PySide6.QtGui import QColor, QFont, QImage, QLinearGradient, QPainter, QPen

        w, h = 1200, 680
        img = QImage(w, h, QImage.Format.Format_ARGB32)
        img.fill(QColor("#F8FAFC"))

        p = QPainter(img)
        p.setRenderHint(QPainter.RenderHint.Antialiasing, True)
        p.setRenderHint(QPainter.RenderHint.TextAntialiasing, True)

        accent, tint_hex, dark_hex = _PALETTE[idx % len(_PALETTE)]

        # Clean textbook header bar
        grad = QLinearGradient(0, 0, w, 92)
        grad.setColorAt(0.0, QColor(dark_hex))
        grad.setColorAt(1.0, QColor(accent))
        p.fillRect(0, 0, w, 92, grad)

        kind = _detect_visual_kind(te)
        tag = (
            "DATA TRANSFORMATION DIAGRAM"
            if kind == "table_transform"
            else "CONCEPT COMPARISON DIAGRAM"
            if kind == "comparison"
            else "VISUAL CONCEPT & STEP FLOW"
        )
        p.setPen(QColor("#CBD5E1"))
        p.setFont(QFont("Segoe UI", 10, QFont.Weight.Bold))
        p.drawText(36, 30, tag)

        p.setPen(QColor("#FFFFFF"))
        p.setFont(QFont("Segoe UI", 21, QFont.Weight.Bold))
        p.drawText(36, 70, _trunc(te.topic, 58))

        # Simple Meaning Summary Pill
        p.setPen(QPen(QColor(accent), 1.5))
        p.setBrush(QColor(tint_hex))
        p.drawRoundedRect(QRectF(36, 112, w - 72, 76), 10, 10)
        p.setPen(QColor(dark_hex))
        p.setFont(QFont("Segoe UI", 11, QFont.Weight.Bold))
        p.drawText(52, 136, "Simple Intuition:")
        p.setPen(QColor("#1E293B"))
        p.setFont(QFont("Segoe UI", 11))
        p.drawText(
            QRectF(52, 142, w - 104, 42),
            Qt.TextFlag.TextWordWrap,
            _trunc(te.simple_meaning, 175),
        )

        if kind == "table_transform":
            in_title, in_rows, op_label, out_rows = _sample_table_data(te)

            def draw_table(tx: float, ty: float, tw: float, rows: list[list[str]], title_txt: str, hdr_hex: str) -> None:
                p.setPen(QColor(hdr_hex))
                p.setFont(QFont("Segoe UI", 12, QFont.Weight.Bold))
                p.drawText(QRectF(tx, ty - 30, tw, 26), Qt.AlignmentFlag.AlignLeft, title_txt)
                row_h = 44
                cols = len(rows[0])
                cw = tw / cols
                for r_i, row in enumerate(rows):
                    ry = ty + r_i * row_h
                    for c_i, cell in enumerate(row):
                        rx = tx + c_i * cw
                        p.setPen(QPen(QColor("#94A3B8"), 1.2))
                        p.setBrush(
                            QColor(hdr_hex)
                            if r_i == 0
                            else QColor("#EEF2FF" if r_i % 2 == 1 else "#FFFFFF")
                        )
                        p.drawRect(QRectF(rx, ry, cw, row_h))
                        p.setPen(QColor("#FFFFFF" if r_i == 0 else "#0F172A"))
                        p.setFont(QFont("Segoe UI", 10, QFont.Weight.Bold if r_i == 0 else QFont.Weight.Normal))
                        p.drawText(QRectF(rx + 8, ry, cw - 16, row_h), Qt.AlignmentFlag.AlignVCenter, _trunc(cell, 18))

            draw_table(44, 250, 390, in_rows, in_title, "#334155")
            draw_table(w - 434, 250, 390, out_rows, "Result Output Table", accent)

            # Operation Badge & Arrow in the Middle
            mid_rect = QRectF(458, 286, w - 916, 78)
            p.setPen(QPen(QColor(dark_hex), 2.0))
            p.setBrush(QColor(dark_hex))
            p.drawRoundedRect(mid_rect, 12, 12)
            p.setPen(QColor("#FFFFFF"))
            p.setFont(QFont("Segoe UI", 11, QFont.Weight.Bold))
            p.drawText(mid_rect, Qt.AlignmentFlag.AlignCenter | Qt.TextFlag.TextWordWrap, _trunc(op_label, 34))

            # Arrows into & out of middle badge
            arr_pen = QPen(QColor(accent), 3.0)
            p.setPen(arr_pen)
            p.drawLine(436, 325, 456, 325)
            p.drawLine(w - 456, 325, w - 436, 325)
            p.drawLine(w - 444, 318, w - 435, 325)
            p.drawLine(w - 444, 332, w - 435, 325)

        elif kind == "comparison":
            parts = re.split(r"\s+(?:vs\.?|versus|and)\s+", te.topic, maxsplit=1, flags=re.IGNORECASE)
            left_lbl = parts[0].strip() if parts else "Approach A"
            right_lbl = parts[1].strip() if len(parts) > 1 else "Approach B"
            steps = te.workflow_steps or [te.how_speaker_explained, te.real_example]
            for c_idx, (lbl, bx, c_hex) in enumerate([(left_lbl, 44, "#2563EB"), (right_lbl, w // 2 + 16, "#0D9488")]):
                cw = w // 2 - 60
                box = QRectF(bx, 214, cw, 280)
                p.setPen(QPen(QColor(c_hex), 2.0))
                p.setBrush(QColor("#FFFFFF"))
                p.drawRoundedRect(box, 12, 12)
                p.fillRect(QRectF(bx, 214, cw, 44), QColor(c_hex))
                p.setPen(QColor("#FFFFFF"))
                p.setFont(QFont("Segoe UI", 13, QFont.Weight.Bold))
                p.drawText(QRectF(bx + 14, 214, cw - 28, 44), Qt.AlignmentFlag.AlignVCenter, _trunc(lbl, 34))
                p.setPen(QColor("#1E293B"))
                p.setFont(QFont("Segoe UI", 11))
                body_txt = steps[c_idx] if c_idx < len(steps) else te.simple_meaning
                p.drawText(QRectF(bx + 16, 272, cw - 32, 200), Qt.TextFlag.TextWordWrap, _trunc(body_txt, 220))
        else:
            steps = list(te.workflow_steps[:4])
            if not steps:
                steps = [te.simple_meaning, te.how_speaker_explained or "Apply the rule cleanly", te.real_example or "Verify output"]
            n_steps = len(steps)
            margin_x = 42
            gap = 34
            box_w = (w - 2 * margin_x - (n_steps - 1) * gap) / n_steps
            box_h = 260
            top_y = 224
            for s_idx, step_txt in enumerate(steps):
                sx = margin_x + s_idx * (box_w + gap)
                sc_hex, _, sd_hex = _PALETTE[(idx + s_idx) % len(_PALETTE)]
                card = QRectF(sx, top_y, box_w, box_h)
                p.setPen(QPen(QColor(sc_hex), 2.0))
                p.setBrush(QColor("#FFFFFF"))
                p.drawRoundedRect(card, 12, 12)
                p.fillRect(QRectF(sx, top_y, box_w, 38), QColor(sd_hex))
                p.setPen(QColor("#FFFFFF"))
                p.setFont(QFont("Segoe UI", 11, QFont.Weight.Bold))
                p.drawText(QRectF(sx + 12, top_y, box_w - 24, 38), Qt.AlignmentFlag.AlignVCenter, f"Step {s_idx + 1}")
                p.setPen(QColor("#1E293B"))
                p.setFont(QFont("Segoe UI", 10.5))
                p.drawText(
                    QRectF(sx + 14, top_y + 50, box_w - 28, box_h - 62),
                    Qt.TextFlag.TextWordWrap,
                    _trunc(step_txt, 170),
                )
                if s_idx < n_steps - 1:
                    p.setPen(QPen(QColor(accent), 3.0))
                    ax1 = int(sx + box_w + 4)
                    ax2 = int(sx + box_w + gap - 6)
                    ay = int(top_y + box_h * 0.5)
                    p.drawLine(ax1, ay, ax2, ay)
                    p.drawLine(ax2 - 8, ay - 6, ax2, ay)
                    p.drawLine(ax2 - 8, ay + 6, ax2, ay)

        # Concrete Example Panel at bottom
        ex_rect = QRectF(36, 520, w - 72, 124)
        p.setPen(QPen(QColor("#0F766E"), 1.8))
        p.setBrush(QColor("#F0FDFA"))
        p.drawRoundedRect(ex_rect, 10, 10)
        p.setPen(QColor("#0F766E"))
        p.setFont(QFont("Segoe UI", 11, QFont.Weight.Bold))
        p.drawText(52, 546, "Worked Example:")
        p.setPen(QColor("#0F172A"))
        p.setFont(QFont("Segoe UI", 11))
        p.drawText(
            QRectF(52, 554, w - 104, 78),
            Qt.TextFlag.TextWordWrap,
            _trunc(te.real_example or te.how_speaker_explained, 260),
        )

        p.end()
        return img.save(str(out_path), "PNG")
    except Exception:
        return False


def _write_topic_svg(out_path: Path, te: TopicExplanation, idx: int) -> None:
    accent, tint, dark = _PALETTE[idx % len(_PALETTE)]
    steps = list(te.workflow_steps[:4]) or [te.simple_meaning]
    boxes = []
    bw = int((1120 - (len(steps) - 1) * 24) / max(1, len(steps)))
    for s_i, st in enumerate(steps):
        x = 40 + s_i * (bw + 24)
        boxes.append(
            f'<rect x="{x}" y="210" width="{bw}" height="240" rx="12" fill="#FFFFFF" stroke="{accent}" stroke-width="2"/>'
            f'<rect x="{x}" y="210" width="{bw}" height="38" rx="8" fill="{dark}"/>'
            f'<text x="{x + 14}" y="235" fill="#FFFFFF" font-family="Segoe UI, Arial" font-size="14" font-weight="bold">Step {s_i + 1}</text>'
            f'<text x="{x + 14}" y="274" fill="#1E293B" font-family="Segoe UI, Arial" font-size="13">{html.escape(_trunc(st, 60))}</text>'
        )
    svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="680" viewBox="0 0 1200 680">'
        '<rect width="1200" height="680" fill="#F8FAFC"/>'
        f'<rect width="1200" height="92" fill="{dark}"/>'
        f'<text x="36" y="60" fill="#FFFFFF" font-family="Segoe UI, Arial" font-size="26" font-weight="bold">{html.escape(_trunc(te.topic, 54))}</text>'
        f'<rect x="36" y="112" width="1128" height="76" rx="10" fill="{tint}" stroke="{accent}"/>'
        f'<text x="52" y="156" fill="#0F172A" font-family="Segoe UI, Arial" font-size="15">{html.escape(_trunc(te.simple_meaning, 115))}</text>'
        + "".join(boxes)
        + f'<rect x="36" y="500" width="1128" height="120" rx="10" fill="#F0FDFA" stroke="#0F766E"/>'
        f'<text x="52" y="554" fill="#0F172A" font-family="Segoe UI, Arial" font-size="15">Example: {html.escape(_trunc(te.real_example, 110))}</text>'
        "</svg>\n"
    )
    out_path.write_text(svg, encoding="utf-8")


def _try_fetch_educational_image(topic_name: str, out_dir: Path, idx: int) -> Path | None:
    """Safely queries Wikipedia public summary REST API + Wikimedia thumbnail when online."""
    if os.environ.get("PYTEST_CURRENT_TEST"):
        return None
    clean = re.sub(r"[^a-zA-Z0-9\s_-]+", " ", topic_name).strip()
    if not clean:
        return None
    words = clean.split()
    candidates = ["_".join(words[:4])]
    if len(words) > 2:
        candidates.append("_".join(words[:2]))

    for cand in candidates:
        try:
            api_url = f"https://en.wikipedia.org/api/rest_v1/page/summary/{quote(cand)}"
            validate_https_download_url(api_url)
            r = requests.get(
                api_url,
                headers={"User-Agent": "EchoNote/1.0.3 (https://github.com/VENKATESH7569/EchoNote)"},
                timeout=3.5,
                verify=True,
            )
            if not r.ok:
                continue
            data = r.json()
            thumb = (data.get("thumbnail") or {}).get("source") or ""
            if not thumb:
                continue
            low = thumb.lower()
            if not (low.endswith(".png") or low.endswith(".jpg") or low.endswith(".jpeg")):
                continue
            validate_https_download_url(thumb)
            img_r = requests.get(thumb, timeout=4.0, verify=True)
            if not img_r.ok or len(img_r.content) < 1024 or len(img_r.content) > 2_500_000:
                continue
            raw = img_r.content
            ext = ""
            if raw.startswith(b"\x89PNG\r\n\x1a\n"):
                ext = "png"
            elif raw.startswith(b"\xff\xd8\xff"):
                ext = "jpg"
            if not ext:
                continue
            dest = out_dir / f"topic_{idx}_ref.{ext}"
            dest.write_bytes(raw)
            return dest
        except Exception:
            continue
    return None


def generate_topic_visuals(
    target_dir: Path,
    title: str,
    topics: list[TopicExplanation],
    *,
    fetch_web_images: bool = True,
) -> list[tuple[Path, str, str]]:
    """Generates bespoke educational diagram PNG (+ optional Wikimedia diagram) per topic.

    Returns list of (absolute_image_path, relative_markdown_path, caption).
    """
    diag_dir = target_dir / "diagrams"
    diag_dir.mkdir(parents=True, exist_ok=True)

    items = topics[:8]
    if not items:
        items = [
            TopicExplanation(
                topic=title or "Core Concept",
                timestamp_range="00:00",
                simple_meaning="Clear breakdown of the main idea and how it works in practice.",
                how_speaker_explained="Follows each step sequentially from input to result.",
                real_example="Concrete example applying the core principle.",
                workflow_steps=["Understand input", "Apply core rule", "Check final result"],
            )
        ]

    results: list[tuple[Path, str, str]] = []
    for idx, te in enumerate(items, 1):
        png_path = diag_dir / f"topic_{idx}.png"
        svg_path = diag_dir / f"topic_{idx}.svg"
        _write_topic_svg(svg_path, te, idx - 1)
        ok_png = _render_topic_png(png_path, te, idx - 1)
        primary_path = png_path if ok_png else svg_path
        primary_rel = f"diagrams/{primary_path.name}"
        caption = f"Visual Diagram — {te.topic}"

        if fetch_web_images:
            web_img = _try_fetch_educational_image(te.topic, diag_dir, idx)
            if web_img is not None:
                # Prefer generated PNG in Markdown + keep ref image embedded alongside inside DOCX if PNG rendered
                results.append((primary_path, primary_rel, caption))
                continue

        results.append((primary_path, primary_rel, caption))
    return results


def generate_class_diagrams(
    target_dir: Path,
    title: str,
    topics: list[TopicExplanation],
    speakers: dict[str, SpeakerProfile],
    segments: list[TranscriptSegment],
    is_video: bool = False,
) -> tuple[str, str]:
    """Compatibility wrapper returning first two topic visual relative paths."""
    visuals = generate_topic_visuals(target_dir, title, topics, fetch_web_images=False)
    first_rel = visuals[0][1] if visuals else "diagrams/topic_1.png"
    second_rel = visuals[1][1] if len(visuals) > 1 else first_rel
    return first_rel, second_rel
