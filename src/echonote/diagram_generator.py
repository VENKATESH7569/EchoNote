from __future__ import annotations

import html
import os
import re
import threading
from pathlib import Path
from typing import Callable
from urllib.parse import quote

import requests

from .models import (
    BeforeAfterTable,
    DiagramEdge,
    DiagramNode,
    DiagramSpec,
    SpeakerProfile,
    TopicExplanation,
    TranscriptSegment,
)
from .security import validate_https_download_url

_QT_APP_REF = None
_RESOLVED_FONT_FAMILY = ""
_FONTS_REGISTERED = False
_FONT_LOCK = threading.Lock()

_PREFERRED_FONT_PATHS = [
    # Windows system fonts
    r"C:\Windows\Fonts\segoeui.ttf",
    r"C:\Windows\Fonts\segoeuib.ttf",
    r"C:\Windows\Fonts\arial.ttf",
    r"C:\Windows\Fonts\arialbd.ttf",
    r"C:\Windows\Fonts\calibri.ttf",
    r"C:\Windows\Fonts\calibrib.ttf",
    # Linux (Ubuntu/Debian/Fedora CI) fonts
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
    "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
    "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",
    # macOS fonts
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    "/System/Library/Fonts/Helvetica.ttc",
    "/Library/Fonts/Arial.ttf",
]

_PALETTE = [
    ("#4F46E5", "#EEF2FF", "#312E81"),  # Indigo
    ("#0D9488", "#F0FDFA", "#134E4A"),  # Teal
    ("#2563EB", "#EFF6FF", "#1E3A8A"),  # Blue
    ("#D97706", "#FFFBEB", "#78350F"),  # Amber
    ("#7C3AED", "#F5F3FF", "#4C1D95"),  # Violet
    ("#059669", "#ECFDF5", "#064E3B"),  # Emerald
]

_ROLE_COLORS = {
    "input": ("#334155", "#F1F5F9"),
    "primary": ("#4F46E5", "#EEF2FF"),
    "step": ("#2563EB", "#EFF6FF"),
    "decision": ("#D97706", "#FFFBEB"),
    "warning": ("#DC2626", "#FEF2F2"),
    "output": ("#059669", "#ECFDF5"),
    "accent": ("#0D9488", "#F0FDFA"),
}


def _trunc(text: str, max_len: int) -> str:
    clean = " ".join((text or "").split()).strip()
    if len(clean) <= max_len:
        return clean
    return clean[: max(0, max_len - 1)].rstrip() + "…"


def _register_qt_fonts() -> str:
    """Ensures QFontDatabase has real scalable TrueType fonts even under QT_QPA_PLATFORM=offscreen."""
    global _RESOLVED_FONT_FAMILY, _FONTS_REGISTERED
    if _FONTS_REGISTERED and _RESOLVED_FONT_FAMILY:
        return _RESOLVED_FONT_FAMILY
    with _FONT_LOCK:
        if _FONTS_REGISTERED and _RESOLVED_FONT_FAMILY:
            return _RESOLVED_FONT_FAMILY
        try:
            from PySide6.QtGui import QFontDatabase

            families = list(QFontDatabase.families())
            preferred = ("Segoe UI", "DejaVu Sans", "Liberation Sans", "Arial", "Noto Sans", "Helvetica", "Calibri")
            for pref in preferred:
                for fam in families:
                    if fam.lower() == pref.lower():
                        _RESOLVED_FONT_FAMILY = fam
                        _FONTS_REGISTERED = True
                        return _RESOLVED_FONT_FAMILY

            # Explicitly register system TTF/TTC fonts (essential for Windows/Linux offscreen Qt)
            loaded_families: list[str] = []
            for fpath in _PREFERRED_FONT_PATHS:
                p = Path(fpath)
                if p.exists():
                    fid = QFontDatabase.addApplicationFont(str(p))
                    if fid >= 0:
                        loaded_families.extend(QFontDatabase.applicationFontFamilies(fid))

            # Generic scan of font directories if none of the standard names matched
            if not loaded_families and not families:
                for root_dir in (
                    Path(r"C:\Windows\Fonts"),
                    Path("/usr/share/fonts/truetype"),
                    Path("/System/Library/Fonts"),
                ):
                    if root_dir.exists():
                        for ttf in sorted(root_dir.rglob("*.ttf"))[:10]:
                            fid = QFontDatabase.addApplicationFont(str(ttf))
                            if fid >= 0:
                                loaded_families.extend(QFontDatabase.applicationFontFamilies(fid))
                                if loaded_families:
                                    break
                    if loaded_families:
                        break

            all_fams = loaded_families or list(QFontDatabase.families())
            for pref in preferred:
                for fam in all_fams:
                    if fam.lower() == pref.lower():
                        _RESOLVED_FONT_FAMILY = fam
                        _FONTS_REGISTERED = True
                        return _RESOLVED_FONT_FAMILY
            if all_fams:
                _RESOLVED_FONT_FAMILY = all_fams[0]
                _FONTS_REGISTERED = True
                return _RESOLVED_FONT_FAMILY
        except Exception:
            pass
        return _RESOLVED_FONT_FAMILY or "Arial"


