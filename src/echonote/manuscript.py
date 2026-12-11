"""One ordered manuscript shared by the Markdown, PDF and Word exporters."""
from pathlib import Path


def build_manuscript(title, overview, analysis, topic_images, options, *, supplemental=None):
    blocks = []
    def add(kind, value):
        blocks.append((kind, value))
    def paragraph(value):
        if value:
            add("paragraph", value)
    def section(label, values):
        values = list(dict.fromkeys(value for value in values if value and value.strip().casefold() not in seen))
        if values:
            add("h3", label)
            for value in values:
                paragraph(value)
                seen.add(value.strip().casefold())
    def table(headers, rows):
        if headers and rows:
            if any(len(row) != len(headers) for row in rows):
                raise ValueError("Worked table has inconsistent column counts")
            add("table", [headers, *rows])
    seen = set()
    add("h1", title)
    if not overview.startswith("Topics covered: " + ", ".join(analysis.topics_discussed) + "."):
        paragraph(overview)
    add("h2", "Topics Covered & Visual Explanations")
    for number, topic in enumerate(analysis.topic_explanations, 1):
        entry = f"{number}. {topic.topic}"
        paragraph(entry)
    for index, topic in enumerate(analysis.topic_explanations):
        seen = {topic.simple_meaning.strip().casefold()}
        add("h2", f"{index+1}. {topic.topic}")
        paragraph(topic.simple_meaning)
        section("Subtopics", topic.subtopics)
        section("Why it matters", [topic.why_it_matters])
        section("How it works", [topic.how_speaker_explained])
        if options.include_diagrams and topic.workflow_steps and (index >= len(topic_images) or not topic_images[index][0].is_file()):
            add("h3", "Workflow")
            table(["Stage", "Operation"], [[str(j), text] for j, text in enumerate(topic.workflow_steps, 1)])
        else:
            section("Workflow", [f"{i}. {s}" for i,s in enumerate(topic.workflow_steps,1)])
        if options.include_diagrams and index < len(topic_images):
            file, caption = topic_images[index]
            if file.is_file():
                add("image", file)
                if caption != topic.how_speaker_explained:
                    paragraph(caption)
        if supplemental and index in supplemental:
            reference, _, credit = supplemental[index]
            add("image", reference)
            paragraph(credit)
        if options.include_examples:
            section("Worked example", [topic.real_example])
            t = topic.before_after_table
            if topic.worked_tables:
                for worked in topic.worked_tables:
                    paragraph(worked["title"])
                    table(worked["columns"], worked["rows"])
            elif t:
                for name,columns,rows in [(t.before_title,t.before_headers,t.before_rows),(t.after_title,t.after_headers,t.after_rows)]:
                    if columns and rows:
                        if name.casefold() != "worked example":
                            paragraph(name)
                        table(columns,rows)
            paragraph(topic.expected_result)
        if options.include_code:
            for code in topic.code_examples:
                section(code.language, [code.purpose])
                add("code", (code.language, code.code))
                section("Inputs", [code.inputs_description])
                section("Walkthrough", code.line_explanations)
                section("Output", [code.outputs_description])
                section("Dependencies", [code.dependencies_notes])
                section("Troubleshooting", code.common_errors)
        section("Applications", topic.real_world_use_cases)
        section("Common mistakes",topic.common_mistakes)
        section("Best practices", topic.best_practices)
        section("Technical corrections", topic.technical_corrections)
        if topic.key_takeaway not in (topic.expected_result, topic.how_speaker_explained):
            section("Key takeaway",[topic.key_takeaway])
        if options.include_exercises:
            section("Review",topic.educational_notes)
    seen.clear()
    section("Learning outcomes", list(dict.fromkeys(analysis.learning_outcomes + analysis.important_points)))
    section("Rules and constraints", analysis.business_rules)
    section("Questions discussed", [line for item in analysis.qa_items for line in (item.question, item.answer)])
    section("Recommended practices", analysis.best_practices_summary)
    section("Risks and blockers", analysis.risks_and_blockers)
    if options.include_exercises:
        section("Practice exercises",analysis.practice_exercises)
    if options.include_glossary:
        table(["Term","Meaning"],[[g.term,g.definition] for g in analysis.glossary])
    section("Uncertain interpretations",analysis.uncertain_interpretations)
    return blocks

def write_markdown(path, blocks, *, asset_base=None):
    import os
    import re
    from urllib.parse import quote
    parts = []
    for kind, value in blocks:
        if kind in ("h1", "h2", "h3"):
            parts.append("#" * int(kind[1]) + " " + value)
        elif kind == "image":
            ref = quote(Path(os.path.relpath(value, asset_base or path.parent)).as_posix())
            parts.append(f"![Topic illustration]({ref})")
        elif kind == "table":
            rows = [[str(cell).replace("|", r"\|").replace("\n", "<br>") for cell in row] for row in value]
            rows.insert(1, ["---"] * len(rows[0]))
            parts.append("\n".join("| " + " | ".join(row) + " |" for row in rows))
        elif kind == "code":
            language, value = value
            lang = language.strip().lower()
            label = "powerquery" if "power query" in lang or lang == "m" else (lang.split() or ["text"])[0]
            fence = chr(96) * max(3, 1 + max((len(run) for run in re.findall(chr(96) + "+", value)), default=0))
            parts.append(f"{fence}{label}\n{value}\n{fence}")
        else:
            parts.append(value)
    content = "\n\n".join(parts)
    path.write_text(content + "\n", encoding="utf-8")


