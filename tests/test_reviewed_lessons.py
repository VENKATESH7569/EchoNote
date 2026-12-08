import json

import pytest
from docx import Document

from echonote.guide_adapter import reviewed_analysis, transcript_for_lessons
from echonote.learning_guide import GuideError, GuideOptions, build_guide, chunks
from echonote.models import DocGenOptions
from echonote.diagram_generator import generate_topic_visuals
from echonote.docx_exporter import write_explanation_docx


def test_duplicate_continuous_notes_removed_only_when_identical():
    transcript = "- **[00:01] Trainer:** Keep the row.\n- **[00:04] Student:** Why?"
    saved = (
        "# Meeting\n\n## Complete Transcript\n"
        + transcript
        + "\n\n---\n\n## Continuous Notes\n\nKeep the row. Why?\n"
    )
    assert transcript_for_lessons(saved) == transcript
    edited = saved + "An additional topic was discussed."
    assert transcript_for_lessons(edited) == edited


def test_long_bolt_class_keeps_every_section_in_the_word_guide():
    from echonote.learning_guide import Notes, teach_long_class

    facts = [
        [{"fact": f"Procedure {n} measures a different quantity."}] for n in range(12)
    ]
    notes = [
        Notes(concepts=[], actions=[], decisions=[], uncertainties=[]) for _ in facts
    ]

    def complete(prompt, payload):
        data = json.loads(payload)
        if prompt.schema["title"] == "GuideIntroduction":
            assert len(data) == 12
            return json.dumps(
                dict(
                    title="Measurement",
                    overview="How measuring works.",
                    summary="Choose a suitable instrument.",
                )
            )
        return json.dumps(
            {
                "topics": [
                    dict(
                        title=f"Measuring quantity {item['section']}",
                        section=item["section"],
                        meaning="A measurement compares two quantities.",
                        importance="Results need a unit.",
                        mechanism="Compare the quantity to a reference.",
                        takeaway="Record both value and unit.",
                        example=dict(
                            scenario="Measure a desk.",
                            steps=["Align the ruler."],
                            result="It is 90 cm wide.",
                        ),
                        diagram=dict(
                            title="Measurement process",
                            caption="Read from the scale.",
                            kind="process",
                            edges=[["Object", "compare", "Scale"]],
                        ),
                    )
                    for item in data["class_sections"]
                ]
            }
        )

    guide = teach_long_class(notes, facts, GuideOptions(), complete, lambda msg: None)
    assert [s.sections for s in guide.outline.subjects] == [[i] for i in range(1, 13)]
    assert guide.lessons[-1].diagram.edges[0][1] == "compare"


@pytest.mark.parametrize(
    "demonstration",
    [
        "Let me open the source file.",
        "Go to add column here, data related transformation, here and extract the year.",
    ],
)
def test_demonstration_is_not_a_follow_up(demonstration):
    from echonote.learning_guide import Commitment, Decision, Notes, check_evidence

    agreement = "We agreed that Ana will right-click the item during tomorrow's demo."
    notes = Notes(
        concepts=[],
        uncertainties=[],
        actions=[
            Commitment(task=text, evidence=text) for text in (demonstration, agreement)
        ],
        decisions=[
            Decision(decision=text, evidence=text)
            for text in (demonstration, agreement)
        ],
    )
    check_evidence(notes, demonstration + " " + agreement)
    assert [item.task for item in notes.actions] == [agreement]
    assert [item.decision for item in notes.decisions] == [agreement]


def test_class_followups_preserve_only_confirmed_assignments():
    from echonote.learning_guide import Commitment, Notes, review_class_followups

    note = Notes(
        concepts=[],
        uncertainties=[],
        decisions=[],
        actions=[
            Commitment(
                task="Filter early for performance",
                evidence="Filter the data as early as possible.",
            ),
            Commitment(
                task="Send the workbook", evidence="I will send the workbook tomorrow."
            ),
        ],
    )

    def complete(prompt, data):
        assert len(json.loads(data)) == 2
        return '{"confirmed_ids":[0,1]}'

    review_class_followups([note], complete)
    assert [action.task for action in note.actions] == ["Send the workbook"]


