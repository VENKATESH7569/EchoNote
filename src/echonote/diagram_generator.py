from __future__ import annotations

import html
import os
from pathlib import Path

from .models import UNCERTAIN_SPEAKER_ID, SpeakerProfile, TopicExplanation, TranscriptSegment

_NODE_COLORS = [
    ("#4F46E5", "#312E81"),  # Indigo
    ("#0D9488", "#134E4A"),  # Teal
    ("#2563EB", "#1E3A8A"),  # Blue
    ("#D97706", "#78350F"),  # Amber
    ("#7C3AED", "#4C1D95"),  # Violet
    ("#059669", "#064E3B"),  # Emerald
]


def _trunc(text: str, max_len: int) -> str:
    clean = " ".join(text.split()).strip()
    if len(clean) <= max_len:
        return clean
    return clean[: max(0, max_len - 1)].rstrip() + "…"


_QT_APP_REF = None


def _ensure_qt_font_ready() -> bool:
    """Checks or initializes offscreen Qt app cleanly for headless PNG rendering."""
    global _QT_APP_REF
    try:
        import threading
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


def _render_class_workflow_png(
    out_path: Path,
    title: str,
    topics: list[TopicExplanation],
    is_video: bool,
) -> bool:
    if not _ensure_qt_font_ready():
        return False
    try:
        from PySide6.QtCore import QRectF, Qt
        from PySide6.QtGui import QColor, QFont, QImage, QLinearGradient, QPainter, QPen

        w, h = 1280, 760
        img = QImage(w, h, QImage.Format.Format_ARGB32)
        img.fill(QColor("#0F172A"))

        p = QPainter(img)
        p.setRenderHint(QPainter.RenderHint.Antialiasing, True)
        p.setRenderHint(QPainter.RenderHint.TextAntialiasing, True)

        # Header banner
        grad = QLinearGradient(0, 0, w, 108)
        grad.setColorAt(0.0, QColor("#312E81"))
        grad.setColorAt(1.0, QColor("#0F766E"))
        p.fillRect(0, 0, w, 108, grad)

        p.setPen(QColor("#A5B4FC"))
        p.setFont(QFont("Segoe UI", 10, QFont.Weight.Bold))
        mode_tag = "VIDEO / CLASS VISUAL WORKFLOW" if is_video else "MEETING & CLASS CONCEPT WORKFLOW"
        p.drawText(36, 32, f"{mode_tag}  •  ECHONOTE v1.0.3")

        p.setPen(QColor("#F8FAFC"))
        p.setFont(QFont("Segoe UI", 20, QFont.Weight.Bold))
        p.drawText(36, 72, _trunc(title or "Class Explanation Workflow", 62))

        p.setPen(QColor("#CBD5E1"))
        p.setFont(QFont("Segoe UI", 10))
        p.drawText(36, 95, "Step-by-step simple learning map covering every topic, speaker explanation & worked example")

        nodes = topics[:6]
        if not nodes:
            nodes = [
                TopicExplanation(
                    topic="Class Overview",
                    timestamp_range="00:00",
                    simple_meaning="Complete walkthrough of recorded points.",
                    how_speaker_explained="Captured chronologically.",
                    real_example="Key metrics and takeaways.",
                )
            ]

        cols = min(3, max(1, len(nodes)))
        rows = 2 if len(nodes) > 3 else 1
        margin_x = 42
        gap_x = 46
        gap_y = 58
        top_y = 148
        avail_w = w - 2 * margin_x - (cols - 1) * gap_x
        card_w = avail_w / cols
        card_h = 250 if rows == 2 else 360

        centers: list[tuple[float, float]] = []
        for idx, topic in enumerate(nodes):
            r = idx // 3
            c = idx % 3
            # Serpentine order in Row 2 (right-to-left) or clean left-to-right with curved return
            cx = margin_x + c * (card_w + gap_x)
            cy = top_y + r * (card_h + gap_y)
            centers.append((cx, cy))

            border_hex, fill_hex = _NODE_COLORS[idx % len(_NODE_COLORS)]
            rect = QRectF(cx, cy, card_w, card_h)
            p.setPen(QPen(QColor(border_hex), 2.5))
            p.setBrush(QColor("#1E293B"))
            p.drawRoundedRect(rect, 14, 14)

            # Top accent bar inside node
            bar_rect = QRectF(cx, cy, card_w, 40)
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(QColor(fill_hex))
            p.drawRoundedRect(bar_rect, 12, 12)
            p.fillRect(QRectF(cx, cy + 20, card_w, 20), QColor(fill_hex))

            p.setPen(QColor("#F8FAFC"))
            p.setFont(QFont("Segoe UI", 11, QFont.Weight.Bold))
            p.drawText(QRectF(cx + 14, cy + 8, card_w - 28, 26), Qt.AlignmentFlag.AlignVCenter, f"Topic {idx + 1}  •  {topic.timestamp_range}")

            # Title
            p.setPen(QColor("#E2E8F0"))
            p.setFont(QFont("Segoe UI", 13, QFont.Weight.Bold))
            p.drawText(
                QRectF(cx + 14, cy + 50, card_w - 28, 48),
                Qt.TextFlag.TextWordWrap,
                _trunc(topic.topic, 54),
            )

            # Simple Meaning
            p.setPen(QColor("#94A3B8"))
            p.setFont(QFont("Segoe UI", 10))
            p.drawText(
                QRectF(cx + 14, cy + 104, card_w - 28, 72),
                Qt.TextFlag.TextWordWrap,
                f"Simple Idea: {_trunc(topic.simple_meaning, 110)}",
            )

            # Example Pill
            ex_rect = QRectF(cx + 12, cy + card_h - 68, card_w - 24, 54)
            p.setPen(QPen(QColor(border_hex), 1.0))
            p.setBrush(QColor("#0F172A"))
            p.drawRoundedRect(ex_rect, 8, 8)
            p.setPen(QColor("#38BDF8"))
            p.setFont(QFont("Segoe UI", 9))
            p.drawText(
                QRectF(cx + 20, cy + card_h - 62, card_w - 40, 44),
                Qt.TextFlag.TextWordWrap,
                f"Example: {_trunc(topic.real_example, 78)}",
            )

        # Draw arrows between cards cleanly
        arrow_pen = QPen(QColor("#38BDF8"), 3.0)
        p.setPen(arrow_pen)
        for idx in range(len(centers) - 1):
            x1, y1 = centers[idx]
            x2, y2 = centers[idx + 1]
            if idx == 2:
                # Row 1 end -> Row 2 start connector
                sx, sy = x1 + card_w * 0.5, y1 + card_h
                ex, ey = x2 + card_w * 0.5, y2
                mid_y = (sy + ey) * 0.5
                p.drawLine(int(sx), int(sy), int(sx), int(mid_y))
                p.drawLine(int(sx), int(mid_y), int(ex), int(mid_y))
                p.drawLine(int(ex), int(mid_y), int(ex), int(ey - 6))
                p.drawLine(int(ex - 7), int(ey - 14), int(ex), int(ey - 4))
                p.drawLine(int(ex + 7), int(ey - 14), int(ex), int(ey - 4))
            else:
                sx, sy = x1 + card_w, y1 + card_h * 0.5
                ex, ey = x2 - 6, y2 + card_h * 0.5
                p.drawLine(int(sx), int(sy), int(ex), int(ey))
                p.drawLine(int(ex - 9), int(ey - 7), int(ex), int(ey))
                p.drawLine(int(ex - 9), int(ey + 7), int(ex), int(ey))

        p.end()
        return img.save(str(out_path), "PNG")
    except Exception:
        return False