def _qt_font(pixel_size: int, bold: bool = False):
    from PySide6.QtGui import QFont

    fam = _register_qt_fonts()
    f = QFont(fam)
    f.setPixelSize(pixel_size)
    if bold:
        f.setWeight(QFont.Weight.Bold)
    return f


def _ensure_qt_font_ready() -> bool:
    """Checks or initializes offscreen QApplication and ensures TTF fonts are loaded."""
    global _QT_APP_REF
    try:
        from PySide6.QtGui import QGuiApplication

        if QGuiApplication.instance() is not None:
            _register_qt_fonts()
            return True
        if threading.current_thread() is not threading.main_thread():
            return False
        os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
        try:
            from PySide6.QtWidgets import QApplication

            _QT_APP_REF = QApplication(["echonote-diagram", "-platform", "offscreen"])
        except Exception:
            _QT_APP_REF = QGuiApplication(["echonote-diagram", "-platform", "offscreen"])
        if QGuiApplication.instance() is not None:
            _register_qt_fonts()
            return True
        return False
    except Exception:
        return False


def validate_png_file(path: Path) -> bool:
    """Validates PNG header, minimum byte size, dimensions, and visual non-uniformity."""
    try:
        if not path.exists() or path.stat().st_size < 2500:
            return False
        raw = path.read_bytes()
        if not raw.startswith(b"\x89PNG\r\n\x1a\n"):
            return False
        if not _ensure_qt_font_ready():
            return len(raw) >= 3500
        from PySide6.QtGui import QImage

        img = QImage(str(path))
        if img.isNull() or img.width() < 400 or img.height() < 200:
            return False
        # Downsampling integrates thin strokes and glyphs that a sparse point
        # grid can miss, especially in lightly colored decision trees.
        from PySide6.QtCore import Qt
        preview = img.scaled(64, 48, Qt.AspectRatioMode.IgnoreAspectRatio,
                             Qt.TransformationMode.SmoothTransformation)
        return len({preview.pixel(x, y) for y in range(48) for x in range(64)}) >= 4
    except Exception:
        return False


def _draw_arrow(p, x1: float, y1: float, x2: float, y2: float, color_hex: str) -> None:
    from PySide6.QtGui import QColor, QPen
    import math

    p.setPen(QPen(QColor(color_hex), 2.8))
    p.drawLine(int(x1), int(y1), int(x2), int(y2))
    ang = math.atan2(y2 - y1, x2 - x1)
    head = 10.0
    p.drawLine(int(x2), int(y2), int(x2 - head * math.cos(ang - 0.45)), int(y2 - head * math.sin(ang - 0.45)))
    p.drawLine(int(x2), int(y2), int(x2 - head * math.cos(ang + 0.45)), int(y2 - head * math.sin(ang + 0.45)))


