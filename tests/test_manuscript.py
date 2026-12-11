from pathlib import Path
import json

from echonote.visual_sources import configured_visuals
from echonote.models import TopicExplanation


def test_visual_requests_use_only_explicit_reference_mapping(tmp_path, monkeypatch):
    import requests
    from PySide6.QtGui import QImage, QColor
    subject = TopicExplanation("Private topic", "", "Meaning", "Mechanism", "Example")
    def offline(*args, **kwargs):
        raise AssertionError("unexpected remote reference request")
    monkeypatch.setattr(requests, "get", offline)
    monkeypatch.delenv("ECHONOTE_VISUAL_MANIFEST", raising=False)
    assert configured_visuals([subject], tmp_path, None) == {}
    image = QImage(400, 200, QImage.Format.Format_RGB32)
    image.fill(QColor("navy"))
    for n in range(400):
        image.setPixelColor(n,100,QColor("white"))
    assert image.save(str(tmp_path / "interface.png"))
    manifest = tmp_path / "references.json"
    manifest.write_text(json.dumps({subject.topic: {
        "kind": "screenshot", "path": "interface.png",
        "source": "User-supplied reference", "caption": "A specific interaction",
    }}))
    monkeypatch.setenv("ECHONOTE_VISUAL_MANIFEST", str(manifest))
    result = configured_visuals([subject], tmp_path, None)
    artifact, _, caption = result[0]
    assert artifact.exists() and "User-supplied reference" in caption
    assert QImage(str(artifact)).width() == 400
    assert configured_visuals([subject], tmp_path, None) == result


def test_extra_worked_tables_and_code_survive_both_editable_outputs(tmp_path):
    from docx import Document
    from echonote.manuscript import build_manuscript, write_markdown, render_word
    from echonote.models import CodeExampleSpec, DocGenOptions, MeetingAnalysis
    topic = TopicExplanation("Set union", "", "Combine members", "Keep distinct values", "Two sets")
    topic.worked_tables = [dict(title=name, columns=["Member"], rows=[[value]])
                           for name, value in [("Left", "a"), ("Right", "b"), ("Union", "a and b")]]
    topic.code_examples = [CodeExampleSpec("Union", "Python", "a | b", "Combine two sets")]
    analysis = MeetingAnalysis("Sets", "sets", "Set operations", [], [], [], [], [], "Test")
    analysis.topic_explanations = [topic]
    blocks = build_manuscript("Sets", "", analysis, [], DocGenOptions())
    write_markdown(tmp_path / "guide.md", blocks)
    render_word(tmp_path / "guide.docx", blocks)
    doc = Document(tmp_path / "guide.docx")
    assert [t.cell(1,0).text for t in doc.tables] == ["a", "b", "a and b"]
    assert any(p.text == "a | b" for p in doc.paragraphs)
    md = (tmp_path / "guide.md").read_text("utf8")
    assert "a | b" in md and "| a and b |" in md

def test_join_checker_catches_missing_duplicate_and_unmatched_rows():
    import pytest
    from echonote.learning_guide import JoinCheck, Table
    left = Table(title="Orders", columns=["id"], rows=[["1"], ["2"]])
    right = Table(title="Shipments", columns=["id"], rows=[["1"], ["1"], ["3"]])
    matches = [["1", "1"], ["1", "1"]]
    for kind, rows in {
        "inner": matches,
        "left": matches + [["2", "NULL"]],
        "right": matches + [["NULL", "3"]],
        "full": matches + [["2", "NULL"], ["NULL", "3"]],
        "left_anti": [["2", "NULL"]],
        "right_anti": [["NULL", "3"]],
    }.items():
        check = JoinCheck(kind=kind, left=0, right=1, output=2, keys=[["id","id"]],
                          projection=["left.id","right.id"])
        output = Table(title="Result", columns=["Order", "Shipment"], rows=rows)
        check.verify([left, right, output])
        with pytest.raises(ValueError, match="disagrees"):
            check.verify([left, right, output.model_copy(update={"rows": rows + [rows[0]]})])
