"""Paginated local PDF export. Only application-generated images enter the document."""
from html import escape
from pathlib import Path
from tempfile import NamedTemporaryFile

from PySide6.QtCore import QMarginsF, QUrl
from PySide6.QtGui import QImage, QPageLayout, QPageSize, QPdfWriter, QTextDocument


def write_explanation_pdf(out_path, title, overview, analysis, topic_images, options, on_progress=None):
    if on_progress:
        on_progress("Formatting illustrated PDF")
    doc = QTextDocument()
    parts = []
    def paragraph(value):
        if value:
            parts.append("<p>" + escape(str(value)).replace("\n", "<br>") + "</p>")
    def section(label, values):
        values = [str(v) for v in values if v]
        if values:
            parts.append("<h3>" + escape(label) + "</h3>")
            for value in values:
                paragraph(value)
    def table(headers, rows):
        if not headers or not rows:
            return
        parts.append('<table cellspacing="0" cellpadding="5" width="100%">')
        for index, row in enumerate([headers, *rows]):
            color = "#d7e9ec" if index == 0 else ("#f1f5f6" if index % 2 else "#ffffff")
            parts.append("<tr>" + "".join(f'<td bgcolor="{color}">{escape(str(cell))}</td>' for cell in row) + "</tr>")
        parts.append("</table>")
    parts.append("<h1>" + escape(title) + "</h1>")
    paragraph(overview)
    section("Topics covered", [t.topic for t in analysis.topic_explanations])
    for index, topic in enumerate(analysis.topic_explanations):
        parts.append(f'<h2 style="margin-top:20px">{index+1}. {escape(topic.topic)}</h2>')
        paragraph(topic.simple_meaning)
        section("How it works", [topic.how_speaker_explained, topic.why_it_matters])
        if options.include_diagrams and topic.workflow_steps and (index >= len(topic_images) or not topic_images[index][0].is_file()):
            parts.append("<h3>Workflow</h3>")
            table(["Stage", "Operation"], [[str(j), text] for j, text in enumerate(topic.workflow_steps, 1)])
        else:
            section("Workflow", [f"{i}. {s}" for i,s in enumerate(topic.workflow_steps,1)])
        if options.include_diagrams and index < len(topic_images):
            file, caption = topic_images[index]
            if file.is_file():
                image = QImage(str(file))
                if image.isNull():
                    raise ValueError(f"Cannot render illustration for {topic.topic}")
                url = QUrl(f"illustration:{index}")
                doc.addResource(QTextDocument.ResourceType.ImageResource,url,image)
                scale = min(630/image.width(),300/image.height())
                parts.append(f'<p align="center"><img src="{url.toString()}" width="{int(image.width()*scale)}" height="{int(image.height()*scale)}"></p>')
                if caption != topic.how_speaker_explained:
                    paragraph(caption)
        if options.include_examples:
            section("Worked example", [topic.real_example])
            t = topic.before_after_table
            if t:
                for name,columns,rows in [(t.before_title,t.before_headers,t.before_rows),(t.after_title,t.after_headers,t.after_rows)]:
                    if columns and rows:
                        if name.casefold() != "worked example":
                            paragraph(name)
                        table(columns,rows)
            paragraph(topic.expected_result)
        if options.include_code:
            for code in topic.code_examples:
                section(code.language, [code.purpose])
                parts.append("<pre>"+escape(code.code)+"</pre>")
                section("Walkthrough", code.line_explanations)
        section("Common mistakes",topic.common_mistakes)
        if topic.key_takeaway not in (topic.expected_result, topic.how_speaker_explained):
            section("Key takeaway",[topic.key_takeaway])
        if options.include_source_refs:
            section("Meeting evidence",[topic.timestamp_range,*topic.meeting_facts])
        if options.include_exercises:
            section("Review",topic.educational_notes)
    section("Decisions", analysis.decisions_made)
    table(["Action","Owner","Deadline"],[[a.task,a.owner,a.deadline] for a in analysis.action_item_entries])
    if options.include_exercises:
        section("Practice exercises",analysis.practice_exercises)
    if options.include_glossary:
        table(["Term","Meaning"],[[g.term,g.definition] for g in analysis.glossary])
    section("Uncertain interpretations",analysis.uncertain_interpretations)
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
        doc.print_(writer)
        del writer
        if temp.stat().st_size < 100:
            raise OSError("PDF export produced an empty document")
        temp.replace(out_path)
    finally:
        temp.unlink(missing_ok=True)