def _resolve_spec(te: TopicExplanation) -> DiagramSpec:
    if te.diagram_spec is not None and te.diagram_spec.diagram_type:
        spec = te.diagram_spec
        if spec.diagram_type in ("pipeline", "flowchart", "sequence", "data_flow") and any(e.label for e in spec.edges):
            from dataclasses import replace
            return replace(spec, diagram_type="process")
        if spec.before_after is None and te.before_after_table is not None:
            spec.before_after = te.before_after_table
        return spec

    # Fallback auto-synthesis if called with legacy TopicExplanation
    if te.before_after_table is not None:
        return DiagramSpec(
            diagram_type="before_after",
            title=_trunc(te.topic, 54),
            caption=f"Transformation overview for {te.topic}",
            before_after=te.before_after_table,
        )
    steps = te.workflow_steps[:4] or [te.simple_meaning, te.how_speaker_explained or "Apply core mechanism", te.real_example or "Verify outcome"]
    nodes = [
        DiagramNode(
            id=f"n{i}",
            label=_trunc(s.split(":", 1)[0] if ":" in s else f"Step {i + 1}", 22),
            sublabel=_trunc(s.split(":", 1)[1] if ":" in s else s, 76),
            role="input" if i == 0 else ("output" if i == len(steps) - 1 else "step"),
        )
        for i, s in enumerate(steps)
    ]
    edges = [DiagramEdge(src=f"n{i}", dst=f"n{i + 1}") for i in range(len(nodes) - 1)]
    return DiagramSpec(
        diagram_type="pipeline",
        title=_trunc(te.topic, 54),
        caption=f"Concept flow for {te.topic}",
        nodes=nodes,
        edges=edges,
    )


