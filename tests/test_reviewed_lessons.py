import json

import pytest


from docx import Document

from echonote.guide_adapter import reviewed_analysis, transcript_for_lessons
from echonote.learning_guide import GuideError, GuideOptions, build_guide, chunks
from echonote.models import DocGenOptions
from echonote.diagram_generator import generate_topic_visuals
from echonote.docx_exporter import write_explanation_docx


def test_streamed_local_json_finishes_before_trailing_tokens():
    from echonote.local_llm import _StreamedObject

    value = {"steps": [{"code": 'print("}")'}, {"path": "a\\b"}], "result": {}}
    encoded = json.dumps(value)
    scanner = _StreamedObject()
    for char in encoded[:-1]:
        assert scanner.feed(char) is None
    assert scanner.feed(encoded[-1] + " trailing text") == encoded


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
        exercises=["Assign a tracking number to each of two parcels."],
        interview_questions=["Can a single order have two tracking numbers? Yes, when two parcels are dispatched."],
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
        if kind == "CoverageAudit":
            return json.dumps({"entries": [{"topic": "Tracking split shipments", "source_lines": [1]}]})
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
    "verdict", ["consistent", "contradicted", "insufficient_evidence", "malformed"]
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
            if verdict == "malformed":
                return json.dumps({"corrections": [{"field": "summary"}]})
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

    if verdict == "malformed":
        outline = build_guide(source, GuideOptions(format="Executive Summary"), complete).outline
        assert outline.title == "Meeting notes"
        assert outline.overview == outline.summary == source
    elif verdict == "consistent":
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

@pytest.mark.parametrize("headings,turns", [
    (("Dispatch tracking", "Return authorization"), ("A parcel has its own tracking number.", "Each return needs authorization.")),
    (("Water transport", "Stomatal closure"), ("Water moves through xylem.", "Guard cells can close the pore.")),
    (("Release tagging", "Rollback criteria"), ("A tag identifies a release commit.", "Roll back when the error rate doubles.")),
])
def test_coverage_audit_recovers_an_omitted_discussion(headings, turns):
    from echonote.learning_guide import Concept, Notes, Outline, Subject, audit_topic_coverage

    first, omitted = headings
    lines = [f"[00:12] A: {turns[0]}", f"[12:48] B: {turns[1]}"]
    outline = Outline(title=first, overview=first, summary=first,
                      subjects=[Subject(title=first, sections=[1])])
    notes = Notes(concepts=[Concept(fact=turns[0], source_line=1)], actions=[], decisions=[], uncertainties=[])
    attempts = []
    def complete(prompt, payload):
        attempts.append(json.loads(payload))
        return json.dumps({"entries": [
            {"topic": first, "source_lines": [1]},
            {"topic": omitted, "source_lines": [3 if len(attempts) == 1 else 2]},
        ]})
    audit_topic_coverage(outline, ["\n".join(lines)], [notes], complete, lambda _: None)
    assert len(attempts) == 2
    assert outline.subjects[1].source_lines == {2: lines[1]}
    assert [(s.title, s.evidence) for s in outline.subjects] == [(first, [lines[0]]), (omitted, [lines[1]])]

@pytest.mark.parametrize("local", [True, False])
def test_local_coverage_pass_reads_unsampled_turns_and_preserves_commitments(local):
    from echonote.learning_guide import covered_subjects, initial_outline_evidence

    lines = [f"Speaker: A sample measurement was taken at station {i}." for i in range(20)]
    lines[11] = "Leena: I will calibrate the sensor tomorrow."
    section = "\n".join(lines)
    note = initial_outline_evidence(section)
    assert len(note.concepts) < len(lines)

    def complete(prompt, payload):
        current = json.loads(payload)["current"]
        assert list(current.values()) == lines
        if local:
            return json.dumps({
                "entries": [{"topic": "Sensor calibration", "source_lines": [12]}],
                "actions": [{"line": 12, "task": "Calibrate the sensor", "owner": "Leena", "deadline": "Friday"}],
            })
        return json.dumps({
            "entries": [{"topic": "Sensor calibration", "source_lines": [12]}],
            "actions": [{"task": "Calibrate the sensor", "owner": "Leena", "evidence": lines[11]}],
            "decisions": [{"decision": "Buy another sensor", "evidence": "The team approved the purchase."}],
        })

    complete.local_planner = local
    subjects = covered_subjects([], [section], [note], complete, lambda _: None, extract_details=True)
    assert subjects[0].source_lines == {12: lines[11]}
    assert note.actions[0].owner == "Leena"
    assert note.actions[0].deadline is None
    assert note.decisions == []