def test_encrypted_checkpoints_isolate_model_source_and_expire(tmp_path):
    import sqlite3
    import sys
    import pytest
    from echonote.guide_checkpoints import GuideCheckpoints

    if sys.platform != "win32":
        pytest.skip("Windows per-user data protection")
    current = GuideCheckpoints(tmp_path, b"meeting-a/model-a")
    current.put(b"lesson", "sample stage text")
    assert current.get(b"lesson") == "sample stage text"
    assert current.get(b"other prompt") is None
    assert GuideCheckpoints(tmp_path, b"meeting-b/model-a").get(b"lesson") is None
    assert GuideCheckpoints(tmp_path, b"meeting-a/model-b").get(b"lesson") is None
    with sqlite3.connect(current.file) as db:
        assert b"sample stage text" not in db.execute("SELECT body FROM stage").fetchone()[0]
        db.execute("UPDATE stage SET created=0")
    assert current.get(b"lesson") is None


def test_generated_color_noise_is_rejected(tmp_path):
    import random
    import pytest
    from PySide6.QtGui import QImage
    from echonote.visual_sources import _image

    rng = random.Random(2137)
    tile = QImage(128, 128, QImage.Format.Format_RGB32)
    for y in range(128):
        for x in range(128):
            tile.setPixel(x, y, 0xff000000 | rng.getrandbits(24))
    sample = tmp_path / "noise.png"
    assert tile.scaled(512, 512).save(str(sample))
    with pytest.raises(ValueError, match="unstructured noise"):
        _image(sample.read_bytes(), tmp_path / "figure.png", generated=True)


def test_legacy_image_flag_does_not_transmit_private_topic(tmp_path, monkeypatch):
    import requests
    from echonote.diagram_generator import generate_topic_visuals
    from echonote.models import DiagramEdge, DiagramNode, DiagramSpec

    calls = []
    def unexpected(url, **kwargs):
        calls.append(url)
        raise requests.ConnectionError()

    monkeypatch.setattr(requests, "get", unexpected)
    topic = TopicExplanation("Confidential project name", "", "Two steps", "First to second", "Sample",
                             diagram_spec=DiagramSpec("process", "Sequence", "Step order",
                             [DiagramNode("a", "First"), DiagramNode("b", "Second")],
                             [DiagramEdge("a", "b", "precedes")]))
    generate_topic_visuals(tmp_path, "Private meeting", [topic], fetch_web_images=True)
    assert not calls


def test_pdf_inspector_detects_lost_text_under_intact_headings(tmp_path):
    import pytest
    from PySide6.QtWidgets import QApplication
    from echonote.manuscript import inspect_exports, render_word
    from echonote.pdf_exporter import render_pdf

    app = QApplication.instance() or QApplication([])
    blocks = [("h1", "Sandstone"), ("paragraph", "Minerals cement sand\u200b grains together.")]
    word = tmp_path / "guide.docx"
    pdf = tmp_path / "guide.pdf"
    render_word(word, blocks)
    render_pdf(pdf, "Sandstone", blocks[:1])
    with pytest.raises(ValueError, match="PDF text is incomplete"):
        inspect_exports(pdf, word, blocks)
    render_pdf(pdf, "Sandstone", blocks)
    inspect_exports(pdf, word, blocks)


def test_learning_manuscript_excludes_internal_evidence_even_when_enabled():
    from echonote.manuscript import build_manuscript
    from echonote.models import DocGenOptions, MeetingAnalysis
    topic = TopicExplanation("Sorting", "05:15 - 31:07", "Arrange rows.", "Compare keys.", "A, B",
                             meeting_facts=["[05:28] A private transcript line"])
    analysis = MeetingAnalysis("Class", "class", "", [], [], [], [], [], "local",
                               topic_explanations=[topic], stt_repairs=["Private correction"])
    content = repr(build_manuscript("Class", "", analysis, [], DocGenOptions(include_source_refs=True)))
    assert all(value not in content for value in ("Meeting evidence", "05:15", "Private correction", "05:28"))
    assert "Compare keys." in content


