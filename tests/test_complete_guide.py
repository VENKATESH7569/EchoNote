import copy
from datetime import datetime
from pathlib import Path

import pytest
from echonote.guide_adapter import guide_preferences, map_validated_guide
from echonote.learning_guide import Guide, Lesson, Outline, Subject
from echonote.long_recording import writing_schema
from echonote.manuscript import build_manuscript, validate_lessons
from echonote.models import DocGenOptions, DocxStylePreset
from echonote.query_study import _catalog, modeling_catalog
from echonote.storage import MeetingStorage


def day_six():
    entries = [_catalog()[i] for i in (0, 1, 2, 5, 7, 10, 11, 25, 27, 32, 33)]
    entries.extend(modeling_catalog()[i] for i in (13, 16))
    opts = DocGenOptions(style=DocxStylePreset.COMPLETE, export_docx=True, include_screenshots=False)
    guide = Guide(outline=Outline(title="Day six", summary="Data", overview="Transforming records",
        subjects=[Subject(title=e["title"], sections=[1]) for e in entries]),
        lessons=[Lesson.model_validate(e["lesson"]) for e in entries], notes=[])
    return opts, map_validated_guide(guide, opts, guide_preferences(opts), "catalog")


@pytest.mark.parametrize("index", [0, 7, 11, 25, 27])
def test_replay_rejects_changed_output(index):
    lesson = copy.deepcopy(_catalog()[index]["lesson"])
    example = lesson["example"]
    example["tables"][example["operation_check"]["output"]]["rows"][0][-1] = "999"
    with pytest.raises(ValueError):
        Lesson.model_validate(lesson)


def test_settings_and_schema():
    opts = DocGenOptions(detail="standard", export_docx=True, public_image_terms="private",
                         visual_manifest="private", include_mistakes=False)
    assert "private" not in str(opts.public_settings())
    restored = DocGenOptions.restore(opts.public_settings())
    assert restored.export_docx and restored.detail == "standard" and not restored.include_mistakes
    assert "code" in writing_schema("Python loops")["properties"]
    assert "code" not in writing_schema("Python loops", False)["properties"]


def test_complete_guide_selected_sections():
    opts, analysis = day_six()
    validate_lessons(analysis, opts)
    assert len(analysis.topic_explanations) == 13
    assert not analysis.glossary and not opts.include_exercises
    blocks = build_manuscript("Day six", "", analysis, [], opts)
    assert sum(k == "code" for k,v in blocks) == 1
    assert {v for k, v in blocks if k == "h3"} == {"Practical example"}
    from echonote.narrative import check_prose
    for t in analysis.topic_explanations:
        check_prose(t.paragraphs)
        assert sum(len(p.split()) for p in t.paragraphs) >= 110
        assert blocks.index(("paragraph", t.real_example)) < blocks.index(("paragraph", t.expected_result))
    assert sum(str(v).count("A01") for k, v in blocks if k == "table") == 1
    opts.style = DocxStylePreset.TECHNICAL_GUIDE
    assert sum(k == "code" for k,v in build_manuscript("Day six", "", analysis, [], opts)) == 13
    opts.include_code = opts.include_tables = opts.include_mistakes = opts.include_glossary = False
    blocks = build_manuscript("Day six", "", analysis, [], opts)
    assert not any(k in ("code", "table") or v == "Common mistakes" for k,v in blocks)
    analysis.topic_explanations.pop()
    with pytest.raises(ValueError, match="Missing chapters"):
        validate_lessons(analysis, opts)


def test_complete_local_export(tmp_path, monkeypatch):
    from PySide6.QtWidgets import QApplication
    from docx import Document
    monkeypatch.setenv("QT_QPA_PLATFORM", "offscreen")
    app = QApplication.instance() or QApplication([])
    opts, analysis = day_six()
    def offline(*args, **kwargs):
        pytest.fail("disabled web images still requested")
    monkeypatch.setattr("echonote.visual_sources.configured_visuals", offline)
    now = datetime.now()
    rec = MeetingStorage().save_final_meeting(draft_folder=None, started_at=now,
        ended_at=now, segments=[], analysis=analysis, custom_root=str(tmp_path),
        outputs=["explanation"], doc_options=opts)
    pdf = Path(rec.explanation_path)
    assert pdf.read_bytes().startswith(b"%PDF")
    word = Document(pdf.with_suffix(".docx"))
    assert len(word.inline_shapes) == 13 and 0 < len(word.tables) < 13
    assert app is not None

def test_reject_fragmented_prose_and_generic_figures():
    from echonote.narrative import generic_flow, check_prose
    assert generic_flow(["Identify the input", "Apply the transformation", "Verify the output"], [])
    assert not generic_flow(["Batch A", "Four accepted orders"], [])
    with pytest.raises(ValueError):
        check_prose(["A queue stores jobs.", "First in, first out."])
    with pytest.raises(ValueError):
        check_prose(["This repeats the same introductory sentence. " * 6] * 3)


def test_all_reference_chapters_meet_reading_requirements():
    from echonote.narrative import check_prose, paragraphs
    opts = DocGenOptions(style=DocxStylePreset.COMPLETE)
    for entry in [*_catalog(), *modeling_catalog()]:
        guide = Guide(outline=Outline(title="Sample", summary="Example", overview="Overview",
            subjects=[Subject(title=entry["title"], sections=[1])]),
            lessons=[Lesson.model_validate(entry["lesson"])], notes=[])
        mapped = map_validated_guide(guide, opts, guide_preferences(opts), "catalog")
        check_prose(paragraphs(mapped.topic_explanations[0]))


def test_instructor_prose_does_not_refer_back_to_meeting():
    from echonote.narrative import check_prose
    with pytest.raises(ValueError, match="references"):
        check_prose(["According to the passages, the current method is easier.", "A second sentence."])


def test_aperture_ratio_and_depth_of_field():
    from fractions import Fraction
    from echonote.query_study import modeling_lessons
    assert not modeling_lessons("Adjust the aperture of the industrial sieve.")
    for text in ("Camera lens at f/4 and f/8", "The photographer discussed depth of field.",
                 "Opening up the lens by two f-stops"):
        [(_, lesson)] = modeling_lessons(text)
        table = lesson.example.tables[0]
        areas = []
        for stop, expression, percent in table.rows:
            denominator = int(stop.split("/")[1])
            diameter = Fraction(48, denominator)
            assert expression == f"48 / {denominator} = {diameter} mm"
            areas.append(diameter**2)
            assert Fraction(percent.rstrip("%")) == 100 * areas[-1] / areas[0]
        assert areas[0] / areas[1] == Fraction(1, 50) / Fraction(1, 200) == 4
        assert "narrowing the light cone" in lesson.mechanism
        assert "need not double" in lesson.mechanism