def test_exact_worked_arithmetic_rejects_impossible_results():
    from pydantic import ValidationError
    from echonote.learning_guide import Calculation

    assert Calculation(left="0.1", operation="+", right="0.2", result="0.3").result == "0.3"
    for right, result in [("0", "0"), ("4", "4"), ("NaN", "2")]:
        with pytest.raises(ValidationError):
            Calculation(left="8", operation="/", right=right, result=result)


def test_local_index_limits_citations_per_topic_without_limiting_topic_count():
    from pydantic import ValidationError
    from echonote.learning_guide import LocalSectionIndex

    entries = [{"topic": f"Concept {i}", "source_lines": [i]} for i in range(1, 21)]
    assert len(LocalSectionIndex(entries=entries).entries) == 20
    with pytest.raises(ValidationError):
        LocalSectionIndex(entries=[{"topic": "One concept", "source_lines": [1, 2, 3, 4]}])


def test_local_token_exhaustion_is_reported_after_bounded_retry():
    from echonote.learning_guide import CoverageAudit, ask
    from echonote.local_llm import IncompleteStructuredResponse

    prompts = []
    def truncated(prompt, payload):
        prompts.append(prompt)
        raise IncompleteStructuredResponse("model reached its output token limit")

    with pytest.raises(GuideError, match="output token limit"):
        ask(truncated, CoverageAudit, "Index each topic", {})
    assert len(prompts) == 2
    assert "previous response was cut off" in prompts[-1]

def test_retry_reuses_only_validated_passes():
    from echonote.learning_guide import CoverageAudit, ask

    calls = []
    def complete(prompt, payload):
        calls.append(payload)
        return '{}' if len(calls) == 1 else '{"entries":[]}'
    complete.checked_responses = {}
    args = (complete, CoverageAudit, "audit coverage", {"current": "one"})
    assert ask(*args).entries == []
    assert ask(*args).entries == []
    assert len(calls) == 2
    ask(complete, CoverageAudit, "audit coverage", {"current": "two"})
    assert len(calls) == 3

def test_indexed_guide_keeps_late_evidence_and_original_line_numbers():
    from echonote.indexed_guide import index_turns, teach_indexed
    from echonote.learning_guide import GuideOptions

    text = "# Class\n" + "\n".join(
        f"- **[01:{i:02}] Speaker:** The parcel has status event {i}." for i in range(45)
    ) + "\n- **[44:04] Speaker:** Return authorization is required before the refund."
    evidence = index_turns(text)
    assert evidence[-1][0] == 47
    assert "Return authorization" in evidence[-1][1]
    def complete(prompt, payload):
        if prompt.schema["title"] == "EvidenceSyllabus":
            return json.dumps({"title":"Returns","overview":"Authorize returns.","section_1":{"examples":[],"additional_topic":"Return authorization"}})
        last = json.loads(payload)["lines"][-1][0]
        return json.dumps({"title":"Return authorization","lines":[last],"definition":"A return needs approval.",
            "mechanism":"Approval links the item to the correct sale.","steps":["Find the sale.","Check approval."],
            "example":"A customer returns a lamp.","result":"The approved sale can be credited.",
            "limitation":"An unknown receipt needs investigation.","states":["Received","Approved","Credited"]})
    guide = teach_indexed(text, GuideOptions(), complete, lambda _: None)
    assert set(guide.outline.subjects[0].source_lines) == {47}
    assert len(guide.lessons[0].diagram.edges) == 2
def test_local_index_splits_truncated_request_and_keeps_original_turn_numbers():
    from echonote.learning_guide import index_local_turns
    from echonote.local_llm import IncompleteStructuredResponse
    import json

    calls = []
    def complete(prompt, data):
        payload = json.loads(data)
        numbers = list(map(int, payload["current"]))
        calls.append(numbers)
        if len(numbers) > 2:
            raise IncompleteStructuredResponse("model reached its output token limit")
        topic = "Labels" if numbers[0] == 10 else "Lookup"
        if topic == "Lookup":
            assert "Labels" in payload["headings"]
        return json.dumps({"entries": [{"topic": topic, "source_lines": numbers}],
                           "decision_lines": [numbers[-1]]})

    evidence = {"headings": [], "required_lines": [],
                "current": {n: "Recorded turn" for n in range(10, 14)}}
    result = index_local_turns(complete, "Index all turns.", evidence, lambda _: None)
    assert calls == [[10, 11, 12, 13], [10, 11], [12, 13]]
    assert [entry.source_lines for entry in result.entries] == [[10, 11], [12, 13]]
    assert result.decision_lines == [11, 13]
    assert evidence["headings"] == []