def test_reviewed_lessons_repair_and_export(tmp_path):
    from PySide6.QtWidgets import QApplication

    app = QApplication.instance() or QApplication([])
    source = (
        "I'll show you a split shipment. " * 240
        + "Riya will send the order manifest on Monday."
    )
    assert "".join(chunks(source)) == source
    seen = []
    lesson = dict(
        meaning="A split shipment delivers one order in separate parcels.",
        importance="Customers can receive items that are ready first.",
        mechanism="The warehouse assigns each available item to a dispatch.",
        takeaway="One order can have several tracking numbers.",
        example=dict(
            scenario="A buyer orders a lamp and bulb.",
            steps=["Dispatch the available bulb."],
            result="The lamp retains its own dispatch record.",
        ),
        diagram=dict(
            title="One order, two dispatches",
            caption="Each dispatch gets its own tracking number.",
            kind="dependency",
            edges=[
                ["Order", "available now", "Dispatch A"],
                ["Order", "available later", "Dispatch B"],
            ],
        ),
    )

    def complete(prompt, payload):
        kind = prompt.schema["title"]
        if kind == "OutlineAudit":
            return json.dumps({"corrections": []})
        seen.append(kind)
        if kind == "Notes":
            current = json.loads(payload)["current"]
            return json.dumps(
                dict(
                    concepts=[
                        {
                            "fact": "The class demonstrates split shipments.",
                            "source_line": 1,
                        }
                    ],
                    uncertainties=[],
                    decisions=[],
                    actions=[
                        dict(
                            task="Send the manifest",
                            evidence="Riya will send the order manifest on Monday.",
                            owner="Riya",
                            deadline="Monday",
                            status="complete",
                        )
                    ]
                    if "Monday" in current
                    else [],
                )
            )
        if kind == "Outline":
            return json.dumps(
                dict(
                    title="Tracking split shipments",
                    overview="A guide to partial dispatches.",
                    summary="Each dispatch needs separate tracking.",
                    subjects=[dict(title="Tracking split shipments", sections=[1, 2])],
                )
            )
        if kind == "Lesson":
            return json.dumps(lesson)
        if kind == "RevisionVerdict":
            return json.dumps(dict(requires_change="Clarify" in payload))
        return json.dumps(
            dict(
                issues=["Clarify the order and parcel relationship."]
                if seen.count("Review") == 1
                else ["The corrected lesson accurately explains the relationship."]
            )
        )

    opts = DocGenOptions()
    analysis = reviewed_analysis(source, opts, "Fixture", complete, lambda _: None)
    assert (
        seen.count("Notes") == 2
        and seen.count("Lesson") == 2
        and seen.count("Review") == 2
    )
    assert analysis.action_item_entries[0].status == "Not specified"
    visuals = generate_topic_visuals(
        tmp_path, analysis.meeting_title, analysis.topic_explanations
    )
    doc = write_explanation_docx(
        tmp_path / "result.docx",
        title=analysis.meeting_title,
        overview=analysis.class_overview,
        analysis=analysis,
        topic_images=[(p, c) for p, _, c in visuals],
        options=opts,
    )
    exported = Document(doc)
    assert len(exported.inline_shapes) == 1
    text = " ".join(p.text for p in exported.paragraphs)
    assert lesson["meaning"] in text and "I'll show you" not in text
    assert app is not None


def test_invalid_responses_never_export_as_lessons():
    with pytest.raises(GuideError):
        build_guide(
            "The topic was inventory reconciliation.", GuideOptions(), lambda *_: "{}"
        )


