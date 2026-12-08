"""Editable Word layout for reviewed instructor guides."""

from pathlib import Path
from tempfile import NamedTemporaryFile

from docx import Document
from docx.image.image import Image
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Pt, RGBColor


def write_lessons(path, analysis, images, options):
    doc = Document()
    sec = doc.sections[0]
    sec.left_margin = sec.right_margin = Inches(0.85)
    sec.top_margin = sec.bottom_margin = Inches(0.75)
    styles = doc.styles
    normal = styles["Normal"]
    normal.font.name = "Calibri"
    normal.font.size = Pt(11)
    normal.font.color.rgb = RGBColor.from_string("233743")
    normal.paragraph_format.space_after = Pt(6)
    for name, size, color in [
        ("Title", 34, "142D38"),
        ("Heading 1", 24, "143C4A"),
        ("Heading 2", 15, "0E6769"),
    ]:
        style = styles[name]
        style.font.name = "Calibri"
        style.font.size = Pt(size)
        style.font.color.rgb = RGBColor.from_string(color)
    title_properties = styles["Title"].element.get_or_add_pPr()
    for border in title_properties.findall(qn("w:pBdr")):
        title_properties.remove(border)
    footer = sec.footer.paragraphs[0]
    footer.alignment = 2
    footer.add_run("EchoNote   /   ").font.size = Pt(9)
    field = OxmlElement("w:fldSimple")
    field.set(qn("w:instr"), "PAGE")
    footer._p.append(field)
    doc.core_properties.title = analysis.meeting_title

    def section(title, paragraphs):
        paragraphs = [p for p in paragraphs if p and p.strip()]
        if paragraphs:
            doc.add_heading(title, 2)
            for paragraph in paragraphs:
                doc.add_paragraph(paragraph)

    def table(columns, rows, widths=None):
        if not rows:
            return
        t = doc.add_table(rows=0, cols=len(columns))
        t.style = "Light Shading Accent 1"
        if widths:
            t.autofit = False
            for column, width in zip(t.columns, widths):
                column.width = Inches(width)
        for values in [columns, *rows]:
            cells = t.add_row().cells
            if widths:
                for cell, width in zip(cells, widths):
                    cell.width = Inches(width)
            for index, (cell, value) in enumerate(zip(cells, values)):
                cell.text = str(value)
                if columns == ["Join", "Left only (A)", "Both (B)", "Right only (C)"] and values is not columns and index:
                    fill = OxmlElement("w:shd")
                    fill.set(qn("w:fill"), "D5EDE8" if value != "—" else "F4F6F7")
                    cell._tc.get_or_add_tcPr().append(fill)
        t.rows[0]._tr.get_or_add_trPr().append(OxmlElement("w:tblHeader"))
        for row in t.rows:
            row._tr.get_or_add_trPr().append(OxmlElement("w:cantSplit"))

    doc.add_heading(analysis.meeting_title, 0)
    doc.add_paragraph(analysis.class_overview)
    if analysis.executive_summary != analysis.class_overview:
        section("Executive summary", [analysis.executive_summary])
    doc.add_heading("Topic index", 2)
    index_rows = [[str(n), topic.topic] for n, topic in enumerate(analysis.topic_explanations, 1)]
    if options.include_source_refs:
        table(["Section", "Topic", "Class notes"], [
            [*row, topic.timestamp_range] for row, topic in zip(index_rows, analysis.topic_explanations)
        ], widths=[0.8, 4.5, 1.4])
    else:
        table(["Section", "Topic"], index_rows, widths=[0.8, 5.9])
    for i, topic in enumerate(analysis.topic_explanations):
        h = doc.add_heading(f"{i + 1}. {topic.topic}", 1)
        h.paragraph_format.page_break_before = i == 0 and len(index_rows) > 1
        doc.add_paragraph(topic.simple_meaning)
        section("Subtopics", topic.subtopics)
        section(
            "Why it matters", [topic.why_it_matters] if topic.why_it_matters and topic.why_it_matters != topic.expected_result else []
        )
        section("Technical clarification", topic.technical_corrections)
        section("How it works", [topic.how_speaker_explained])
        for number, step in enumerate(topic.workflow_steps, 1):
            doc.add_paragraph(f"{number}.  {step}")
        if options.include_diagrams and topic.diagram_spec and topic.diagram_spec.diagram_type in {"process", "dependency", "decision", "hierarchy"}:
            if i >= len(images) or not images[i][0].is_file() or images[i][0].suffix.lower() != ".png":
                raise ValueError(f"The diagram for {topic.topic} could not be included in Word.")
        if options.include_diagrams and i < len(images):
            image, caption = images[i]
            if image.is_file() and image.suffix.lower() == ".png":
                frame = doc.add_paragraph()
                frame.paragraph_format.keep_with_next = True
                info = Image.from_file(str(image))
                width = min(6.65, 3.25 * info.px_width / info.px_height)
                frame.alignment = 1
                frame.add_run().add_picture(str(image), width=Inches(width))
                if caption != topic.how_speaker_explained:
                    doc.add_paragraph(caption, style="Caption")
        if options.include_examples and topic.real_example:
            section("Illustrative worked example", [topic.real_example])
            comparison = topic.before_after_table
            if comparison:
                for title, cols, rows in [
                    (
                        comparison.before_title,
                        comparison.before_headers,
                        comparison.before_rows,
                    ),
                    (
                        comparison.after_title,
                        comparison.after_headers,
                        comparison.after_rows,
                    ),
                ]:
                    if rows:
                        if title and title.casefold() != "worked example":
                            doc.add_paragraph(title, style="Caption")
                        table(cols, rows)
            if topic.expected_result:
                doc.add_paragraph(topic.expected_result)
        if options.include_code:
            for code in topic.code_examples:
                section(f"Illustrative {code.language} example", [code.purpose])
                run = doc.add_paragraph().add_run(code.code)
                run.font.name = "Consolas"
                run.font.size = Pt(10)
                for name, text in [
                    ("Input", code.inputs_description),
                    ("Output", code.outputs_description),
                    ("Dependencies", code.dependencies_notes),
                ]:
                    if text:
                        doc.add_paragraph(f"{name} — {text}")
                for line in [*code.line_explanations, *code.common_errors]:
                    doc.add_paragraph(line)
        section("Where to use it", topic.real_world_use_cases)
        section("Common mistakes", topic.common_mistakes)
        section("Best practices", topic.best_practices)
        if topic.key_takeaway not in (topic.how_speaker_explained, topic.expected_result):
            section("Key takeaway", [topic.key_takeaway])
        if options.include_exercises:
            section("Interview questions and answers", topic.educational_notes)
        if options.include_source_refs:
            section("Evidence from the meeting", topic.meeting_facts)
        if options.include_source_refs and topic.timestamp_range:
            doc.add_paragraph(
                "Class notes  ·  " + topic.timestamp_range, style="Caption"
            )
    section("Learning outcomes", analysis.learning_outcomes)
    section("Decisions", analysis.decisions_made)
    doc.add_heading("Follow-up actions", 2)
    if analysis.action_item_entries:
        table(
            ["Task", "Owner", "Deadline", "Status"],
            [
                [a.task, a.owner, a.deadline, a.status]
                for a in analysis.action_item_entries
            ],
        )
    else:
        doc.add_paragraph("No explicit action items identified.")
    if options.include_exercises:
        section("Practice exercises", analysis.practice_exercises)
    if options.include_glossary and analysis.glossary:
        doc.add_heading("Glossary", 2)
        table(["Term", "Meaning"], [[g.term, g.definition] for g in analysis.glossary])
    section("Uncertain interpretations", analysis.uncertain_interpretations)
    with NamedTemporaryFile(dir=path.parent, suffix=".docx", delete=False) as f:
        tmp = Path(f.name)
    try:
        doc.save(tmp)
        exported = Document(tmp)
        expected = [f"{i}. {t.topic}" for i, t in enumerate(analysis.topic_explanations, 1)]
        actual = [p.text for p in exported.paragraphs if p.style.name == "Heading 1"]
        if actual != expected:
            raise ValueError("Word guide failed the topic completeness check.")
        for picture in exported.inline_shapes:
            rel = picture._inline.graphic.graphicData.pic.blipFill.blip.embed
            if not exported.part.related_parts[rel].blob:
                raise ValueError("Word guide contains an empty illustration.")
        tmp.replace(path)
    finally:
        tmp.unlink(missing_ok=True)
    return path