def _render_speaker_journey_png(
    out_path: Path,
    title: str,
    topics: list[TopicExplanation],
    speakers: dict[str, SpeakerProfile],
    segments: list[TranscriptSegment],
    is_video: bool,
) -> bool:
    if not _ensure_qt_font_ready():
        return False
    try:
        from PySide6.QtCore import QRectF, Qt
        from PySide6.QtGui import QColor, QFont, QImage, QLinearGradient, QPainter, QPen

        w, h = 1280, 760
        img = QImage(w, h, QImage.Format.Format_ARGB32)
        img.fill(QColor("#0B1120"))

        p = QPainter(img)
        p.setRenderHint(QPainter.RenderHint.Antialiasing, True)
        p.setRenderHint(QPainter.RenderHint.TextAntialiasing, True)

        grad = QLinearGradient(0, 0, w, 108)
        grad.setColorAt(0.0, QColor("#1E293B"))
        grad.setColorAt(1.0, QColor("#4338CA"))
        p.fillRect(0, 0, w, 108, grad)

        p.setPen(QColor("#5EEAD4"))
        p.setFont(QFont("Segoe UI", 10, QFont.Weight.Bold))
        p.drawText(36, 32, "HOW THE SPEAKER EXPLAINED THE CLASS  •  TIMELINE WALKTHROUGH")

        p.setPen(QColor("#F8FAFC"))
        p.setFont(QFont("Segoe UI", 19, QFont.Weight.Bold))
        p.drawText(36, 70, _trunc(title or "Speaker Teaching Flow", 62))

        # Speaker pills bar
        px = 36
        if is_video:
            labels = [("Instructor / Narrator", "#2DD4BF")]
        else:
            labels = [
                (prof.display_name, prof.color_hex)
                for sid, prof in speakers.items()
                if sid != UNCERTAIN_SPEAKER_ID
            ] or [("Speaker 1", "#818CF8")]

        p.setFont(QFont("Segoe UI", 9, QFont.Weight.Bold))
        for name, hex_c in labels[:6]:
            pill_w = min(180, max(92, len(name) * 8 + 26))
            p.setPen(QPen(QColor(hex_c), 1.5))
            p.setBrush(QColor("#0F172A"))
            p.drawRoundedRect(QRectF(px, 80, pill_w, 22), 11, 11)
            p.setPen(QColor(hex_c))
            p.drawText(QRectF(px, 80, pill_w, 22), Qt.AlignmentFlag.AlignCenter, _trunc(name, 20))
            px += pill_w + 10

        # Vertical spine timeline on left -> detailed stage explanation boxes
        items = topics[:5]
        if not items and segments:
            items = [
                TopicExplanation(
                    topic="Session Walkthrough",
                    timestamp_range=segments[0].clock_str,
                    simple_meaning=_trunc(segments[0].text, 100),
                    how_speaker_explained="Direct chronological walkthrough.",
                    real_example=_trunc(segments[-1].text, 90),
                )
            ]

        spine_x = 120
        start_y = 140
        row_h = min(114, (h - start_y - 26) // max(1, len(items)))
        p.setPen(QPen(QColor("#334155"), 3))
        if len(items) > 1:
            p.drawLine(spine_x, start_y + 30, spine_x, start_y + (len(items) - 1) * row_h + 30)

        for idx, item in enumerate(items):
            ry = start_y + idx * row_h
            accent, _ = _NODE_COLORS[idx % len(_NODE_COLORS)]

            # Timestamp pill left of spine
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(QColor("#1E293B"))
            p.drawRoundedRect(QRectF(18, ry + 16, 78, 28), 8, 8)
            p.setPen(QColor("#38BDF8"))
            p.setFont(QFont("Segoe UI", 9, QFont.Weight.Bold))
            p.drawText(
                QRectF(18, ry + 16, 78, 28),
                Qt.AlignmentFlag.AlignCenter,
                _trunc(item.timestamp_range.split("–")[0].strip(), 10),
            )

            # Spine circle node
            p.setPen(QPen(QColor("#F8FAFC"), 2))
            p.setBrush(QColor(accent))
            p.drawEllipse(spine_x - 14, ry + 16, 28, 28)
            p.setPen(QColor("#FFFFFF"))
            p.setFont(QFont("Segoe UI", 10, QFont.Weight.Bold))
            p.drawText(QRectF(spine_x - 14, ry + 16, 28, 28), Qt.AlignmentFlag.AlignCenter, str(idx + 1))

            # Horizontal connector
            p.setPen(QPen(QColor(accent), 2))
            p.drawLine(spine_x + 14, ry + 30, spine_x + 42, ry + 30)

            # Stage Explanation Card
            card = QRectF(spine_x + 42, ry + 4, w - spine_x - 74, row_h - 14)
            p.setPen(QPen(QColor(accent), 1.8))
            p.setBrush(QColor("#1E293B"))
            p.drawRoundedRect(card, 12, 12)

            p.setPen(QColor("#F8FAFC"))
            p.setFont(QFont("Segoe UI", 12, QFont.Weight.Bold))
            p.drawText(
                QRectF(card.x() + 16, card.y() + 8, card.width() - 32, 24),
                _trunc(item.topic, 76),
            )

            p.setPen(QColor("#CBD5E1"))
            p.setFont(QFont("Segoe UI", 10))
            p.drawText(
                QRectF(card.x() + 16, card.y() + 34, card.width() - 32, card.height() - 40),
                Qt.TextFlag.TextWordWrap,
                f"How Explained: {_trunc(item.how_speaker_explained, 190)}",
            )

        p.end()
        return img.save(str(out_path), "PNG")
    except Exception:
        return False


def _write_fallback_workflow_svg(
    out_path: Path,
    title: str,
    topics: list[TopicExplanation],
    subtitle: str,
) -> None:
    nodes = topics[:6] or [
        TopicExplanation(
            topic="Class Overview",
            timestamp_range="00:00",
            simple_meaning="Complete structured walkthrough.",
            how_speaker_explained="Covered chronologically.",
            real_example="Key takeaways and examples.",
        )
    ]
    boxes = []
    for idx, t in enumerate(nodes):
        col = idx % 3
        row = idx // 3
        x = 40 + col * 405
        y = 130 + row * 280
        accent, _ = _NODE_COLORS[idx % len(_NODE_COLORS)]
        boxes.append(
            f'<rect x="{x}" y="{y}" width="365" height="230" rx="14" fill="#1E293B" stroke="{accent}" stroke-width="2.5"/>'
            f'<text x="{x + 16}" y="{y + 32}" fill="{accent}" font-family="Segoe UI, Arial" font-size="14" font-weight="bold">Step {idx + 1} ({html.escape(t.timestamp_range)})</text>'
            f'<text x="{x + 16}" y="{y + 62}" fill="#F8FAFC" font-family="Segoe UI, Arial" font-size="16" font-weight="bold">{html.escape(_trunc(t.topic, 34))}</text>'
            f'<text x="{x + 16}" y="{y + 98}" fill="#CBD5E1" font-family="Segoe UI, Arial" font-size="13">{html.escape(_trunc(t.simple_meaning, 46))}</text>'
            f'<text x="{x + 16}" y="{y + 138}" fill="#94A3B8" font-family="Segoe UI, Arial" font-size="12">{html.escape(_trunc(t.how_speaker_explained, 48))}</text>'
            f'<text x="{x + 16}" y="{y + 195}" fill="#38BDF8" font-family="Segoe UI, Arial" font-size="12">Ex: {html.escape(_trunc(t.real_example, 44))}</text>'
        )
    svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="720" viewBox="0 0 1280 720">'
        '<rect width="1280" height="720" fill="#0F172A"/>'
        '<rect width="1280" height="96" fill="#312E81"/>'
        f'<text x="36" y="48" fill="#F8FAFC" font-family="Segoe UI, Arial" font-size="24" font-weight="bold">{html.escape(_trunc(title, 56))}</text>'
        f'<text x="36" y="76" fill="#CBD5E1" font-family="Segoe UI, Arial" font-size="14">{html.escape(subtitle)}</text>'
        + "".join(boxes)
        + "</svg>\n"
    )
    out_path.write_text(svg, encoding="utf-8")