def test_product_figure_requests_are_fixed_and_private_text_stays_local(tmp_path, monkeypatch):
    from echonote import visual_sources
    topic = TopicExplanation("Merge orders with a product lookup", "", "Private example", "", "")
    requests = []
    class Response:
        def __init__(self, payload):
            self.payload = payload
        def __enter__(self):
            return self
        def __exit__(self, *args):
            pass
        def raise_for_status(self):
            pass
        def iter_content(self, _):
            yield self.payload
    def get(url, **kwargs):
        requests.append(url)
        if url.endswith(".png"):
            return Response(b"image")
        return Response(b'<img src="media/merge-queries-overview/merge-window-one-column-sample.png">')
    monkeypatch.setattr(visual_sources.requests,"get",get)
    monkeypatch.setattr(visual_sources,"_image",lambda raw,path: path.write_bytes(raw))
    result = configured_visuals([topic],tmp_path,None)
    assert len(requests) == 2 and all("Private" not in url for url in requests)
    assert result[0][0].read_bytes() == b"image" and "Microsoft Learn" in result[0][2]

def test_open_topic_search_sends_only_public_name_and_falls_back_locally(tmp_path, monkeypatch):
    from echonote import visual_sources
    subject = TopicExplanation("Solar cell efficiency for PrivateClient", "", "Meaning", "Mechanism", "Example",
                               illustration_brief="Draw incoming light striking a solar cell.")
    calls = []
    def retrieve(entry, base, path, cancel):
        calls.append(entry)
        if entry["kind"] == "commons":
            assert entry["public_query"] == "Solar cell"
            raise ValueError("No matching reusable Commons image")
        path.write_bytes(b"local image")
        return "Locally generated"
    monkeypatch.setattr(visual_sources, "_retrieve", retrieve)
    result = configured_visuals([subject], tmp_path, None)
    assert [c["kind"] for c in calls] == ["commons", "local_illustration"]
    assert result[0][0].read_bytes() == b"local image"


def test_worked_record_figure_uses_literal_data_and_highlights_changes(tmp_path):
    from echonote.concept_figure import draw_example_tables
    from PySide6.QtWidgets import QApplication
    from PySide6.QtGui import QImage
    app = QApplication.instance() or QApplication([])
    tables = [{"title": "Before", "columns": ["State"], "rows": [["open"]]},
              {"title": "After", "columns": ["State"], "rows": [["closed"]]}]
    path = tmp_path / "transition.png"
    assert draw_example_tables(path, tables)
    image = QImage(str(path))
    assert any(image.pixelColor(x,y).name() == "#ffe4a8" for x in range(10,image.width(),10)
               for y in range(10,image.height(),5))
    tables[-1]["rows"] = [["too", "many"]]
    assert not draw_example_tables(path, tables)
    assert app is not None


def test_unconfigured_keyword_cannot_choose_a_reference_image(tmp_path, monkeypatch):
    import echonote.visual_sources as visuals
    monkeypatch.setattr(visuals, "_retrieve", lambda *a: (_ for _ in ()).throw(AssertionError("unexpected request")))
    topic = TopicExplanation("Photosynthesis", "", "Light reactions", "Plants capture light", "")
    assert visuals.configured_visuals([topic], tmp_path, None) == {}


def test_visual_metadata_requires_more_than_the_subject_name():
    from echonote.visual_sources import _matches_visual_requirement
    brief = "Show incoming light striking the cell surface"
    assert not _matches_visual_requirement(brief, "solar cell", "Solar cell", "A company logo")
    assert _matches_visual_requirement(brief, "solar cell", "Solar cell", "Incoming light at the cell surface")