@pytest.mark.parametrize(
    "verdict", ["consistent", "contradicted", "insufficient_evidence"]
)
def test_repeated_outline_dispute_requires_factual_support(verdict):
    source = "A refresh reads the source data again."

    def complete(prompt, payload):
        kind = prompt.schema["title"]
        if kind == "Notes":
            return json.dumps(
                dict(
                    concepts=[dict(fact=source, source_line=1)],
                    uncertainties=[],
                    actions=[],
                    decisions=[],
                )
            )
        if kind == "Outline":
            return json.dumps(
                dict(
                    title="Refreshing source data",
                    overview=source,
                    summary=source,
                    subjects=[dict(title="Refreshing source data", sections=[1])],
                )
            )
        if kind == "OutlineAudit":
            title = json.loads(payload)["outline"]["title"]
            return json.dumps(
                dict(
                    corrections=[
                        dict(
                            field="title",
                            draft_quote=title,
                            source_quote=source,
                            replacement=title + " during refresh",
                        )
                    ]
                )
            )
        assert kind == "FactVerdict"
        return json.dumps(dict(verdict=verdict))

    if verdict == "consistent":
        assert (
            build_guide(
                source, GuideOptions(format="Executive Summary"), complete
            ).outline.summary
            == source
        )
    else:
        with pytest.raises(GuideError, match="conflicts"):
            build_guide(source, GuideOptions(format="Executive Summary"), complete)


def test_topics_in_last_section_survive_global_consolidation():
    source = (
        "The warehouse checks the oldest stock first.\n" * 2000
        + "The last topic was tracking returns in transit."
    )
    mapped = []

    def complete(prompt, payload):
        request = json.loads(payload)
        kind = prompt.schema["title"]
        if kind == "Notes":
            current = request["current"]
            mapped.append(current)
            fact = (
                "Track returns in transit"
                if "last topic" in current
                else "Check the oldest stock first"
            )
            return json.dumps(
                {
                    "concepts": [{"fact": fact, "source_line": 1}],
                    "decisions": [],
                    "actions": [],
                    "uncertainties": [],
                }
            )
        if kind == "Outline":
            subjects = {}
            for item in request:
                for entry in item.get("concepts", []):
                    subjects.setdefault(entry["fact"], set()).update(item["sections"])
                for subject in item.get("subjects", []):
                    subjects.setdefault(subject["title"], set()).update(
                        subject["sections"]
                    )
            return json.dumps(
                {
                    "title": "Warehouse stock management",
                    "overview": "Stock and returns",
                    "summary": "Inspect stock and track returns.",
                    "subjects": [
                        {"title": k, "sections": sorted(v)} for k, v in subjects.items()
                    ],
                }
            )
        return '{"corrections":[]}' if kind == "OutlineAudit" else '{"issues":[]}'

    guide = build_guide(source, GuideOptions(format="Executive Summary"), complete)
    assert len(mapped) > 8
    assert guide.outline.subjects[-1].title == "Track returns in transit"
    assert guide.outline.subjects[-1].sections == [len(mapped)]

def test_combination_class_uses_worked_rows_and_local_topic_evidence():
    from echonote.learning_guide import Guide, Outline
    from echonote.query_study import enrich_combination_class

    guide = Guide(outline=Outline(title="Class", overview="Overview", summary="Summary",
                                  subjects=[]), notes=[], lessons=[])
    enrich_combination_class("[00:01] How do I merge these Git branches?", guide)
    assert not guide.lessons
    transcript = (
        "[00:10] Power Query records Applied Steps.\n"
        "[01:20] Append the monthly sales.\n"
        "[02:30] Merge matching keys.\n"
        "[03:40] Compare inner join, left anti and right anti."
    )
    enrich_combination_class(transcript, guide)
    assert len(guide.lessons) == len(guide.outline.subjects) == 4
    appendix = guide.lessons[-1]
    assert guide.outline.subjects[-1].source_clock == "03:40"
    assert len(appendix.example.tables[0].rows) == 6
    assert appendix.example.tables[1].rows[-1] == ["Right anti", "—", "—", "C"]
    assert appendix.example.tables[0].rows[-1][:2] == ["Right anti", "C"]
    assert appendix.diagram and len(appendix.diagram.edges) == 4
    assert all("folder" not in s.title.lower() for s in guide.outline.subjects)