def _render_spec_png(out_path: Path, te: TopicExplanation, spec: DiagramSpec, idx: int) -> bool:
    if not _ensure_qt_font_ready():
        return False
    try:
        from PySide6.QtCore import QRectF, Qt
        from PySide6.QtGui import QColor, QImage, QLinearGradient, QPainter, QPen

        w, h = 1200, 680
        img = QImage(w, h, QImage.Format.Format_ARGB32)
        img.fill(QColor("#F8FAFC"))

        p = QPainter(img)
        p.setRenderHint(QPainter.RenderHint.Antialiasing, True)
        p.setRenderHint(QPainter.RenderHint.TextAntialiasing, True)

        accent, tint_hex, dark_hex = _PALETTE[idx % len(_PALETTE)]
        dtype = (spec.diagram_type or "pipeline").lower()

        # Header banner
        grad = QLinearGradient(0, 0, w, 90)
        grad.setColorAt(0.0, QColor(dark_hex))
        grad.setColorAt(1.0, QColor(accent))
        p.fillRect(0, 0, w, 90, grad)

        badge_map = {
            "before_after": "BEFORE vs AFTER TRANSFORMATION",
            "decision_tree": "DECISION LOGIC & BRANCHING",
            "architecture": "SYSTEM ARCHITECTURE & DATA FLOW",
            "data_flow": "DATA FLOW DIAGRAM",
            "comparison": "CONCEPT COMPARISON",
            "hierarchy": "HIERARCHICAL STRUCTURE",
            "sequence": "SEQUENCE & INTERACTION FLOW",
            "chart": "QUANTITATIVE METRICS CHART",
            "ipo": "INPUT -> PROCESS -> OUTPUT",
        }
        p.setPen(QColor("#CBD5E1"))
        p.setFont(_qt_font(13, bold=True))
        p.drawText(QRectF(36, 12, w - 72, 22), Qt.AlignmentFlag.AlignVCenter, badge_map.get(dtype, "CONCEPT PROCESS FLOW"))

        p.setPen(QColor("#FFFFFF"))
        p.setFont(_qt_font(26, bold=True))
        p.drawText(QRectF(36, 36, w - 72, 46), Qt.AlignmentFlag.AlignVCenter, _trunc(spec.title or te.topic, 58))

        # Concise Intuition Strip
        p.setPen(QPen(QColor(accent), 1.4))
        p.setBrush(QColor(tint_hex))
        p.drawRoundedRect(QRectF(36, 106, w - 72, 72), 10, 10)
        p.setPen(QColor(dark_hex))
        p.setFont(_qt_font(14, bold=True))
        p.drawText(QRectF(52, 112, 240, 22), Qt.AlignmentFlag.AlignVCenter, "Core Concept:")
        p.setPen(QColor("#1E293B"))
        p.setFont(_qt_font(14, bold=False))
        p.drawText(QRectF(52, 134, w - 104, 40), Qt.TextFlag.TextWordWrap, _trunc(te.simple_meaning, 170))

        # Body rendering region: y = 196 .. 505
        if dtype == "before_after" and spec.before_after is not None:
            ba: BeforeAfterTable = spec.before_after
            in_rows = [ba.before_headers, *ba.before_rows] if ba.before_headers else ba.before_rows
            out_rows = [ba.after_headers, *ba.after_rows] if ba.after_headers else ba.after_rows

            def draw_table(tx: float, ty: float, tw: float, rows: list[list[str]], title_txt: str, hdr_hex: str) -> None:
                p.setPen(QColor(hdr_hex))
                p.setFont(_qt_font(15, bold=True))
                p.drawText(QRectF(tx, ty - 28, tw, 24), Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignVCenter, _trunc(title_txt, 34))
                if not rows:
                    return
                row_h = min(46.0, 220.0 / max(1, len(rows)))
                cols = max(1, len(rows[0]))
                cw = tw / cols
                for r_i, row in enumerate(rows[:6]):
                    ry = ty + r_i * row_h
                    for c_i in range(cols):
                        cell = row[c_i] if c_i < len(row) else ""
                        rx = tx + c_i * cw
                        p.setPen(QPen(QColor("#94A3B8"), 1.2))
                        p.setBrush(
                            QColor(hdr_hex) if r_i == 0 else QColor("#EEF2FF" if r_i % 2 == 1 else "#FFFFFF")
                        )
                        p.drawRect(QRectF(rx, ry, cw, row_h))
                        p.setPen(QColor("#FFFFFF" if r_i == 0 else "#0F172A"))
                        p.setFont(_qt_font(13, bold=(r_i == 0)))
                        p.drawText(QRectF(rx + 8, ry, cw - 16, row_h), Qt.AlignmentFlag.AlignVCenter, _trunc(cell, 18))

            draw_table(42, 244, 395, in_rows, ba.before_title, "#334155")
            draw_table(w - 437, 244, 395, out_rows, ba.after_title, accent)
            mid = QRectF(458, 282, w - 916, 84)
            p.setPen(QPen(QColor(dark_hex), 2.0))
            p.setBrush(QColor(dark_hex))
            p.drawRoundedRect(mid, 12, 12)
            p.setPen(QColor("#FFFFFF"))
            p.setFont(_qt_font(14, bold=True))
            p.drawText(mid, Qt.AlignmentFlag.AlignCenter | Qt.TextFlag.TextWordWrap, _trunc(ba.operation_label, 38))
            _draw_arrow(p, 438, 324, 456, 324, accent)
            _draw_arrow(p, w - 456, 324, w - 438, 324, accent)

        elif dtype == "decision_tree" and len(spec.nodes) >= 3:
            # 3-column tree layout: Root -> Condition -> Yes (top right) / No (bottom right)
            def draw_card(x: float, y: float, bw: float, bh: float, node: DiagramNode) -> None:
                c_border, c_bg = _ROLE_COLORS.get(node.role, (accent, "#FFFFFF"))
                p.setPen(QPen(QColor(c_border), 2.0))
                p.setBrush(QColor("#FFFFFF"))
                p.drawRoundedRect(QRectF(x, y, bw, bh), 12, 12)
                p.fillRect(QRectF(x, y, bw, 34), QColor(c_border))
                p.setPen(QColor("#FFFFFF"))
                p.setFont(_qt_font(14, bold=True))
                p.drawText(QRectF(x + 10, y, bw - 20, 34), Qt.AlignmentFlag.AlignVCenter, _trunc(node.label, 24))
                p.setPen(QColor("#1E293B"))
                p.setFont(_qt_font(13, bold=False))
                p.drawText(QRectF(x + 12, y + 40, bw - 24, bh - 48), Qt.TextFlag.TextWordWrap, _trunc(node.sublabel or node.label, 110))

            n0 = spec.nodes[0]
            n1 = spec.nodes[1]
            n2 = spec.nodes[2]
            n3 = spec.nodes[3] if len(spec.nodes) > 3 else None

            draw_card(44, 284, 260, 128, n0)
            draw_card(380, 284, 290, 128, n1)
            _draw_arrow(p, 306, 348, 378, 348, accent)

            draw_card(770, 204, 386, 128, n2)
            _draw_arrow(p, 672, 320, 768, 268, "#059669")
            p.setPen(QColor("#059669"))
            p.setFont(_qt_font(12, bold=True))
            p.drawText(QRectF(676, 260, 92, 22), Qt.AlignmentFlag.AlignVCenter, "Yes / Pass")

            if n3 is not None:
                draw_card(770, 368, 386, 128, n3)
                _draw_arrow(p, 672, 376, 768, 432, "#DC2626")
                p.setPen(QColor("#DC2626"))
                p.drawText(QRectF(676, 414, 92, 22), Qt.AlignmentFlag.AlignVCenter, "Else / Fix")

        elif dtype == "chart" and spec.bars:
            bars = spec.bars[:5]
            max_v = max((abs(b.value) for b in bars), default=1.0) or 1.0
            row_h = min(52, int(280 / max(1, len(bars))))
            start_y = 224
            bar_left = 290
            bar_max_w = w - bar_left - 180
            for bi, b in enumerate(bars):
                by = start_y + bi * (row_h + 10)
                c_hex, _, _ = _PALETTE[(idx + bi) % len(_PALETTE)]
                p.setPen(QColor("#0F172A"))
                p.setFont(_qt_font(14, bold=True))
                p.drawText(QRectF(44, by, 234, row_h), Qt.AlignmentFlag.AlignVCenter | Qt.AlignmentFlag.AlignRight, _trunc(b.label, 24))
                bw = max(28, int(bar_max_w * (abs(b.value) / max_v)))
                p.setPen(Qt.PenStyle.NoPen)
                p.setBrush(QColor(c_hex))
                p.drawRoundedRect(QRectF(bar_left, by + 6, bw, row_h - 12), 8, 8)
                p.setPen(QColor("#1E293B"))
                p.setFont(_qt_font(14, bold=True))
                val_s = f"{int(b.value)}" if b.value.is_integer() else f"{b.value:.1f}"
                p.drawText(QRectF(bar_left + bw + 12, by, 140, row_h), Qt.AlignmentFlag.AlignVCenter, f"{val_s} {b.unit}".strip())

        elif dtype == "comparison" and len(spec.nodes) >= 2:
            for c_idx in range(2):
                node = spec.nodes[c_idx]
                bx = 44 if c_idx == 0 else w // 2 + 16
                cw = w // 2 - 60
                c_hex = "#2563EB" if c_idx == 0 else "#0D9488"
                p.setPen(QPen(QColor(c_hex), 2.0))
                p.setBrush(QColor("#FFFFFF"))
                p.drawRoundedRect(QRectF(bx, 206, cw, 286), 12, 12)
                p.fillRect(QRectF(bx, 206, cw, 44), QColor(c_hex))
                p.setPen(QColor("#FFFFFF"))
                p.setFont(_qt_font(16, bold=True))
                p.drawText(QRectF(bx + 14, 206, cw - 28, 44), Qt.AlignmentFlag.AlignVCenter, _trunc(node.label, 32))
                p.setPen(QColor("#1E293B"))
                p.setFont(_qt_font(14, bold=False))
                p.drawText(QRectF(bx + 16, 264, cw - 32, 212), Qt.TextFlag.TextWordWrap, _trunc(node.sublabel, 220))

        elif dtype == "hierarchy" and len(spec.nodes) >= 2:
            root = spec.nodes[0]
            children = spec.nodes[1:5]
            rx = w // 2 - 210
            p.setPen(QPen(QColor(dark_hex), 2.0))
            p.setBrush(QColor(dark_hex))
            p.drawRoundedRect(QRectF(rx, 202, 420, 74), 12, 12)
            p.setPen(QColor("#FFFFFF"))
            p.setFont(_qt_font(16, bold=True))
            p.drawText(QRectF(rx + 12, 202, 396, 74), Qt.AlignmentFlag.AlignCenter, _trunc(root.label, 34))

            n_c = len(children)
            gap = 28
            cw = (w - 84 - (n_c - 1) * gap) / n_c
            p.setPen(QPen(QColor(accent), 2.2))
            p.drawLine(w // 2, 276, w // 2, 306)
            first_cx = 42 + cw / 2
            last_cx = w - 42 - cw / 2
            if n_c > 1:
                p.drawLine(int(first_cx), 306, int(last_cx), 306)
            for ci, ch in enumerate(children):
                cx = 42 + ci * (cw + gap)
                p.setPen(QPen(QColor(accent), 2.2))
                p.drawLine(int(cx + cw / 2), 306, int(cx + cw / 2), 330)
                c_hex, _, d_hex = _PALETTE[(idx + ci) % len(_PALETTE)]
                p.setPen(QPen(QColor(c_hex), 1.8))
                p.setBrush(QColor("#FFFFFF"))
                p.drawRoundedRect(QRectF(cx, 330, cw, 165), 10, 10)
                p.fillRect(QRectF(cx, 330, cw, 34), QColor(d_hex))
                p.setPen(QColor("#FFFFFF"))
                p.setFont(_qt_font(14, bold=True))
                p.drawText(QRectF(cx + 10, 330, cw - 20, 34), Qt.AlignmentFlag.AlignVCenter, _trunc(ch.label, 24))
                p.setPen(QColor("#1E293B"))
                p.setFont(_qt_font(13, bold=False))
                p.drawText(QRectF(cx + 10, 372, cw - 20, 114), Qt.TextFlag.TextWordWrap, _trunc(ch.sublabel, 120))

        else:
            # Pipeline / Architecture / Data Flow / IPO / Sequence horizontal cards with labeled connectors
            nodes = spec.nodes[:4]
            if not nodes:
                nodes = [
                    DiagramNode(id="i", label="Input", sublabel="Prepare initial state", role="input"),
                    DiagramNode(id="p", label="Core Mechanism", sublabel=_trunc(te.how_speaker_explained or te.simple_meaning, 90), role="primary"),
                    DiagramNode(id="o", label="Verified Output", sublabel=_trunc(te.expected_result or te.key_takeaway or "Reliable result", 90), role="output"),
                ]
            n_nodes = len(nodes)
            margin_x = 42
            gap = 42
            box_w = (w - 2 * margin_x - (n_nodes - 1) * gap) / n_nodes
            box_h = 265
            top_y = 216
            for n_i, node in enumerate(nodes):
                sx = margin_x + n_i * (box_w + gap)
                hdr_hex, _bg = _ROLE_COLORS.get(node.role, (accent, tint_hex))
                p.setPen(QPen(QColor(hdr_hex), 2.0))
                p.setBrush(QColor("#FFFFFF"))
                p.drawRoundedRect(QRectF(sx, top_y, box_w, box_h), 12, 12)
                p.fillRect(QRectF(sx, top_y, box_w, 40), QColor(hdr_hex))
                p.setPen(QColor("#FFFFFF"))
                p.setFont(_qt_font(14, bold=True))
                p.drawText(QRectF(sx + 10, top_y, box_w - 20, 40), Qt.AlignmentFlag.AlignVCenter, _trunc(node.label, 24))
                p.setPen(QColor("#1E293B"))
                p.setFont(_qt_font(14, bold=False))
                p.drawText(
                    QRectF(sx + 14, top_y + 52, box_w - 28, box_h - 64),
                    Qt.TextFlag.TextWordWrap,
                    _trunc(node.sublabel or node.label, 170),
                )
                if n_i < n_nodes - 1:
                    _draw_arrow(p, sx + box_w + 4, top_y + box_h * 0.5, sx + box_w + gap - 6, top_y + box_h * 0.5, accent)

        # Concrete Worked Example / Caption Footer
        ex_rect = QRectF(36, 520, w - 72, 126)
        p.setPen(QPen(QColor("#0F766E"), 1.8))
        p.setBrush(QColor("#F0FDFA"))
        p.drawRoundedRect(ex_rect, 10, 10)
        p.setPen(QColor("#0F766E"))
        p.setFont(_qt_font(14, bold=True))
        p.drawText(QRectF(52, 526, 300, 24), Qt.AlignmentFlag.AlignVCenter, "Worked Example & Outcome:")
        p.setPen(QColor("#0F172A"))
        p.setFont(_qt_font(14, bold=False))
        footer_txt = te.real_example or te.expected_result or spec.caption or te.how_speaker_explained
        p.drawText(QRectF(52, 554, w - 104, 82), Qt.TextFlag.TextWordWrap, _trunc(footer_txt, 260))

        p.end()
        return img.save(str(out_path), "PNG")
    except Exception:
        return False


def _render_topic_png_with_retry(out_path: Path, te: TopicExplanation, idx: int) -> bool:
    """Renders chosen DiagramSpec and validates PNG; retries once with clean 3-node IPO fallback if needed."""
    spec = _resolve_spec(te)
    if spec.diagram_type.lower() == "none":
        return False

    if spec.diagram_type in {"process", "decision", "dependency", "hierarchy"} and spec.edges:
        from .concept_figure import draw_relationships
        if _ensure_qt_font_ready():
            for rows in (False, True):
                if draw_relationships(out_path, spec, rows=rows) and validate_png_file(out_path):
                    return True
        return False

    if _render_spec_png(out_path, te, spec, idx) and validate_png_file(out_path):
        return True

    # Retry once with simplified 3-node IPO diagram structure
    ipo_spec = DiagramSpec(
        diagram_type="ipo",
        title=_trunc(te.topic, 54),
        caption=f"Simplified input-process-output flow for {te.topic}",
        nodes=[
            DiagramNode(id="in", label="Input", sublabel="Clean source data or request", role="input"),
            DiagramNode(id="proc", label="Core Rule", sublabel=_trunc(te.simple_meaning, 80), role="primary"),
            DiagramNode(id="out", label="Expected Output", sublabel=_trunc(te.expected_result or "Verified result", 80), role="output"),
        ],
        edges=[DiagramEdge(src="in", dst="proc"), DiagramEdge(src="proc", dst="out")],
    )
    if _render_spec_png(out_path, te, ipo_spec, idx) and validate_png_file(out_path):
        return True
    if out_path.exists():
        out_path.unlink(missing_ok=True)
    return False


def _write_topic_svg(out_path: Path, te: TopicExplanation, idx: int) -> None:
    accent, tint, dark = _PALETTE[idx % len(_PALETTE)]
    spec = _resolve_spec(te)
    steps = [n.sublabel or n.label for n in spec.nodes[:4]] or list(te.workflow_steps[:4]) or [te.simple_meaning]
    boxes = []
    bw = int((1120 - (len(steps) - 1) * 24) / max(1, len(steps)))
    for s_i, st in enumerate(steps):
        x = 40 + s_i * (bw + 24)
        boxes.append(
            f'<rect x="{x}" y="210" width="{bw}" height="240" rx="12" fill="#FFFFFF" stroke="{accent}" stroke-width="2"/>'
            f'<rect x="{x}" y="210" width="{bw}" height="38" rx="8" fill="{dark}"/>'
            f'<text x="{x + 14}" y="235" fill="#FFFFFF" font-family="Segoe UI, Arial" font-size="14" font-weight="bold">Stage {s_i + 1}</text>'
            f'<text x="{x + 14}" y="274" fill="#1E293B" font-family="Segoe UI, Arial" font-size="13">{html.escape(_trunc(st, 60))}</text>'
        )
    svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="680" viewBox="0 0 1200 680">'
        '<rect width="1200" height="680" fill="#F8FAFC"/>'
        f'<rect width="1200" height="92" fill="{dark}"/>'
        f'<text x="36" y="60" fill="#FFFFFF" font-family="Segoe UI, Arial" font-size="26" font-weight="bold">{html.escape(_trunc(spec.title or te.topic, 54))}</text>'
        f'<rect x="36" y="112" width="1128" height="76" rx="10" fill="{tint}" stroke="{accent}"/>'
        f'<text x="52" y="156" fill="#0F172A" font-family="Segoe UI, Arial" font-size="15">{html.escape(_trunc(te.simple_meaning, 115))}</text>'
        + "".join(boxes)
        + f'<rect x="36" y="500" width="1128" height="120" rx="10" fill="#F0FDFA" stroke="#0F766E"/>'
        f'<text x="52" y="554" fill="#0F172A" font-family="Segoe UI, Arial" font-size="15">Example: {html.escape(_trunc(te.real_example or te.expected_result, 110))}</text>'
        "</svg>\n"
    )
    out_path.write_text(svg, encoding="utf-8")