def generate_class_diagrams(
    target_dir: Path,
    title: str,
    topics: list[TopicExplanation],
    speakers: dict[str, SpeakerProfile],
    segments: list[TranscriptSegment],
    is_video: bool = False,
) -> tuple[str, str]:
    """Generates workflow and speaker-explanation PNG (+ SVG backup) diagrams cleanly."""
    diag_dir = target_dir / "diagrams"
    diag_dir.mkdir(parents=True, exist_ok=True)

    wf_png = diag_dir / "class_workflow.png"
    spk_png = diag_dir / "speaker_journey.png"
    wf_svg = diag_dir / "class_workflow.svg"
    spk_svg = diag_dir / "speaker_journey.svg"

    _write_fallback_workflow_svg(
        wf_svg, title, topics, "End-to-End Class Workflow & Worked Examples"
    )
    _write_fallback_workflow_svg(
        spk_svg, title, topics, "How the Speaker Explained Every Concept Step by Step"
    )

    ok_wf = _render_class_workflow_png(wf_png, title, topics, is_video)
    ok_spk = _render_speaker_journey_png(
        spk_png, title, topics, speakers, segments, is_video
    )

    wf_rel = "diagrams/class_workflow.png" if ok_wf else "diagrams/class_workflow.svg"
    spk_rel = "diagrams/speaker_journey.png" if ok_spk else "diagrams/speaker_journey.svg"
    return wf_rel, spk_rel
