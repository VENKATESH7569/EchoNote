"""Local, measured layouts for small directed teaching diagrams."""

from PySide6.QtCore import QPointF, QRectF, Qt
from PySide6.QtGui import QColor, QFont, QFontMetrics, QImage, QPainter, QPen, QPolygonF
from math import atan2, cos, sin


def draw_relationships(path, spec, *, rows=False):
    nodes = {n.id: n.label for n in spec.nodes}
    edges = spec.edges
    if not edges or any(e.src not in nodes or e.dst not in nodes for e in edges):
        return False
    # A linear process reads down the page. Branches share a rank. Cross-links
    # and cycles use one labeled relationship per row to keep paths unambiguous.
    levels = []
    pending = set(nodes)
    while pending:
        ready = [
            n
            for n in nodes
            if n in pending and all(e.src not in pending for e in edges if e.dst == n)
        ]
        if not ready:
            rows = True
            break
        levels.append(ready)
        pending.difference_update(ready)
    rows |= any(len(level) > 3 for level in levels)
    rank = {n: i for i, level in enumerate(levels) for n in level}
    rows |= any(rank.get(e.dst, 0) != rank.get(e.src, 0) + 1 for e in edges)
    rows |= any(len(a) > 1 and len(b) > 1 for a, b in zip(levels, levels[1:]))
    width = 1240
    straight = (
        not rows
        and 2 <= len(nodes) <= 4
        and all(len(level) == 1 for level in levels)
        and len(edges) == len(nodes) - 1
    )
    height = 110 + (130 * len(edges) if rows else 172 * len(levels))
    if straight:
        height = 250
    image = QImage(width, height, QImage.Format.Format_RGB32)
    image.fill(QColor("#F5F9FA"))
    p = QPainter(image)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)

    def label(rect, text, size, color, bold=False):
        font = QFont("Segoe UI")
        flags = Qt.AlignmentFlag.AlignCenter | Qt.TextFlag.TextWordWrap
        while size > 10:
            font.setPixelSize(size)
            font.setBold(bold)
            bounds = QFontMetrics(font).boundingRect(rect.toRect(), int(flags), text)
            if bounds.width() <= rect.width() and bounds.height() <= rect.height():
                break
            size -= 1
        p.setFont(font)
        p.setPen(QColor(color))
        p.drawText(rect, flags, text)

    def box(x, y, w, text):
        rect = QRectF(x - w / 2, y, w, 72)
        p.setPen(QPen(QColor("#9AC4C5"), 2))
        p.setBrush(QColor("#FFFFFF"))
        p.drawRoundedRect(rect, 10, 10)
        label(rect.adjusted(10, 2, -10, -2), text, 25, "#153D48", True)

    def arrow(x, y, a, b):
        p.setPen(QPen(QColor("#127578"), 3))
        p.drawLine(QPointF(x, y), QPointF(a, b))
        angle = atan2(b - y, a - x)
        p.setBrush(QColor("#127578"))
        p.drawPolygon(
            QPolygonF(
                [
                    QPointF(a, b),
                    *[
                        QPointF(a - 13 * cos(angle + d), b - 13 * sin(angle + d))
                        for d in (-0.46, 0.46)
                    ],
                ]
            )
        )

    try:
        label(QRectF(32, 12, width - 64, 66), spec.title, 34, "#143443", True)
        if straight:
            spacing = width / len(levels)
            card = spacing * 0.59
            positions = {
                level[0]: spacing * (i + 0.5) for i, level in enumerate(levels)
            }
            for n, x in positions.items():
                box(x, 126, card, nodes[n])
            for e in edges:
                start = positions[e.src] + card / 2 + 4
                end = positions[e.dst] - card / 2 - 4
                arrow(start, 169, end, 169)
                label(QRectF(start, 100, end - start, 62), e.label, 20, "#146568")
        elif rows:
            for i, e in enumerate(edges):
                y = 94 + i * 130
                box(234, y, 398, nodes[e.src])
                box(1006, y, 398, nodes[e.dst])
                arrow(437, y + 40, 802, y + 40)
                label(QRectF(440, y - 18, 360, 54), e.label, 21, "#146568")
        else:
            pos = {
                n: (width * (j + 1) / (len(level) + 1), 90 + i * 172)
                for i, level in enumerate(levels)
                for j, n in enumerate(level)
            }
            for e in edges:
                x, y = pos[e.src]
                a, b = pos[e.dst]
                arrow(x, y + 74, a, b - 3)
                mid = (x + a) / 2
                rect = QRectF(mid - 134, (y + 72 + b) / 2 - 23, 268, 46)
                p.fillRect(rect, QColor("#F5F9FA"))
                label(rect, e.label, 21, "#146568")
            for n, (x, y) in pos.items():
                box(x, y, min(430, width / (len(levels[rank[n]]) + 1) - 15), nodes[n])
    finally:
        p.end()
    return image.save(str(path), "PNG")