def _try_fetch_educational_image(topic_name: str, out_dir: Path, idx: int) -> Path | None:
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
            ext = "png" if raw.startswith(b"\x89PNG\r\n\x1a\n") else ("jpg" if raw.startswith(b"\xff\xd8\xff") else "")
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
    fetch_web_images: bool = False,
    include_diagrams: bool = True,
    illustrate_steps: bool = False,
    supplemental: dict | None = None,
    visual_manifest: str = "",
    public_image_terms: str = "",
    on_progress: Callable[[str], None] | None = None,
) -> list[tuple[Path, str, str]]:
    """Generates validated DiagramSpec PNG/SVG visuals per topic (respecting 'none' or include_diagrams=False)."""
    if not include_diagrams:
        return []
    if on_progress is not None:
        try:
            on_progress("Creating diagrams...")
        except Exception:
            pass

    diag_dir = target_dir / "diagrams"
    diag_dir.mkdir(parents=True, exist_ok=True)

    items = topics
    results: list[tuple[Path, str, str]] = []
    for idx, te in enumerate(items, 1):
        spec = _resolve_spec(te)
        if illustrate_steps and spec.diagram_type.lower() == "none" and len(te.workflow_steps) >= 2:
            from dataclasses import replace
            spec = DiagramSpec(diagram_type="process", title=te.topic, caption=te.how_speaker_explained,
                nodes=[DiagramNode(str(j), step) for j, step in enumerate(te.workflow_steps)],
                edges=[DiagramEdge(str(j-1), str(j), "then") for j in range(1,len(te.workflow_steps))])
            te = replace(te, diagram_spec=spec)
        if spec.diagram_type.lower() == "none":
            results.append((diag_dir / f"__none_{idx}.skip", "", ""))
            continue
        png_path = diag_dir / f"topic_{idx}.png"
        svg_path = diag_dir / f"topic_{idx}.svg"
        ok_png = _render_topic_png_with_retry(png_path, te, idx - 1)
        if spec.diagram_type in {"process", "decision", "dependency", "hierarchy"} and spec.edges:
            if not ok_png:
                results.append((diag_dir / f"__none_{idx}.skip", "", ""))
                continue
        else:
            _write_topic_svg(svg_path, te, idx - 1)
        primary_path = png_path if ok_png else svg_path
        primary_rel = f"diagrams/{primary_path.name}"
        caption = spec.caption or f"Visual Diagram — {te.topic}"

        if fetch_web_images:
            _try_fetch_educational_image(te.topic, diag_dir, idx)
        results.append((primary_path, primary_rel, caption))
    from .visual_sources import configured_visuals
    for index, reference in configured_visuals(topics, diag_dir, on_progress, visual_manifest, public_image_terms).items():
        if supplemental is not None and topics[index].diagram_spec and results[index][0].is_file():
            supplemental[index] = reference
        else:
            results[index] = reference
    return results


def generate_class_diagrams(
    target_dir: Path,
    title: str,
    topics: list[TopicExplanation],
    speakers: dict[str, SpeakerProfile],
    segments: list[TranscriptSegment],
    is_video: bool = False,
) -> tuple[str, str]:
    visuals = generate_topic_visuals(target_dir, title, topics, fetch_web_images=False)
    valid = [v for v in visuals if v[1]]
    first_rel = valid[0][1] if valid else "diagrams/topic_1.png"
    second_rel = valid[1][1] if len(valid) > 1 else first_rel
    return first_rel, second_rel
