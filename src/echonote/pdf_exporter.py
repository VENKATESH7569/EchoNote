"""Paginated local PDF export. Only application-generated images enter the document."""
from html import escape
from pathlib import Path
from tempfile import NamedTemporaryFile

from PySide6.QtCore import QMarginsF, QSizeF, QUrl
from PySide6.QtGui import QImage, QPageLayout, QPageSize, QPdfWriter, QTextCursor, QTextDocument, QTextFormat


def render_pdf(out_path, title, blocks, on_progress=None):
    if on_progress:
        on_progress("Formatting illustrated PDF")
    doc = QTextDocument()
    parts = []
    has_topic_image = False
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
            scale = min(630/image.width(), max_height/image.height(), 1)
            has_topic_image = True
            parts.append(f'<p align="center"><img src="{url.toString()}" width="{int(image.width()*scale)}" height="{int(image.height()*scale)}"></p>')
        elif kind == "table":
            parts.append('<table cellspacing="0" cellpadding="5" width="100%">')
            for row_number, row in enumerate(value):
                color = "#d7e9ec" if row_number == 0 else "#f1f5f6"
                parts.append("<tr>" + "".join(f'<td bgcolor="{color}">{escape(str(cell))}</td>' for cell in row) + "</tr>")
            parts.append("</table>")
        else:
            if kind == "code":
                value = value[1]
            tag = {"paragraph": "p", "code": "pre"}.get(kind, kind)
            parts.append(f"<{tag}>" + escape(value).replace("\n", "<br>") + f"</{tag}>")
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
        # Size the document to the printable area so Qt does not add a second set of margins.
        doc.setPageSize(QSizeF(writer.pageLayout().paintRectPixels(writer.resolution()).size()))
        layout = doc.documentLayout()
        page_height = doc.pageSize().height()
        block = doc.begin()
        while block.isValid():
            following = block.next()
            if block.blockFormat().headingLevel() and following.isValid():
                heading_page = layout.blockBoundingRect(block).top() // page_height
                next_page = layout.blockBoundingRect(following).top() // page_height
                if next_page > heading_page:
                    cursor = QTextCursor(block)
                    fmt = block.blockFormat()
                    fmt.setPageBreakPolicy(QTextFormat.PageBreakFlag.PageBreak_AlwaysBefore)
                    cursor.setBlockFormat(fmt)
            block = following
        doc.print_(writer)
        del writer
        if temp.stat().st_size < 100:
            raise OSError("PDF export produced an empty document")
        temp.replace(out_path)
    finally:
        temp.unlink(missing_ok=True)