def render_word(path, blocks):
    from docx import Document
    from docx.oxml import OxmlElement
    from docx.shared import Inches, Pt
    from PySide6.QtGui import QImageReader

    doc = Document()
    normal = doc.styles["Normal"]
    normal.font.name = "Calibri"
    normal.font.size = Pt(11)
    has_topic_image = False
    for kind, value in blocks:
        if kind.startswith("h"):
            if kind == "h2":
                has_topic_image = False
            doc.add_heading(value, level=int(kind[1]))
        elif kind == "image":
            size = QImageReader(str(value)).size()
            if size.height() <= 0:
                raise ValueError(f"Unreadable illustration {value.name}")
            max_height = 2.4 if has_topic_image else 3.7
            width = min(6, max_height * size.width() / size.height())
            has_topic_image = True
            if value.suffix.lower() == ".svg":
                from io import BytesIO
                from PySide6.QtCore import QBuffer, QIODevice
                reader = QImageReader(str(value))
                buffer = QBuffer()
                buffer.open(QIODevice.OpenModeFlag.WriteOnly)
                if not reader.read().save(buffer, "PNG"):
                    raise ValueError(f"Cannot convert {value.name} for Word")
                doc.add_picture(BytesIO(bytes(buffer.data())), width=Inches(width))
            else:
                doc.add_picture(str(value), width=Inches(width))
        elif kind == "table":
            table = doc.add_table(rows=0, cols=len(value[0]))
            table.style = "Light Shading Accent 1"
            for index, row in enumerate(value):
                output = table.add_row()
                output._tr.get_or_add_trPr().append(OxmlElement("w:cantSplit"))
                if index == 0:
                    output._tr.get_or_add_trPr().append(OxmlElement("w:tblHeader"))
                for cell, data in zip(output.cells, row):
                    cell.text = str(data)
                    if len(value) <= 5 and index < len(value) - 1:
                        cell.paragraphs[0].paragraph_format.keep_with_next = True
        elif kind == "code":
            run = doc.add_paragraph().add_run(value[1])
            run.font.name = "Consolas"
            run.font.size = Pt(9)
        else:
            doc.add_paragraph(value)
    doc.save(path)

def inspect_exports(pdf_path, word_path, blocks):
    """Inspect the files on disk before publishing a saved meeting's new exports."""
    from docx import Document
    word = Document(word_path)
    paragraphs = {p.text for p in word.paragraphs}
    expected_tables = [value for kind, value in blocks if kind == "table"]
    if len(word.tables) != len(expected_tables):
        raise ValueError("Word export lost a worked table")
    for table, expected in zip(word.tables, expected_tables):
        if [[c.text for c in row.cells] for row in table.rows] != [[str(c) for c in row] for row in expected]:
            raise ValueError("Word table differs from the manuscript")
    for kind, value in blocks:
        text = value[1] if kind == "code" else value
        if kind not in ("image", "table") and text not in paragraphs:
            raise ValueError("Word export lost manuscript text")
    if len(word.inline_shapes) != sum(kind == "image" for kind, _ in blocks):
        raise ValueError("Word illustration count differs from the manuscript")

    inspect_pdf(pdf_path, blocks)


def inspect_pdf(pdf_path, blocks):
    import unicodedata
    from collections import Counter
    from PySide6.QtPdf import QPdfDocument
    from PySide6.QtCore import QSize

    def compact(text):
        return "".join(unicodedata.normalize("NFKC", text).split()).translate({0x00AD: None, 0x200B: None})

    pdf = QPdfDocument()
    try:
        if pdf.load(str(pdf_path)) != QPdfDocument.Error.None_ or not pdf.pageCount():
            raise ValueError("Generated PDF could not be opened")
        for page in range(pdf.pageCount()):
            raster = pdf.render(page, QSize(300, 424))
            if raster.isNull() or not pdf.getAllText(page).text().strip():
                raise ValueError(f"Page {page + 1} could not be rendered or has no text")
        content = compact("".join(pdf.getAllText(p).text() for p in range(pdf.pageCount())))
        if any(compact(v) not in content for k, v in blocks if k in ("h1", "h2")):
            raise ValueError("PDF export lost a manuscript heading")
        # Cell and page boundaries can reorder extracted text. Check for missing
        # characters across the manuscript without relying on PDF reading order.
        expected = Counter()
        for index, (kind, value) in enumerate(blocks):
            if kind == "image":
                continue
            if kind == "paragraph" and index and blocks[index-1][0] == "image":
                from .pdf_exporter import caption_source
                caption, url = caption_source(value)
                if url:
                    value = caption + " View source"
            if kind == "table":
                for row in value:
                    for cell in row:
                        expected.update(compact(str(cell)))
            else:
                expected.update(compact(value[1] if kind == "code" else value))
        missing = expected - Counter(content)
        # Qt's PDF text extraction can suppress line-breaking hyphens.
        missing.pop("-", None)
        if missing:
            symbols = ", ".join(f"U+{ord(c):04X}" for c in sorted(missing)[:5])
            raise ValueError(f"PDF text is incomplete compared with the manuscript ({symbols})")
    finally:
        pdf.close()
        del pdf
