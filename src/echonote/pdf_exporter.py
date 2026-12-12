"""Paginated local PDF export. Only application-generated images enter the document."""
from html import escape
from pathlib import Path
import re
from tempfile import NamedTemporaryFile

from PySide6.QtCore import QMarginsF, QUrl
from PySide6.QtGui import QImage, QPageLayout, QPageSize, QPdfWriter, QTextDocument


def caption_source(text):
    match = re.search(r"(https://[^\s<>]+)$", text)
    if match:
        return text[:match.start()].rstrip(), match[0]
    return text, ""


def render_pdf(out_path, title, blocks, on_progress=None):
    if on_progress:
        on_progress("Formatting illustrated PDF")
    doc = QTextDocument()
    parts = []
    has_topic_image = False
    chapters = {value: f"chapter-{i}" for i, (kind, value) in enumerate(blocks)
                if kind == "h2" and re.match(r"\d+\. ", value)}
    for index, (kind, value) in enumerate(blocks):
        if kind == "h2":
            has_topic_image = False
        if kind == "image":
            image = QImage(str(value))
            if image.isNull():
                raise ValueError(f"Cannot render {value.name}")
            url = QUrl(f"illustration:{index}")
            doc.addResource(QTextDocument.ResourceType.ImageResource, url, image)
            max_height = 340 if has_topic_image else 270
            scale = min(520/image.width(), max_height/image.height(), 1)
            has_topic_image = True
            parts.append(f'<p align="center"><img src="{url.toString()}" width="{int(image.width()*scale)}" height="{int(image.height()*scale)}"></p>')
        elif kind == "table":
            parts.append('<table cellspacing="0" cellpadding="5" width="100%">')
            for row_number, row in enumerate(value):
                if row_number == 0:
                    parts.append("<thead>")
                color = "#d7e9ec" if row_number == 0 else "#f1f5f6"
                parts.append("<tr>" + "".join(f'<td bgcolor="{color}">{escape(str(cell))}</td>' for cell in row) + "</tr>")
                if row_number == 0:
                    parts.append("</thead>")
            parts.append("</table>")
        else:
            if kind == "code":
                value = value[1]
            tag = {"paragraph": "p", "code": "pre"}.get(kind, kind)
            body = escape(value).replace("\n", "<br>")
            if kind == "h2" and value in chapters:
                body = f'<a name="{chapters[value]}"></a>' + body
            elif kind == "paragraph" and value in chapters:
                body = f'<a href="#{chapters[value]}">{body}</a>'
            elif kind == "paragraph" and index > 0 and blocks[index-1][0] == "image":
                caption, url = caption_source(value)
                if url:
                    body = escape(caption) + f' <a href="{escape(url, quote=True)}">View source</a>'
            parts.append(f"<{tag}>" + body + f"</{tag}>")
    doc.setDefaultStyleSheet("body{font-family:'Segoe UI';font-size:11pt;color:#203644} h1,h2{color:#173e4d} h3{color:#116963;font-size:12pt} pre{white-space:pre-wrap}")
    doc.setHtml("<body>"+''.join(parts)+"</body>")
    with NamedTemporaryFile(dir=out_path.parent,suffix=".pdf",delete=False) as tmp:
        temp=Path(tmp.name)
    try:
        writer=QPdfWriter(str(temp))
        writer.setResolution(96)
        writer.setPageSize(QPageSize(QPageSize.PageSizeId.A4))
        writer.setPageMargins(QMarginsF(16,16,16,17),QPageLayout.Unit.Millimeter)
        writer.setTitle(title)
        _print_pages(doc, writer)
        del writer
        if temp.stat().st_size < 100:
            raise OSError("PDF export produced an empty document")
        temp.replace(out_path)
    finally:
        temp.unlink(missing_ok=True)


def _print_pages(doc, writer):
    """Reserve the footer and move stranded headings and short code blocks."""
    from PySide6.QtCore import QRectF, QSizeF, Qt
    from PySide6.QtGui import QTextCursor, QTextFormat, QPainter, QColor, QFont

    width, height = writer.width(), writer.height() - 38
    doc.documentLayout().setPaintDevice(writer)
    doc.setPageSize(QSizeF(width, height))
    layout = doc.documentLayout()
    block = doc.begin()
    while block.isValid():
        fmt = block.blockFormat()
        rect = layout.blockBoundingRect(block)
        offset = rect.top() % height
        # Tables manage their own header rows and pagination.
        cursor = QTextCursor(block)
        if not cursor.currentTable() and offset > 20:
            heading = fmt.headingLevel()
            reserve = rect.height() + (75 if heading else 0)
            if not heading and "\u2028" in block.text():
                reserve = 22 * (1 + block.text().count("\u2028"))
            if reserve < height and offset + reserve > height and (heading or reserve > 90):
                fmt.setPageBreakPolicy(QTextFormat.PageBreakFlag.PageBreak_AlwaysBefore)
                cursor.setBlockFormat(fmt)
                # Reflow before querying the next heading after a page break.
                doc.markContentsDirty(0, doc.characterCount())
                layout.documentSize()
        block = block.next()
    doc.markContentsDirty(0, doc.characterCount())
    doc.documentLayout().documentSize()
    count = doc.pageCount()
    painter = QPainter(writer)
    try:
        for number in range(count):
            if number and not writer.newPage():
                raise OSError("Unable to create a PDF page")
            painter.save()
            painter.translate(0, -number * height)
            doc.drawContents(painter, QRectF(0, number * height, width, height))
            painter.restore()
            painter.setPen(QColor("#486370"))
            painter.setFont(QFont("Segoe UI", 9))
            painter.drawLine(0, height + 8, width, height + 8)
            painter.drawText(QRectF(0, height + 12, width, 24), Qt.AlignmentFlag.AlignRight,
                             f"EchoNote    /    {number + 1} of {count}")
    finally:
        painter.end()