def draw_example_tables(path, tables):
    """Lay out the exact worked records with Qt's text measurement and wrapping."""
    from html import escape
    from math import ceil
    from PySide6.QtGui import QImage, QPainter, QTextDocument

    parts = []
    previous = None
    for table in tables:
        headers, rows = table["columns"], table["rows"]
        if not headers or not rows or any(len(row) != len(headers) for row in rows):
            return False
        parts.append("<h3>" + escape(table["title"]) + "</h3>")
        parts.append('<table cellspacing="2" cellpadding="8" width="100%">')
        for index, row in enumerate([headers, *rows]):
            background = "#d0e9e6" if index == 0 else "#edf3f5"
            cells = []
            for column, value in enumerate(row):
                color = background
                if (index and previous and previous["columns"] == headers and
                    len(previous["rows"]) == len(rows) and previous["rows"][index-1][column] != value):
                    color = "#ffe4a8"
                cells.append(f'<td bgcolor="{color}">{escape(str(value))}</td>')
            cells = "".join(cells)
            parts.append("<tr>" + cells + "</tr>")
        parts.append("</table>")
        previous = table
    doc = QTextDocument()
    doc.setDefaultStyleSheet("body {font-family:'Segoe UI'; font-size:15pt;color:#153941} h3 {color:#0e625c}")
    doc.setDocumentMargin(16)
    doc.setHtml("<body>" + "".join(parts) + "</body>")
    doc.setTextWidth(880)
    height = ceil(doc.size().height())
    if height > 1000:
        return False
    image = QImage(880, height, QImage.Format.Format_RGB32)
    image.fill(0xffffffff)
    painter = QPainter(image)
    try:
        doc.drawContents(painter)
    finally:
        painter.end()
    return image.save(str(path), "PNG")

def draw_row_trace(path, tables):
    """Trace only unambiguous identities between small tables with equal schemas."""
    from PySide6.QtCore import QRect, Qt
    from PySide6.QtGui import QColor, QFont, QFontMetrics, QImage, QPainter, QPen

    first, last = tables[0], tables[-1]
    cols = first["columns"]
    if not 1 < len(cols) <= 4 or last["columns"] != cols:
        return False
    inputs = [t for t in tables[:-1] if t["columns"] == cols]
    left = [r for t in inputs for r in t["rows"]]
    right = last["rows"]
    if not 1 <= len(left) <= 7 or not 1 <= len(right) <= 7:
        return False
    key = next((i for i in range(len(cols))
                if len({r[i] for r in left}) == len(left)
                and len({r[i] for r in right}) == len(right)
                and {r[i] for r in left} == {r[i] for r in right}), None)
    if key is None:
        return False
    font = QFont("Segoe UI")
    font.setPixelSize(25)
    width = 505 // len(cols)
    if any(QFontMetrics(font).horizontalAdvance(str(x)) > width - 12 for row in [cols,*left,*right] for x in row):
        return False
    image = QImage(1240, 132 + len(left)*58, QImage.Format.Format_RGB32)
    image.fill(QColor("#f4f8fb"))
    painter = QPainter(image)
    try:
        painter.setFont(font)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        align = Qt.AlignmentFlag.AlignCenter
        for i, row in enumerate(left):
            j = next(j for j, target in enumerate(right) if target[key] == row[key])
            painter.setPen(QPen(QColor(["#08776b","#315989","#b2551c","#815599"][i%4]), 4))
            painter.drawLine(528,137+i*58,712,137+j*58)
            painter.drawEllipse(705,130+j*58,14,14)
        for x, rows, title in [(20,left,"Source rows"), (715,right,"Result")]:
            painter.setPen(QColor("#183b50"))
            painter.drawText(QRect(x,4,505,44),align,title)
            for i,row in enumerate([cols,*rows]):
                for k,value in enumerate(row):
                    rect = QRect(x+k*width,52+i*58,width-2,54)
                    changed = i and rows is right and next(r for r in left if r[key]==row[key])[k] != value
                    color = "#184859" if not i else "#fce2a6" if changed else "#dcf1ed" if k==key else "#ffffff"
                    painter.fillRect(rect,QColor(color))
                    painter.setPen(QColor("#ffffff" if not i else "#17364b"))
                    painter.drawText(rect,align,str(value))
    finally:
        painter.end()
    return image.save(str(path),"PNG")
