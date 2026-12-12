from types import SimpleNamespace
import json
from concurrent.futures import CancelledError

import pytest

from echonote.long_recording import teach_recording
from echonote.models import DocGenOptions, MeetingAnalysis, TopicExplanation


def test_incomplete_response_preserves_index_and_marks_unfinished_lesson():
    topics = [TopicExplanation(name, "01:00", "", "", "", source_lines={"1": line})
              for name, line in [("Sorting", "[01:00] Sort these three numbers."),
                                 ("Filtering", "[02:00] Keep only the positive numbers.")]]
    analysis = MeetingAnalysis("Numbers", "numbers", "", [], [], [], [], [], "local", topic_explanations=topics)
    answers = iter([json.dumps(dict(title="Numeric sort", definition="Orders numbers by magnitude.",
                    mechanism="Compare pairs to place smaller values first.", example_tables=[dict(title="Worked values", columns=["Input", "Output"], rows=[["3, 1, 2", "1, 2, 3"]])], example_input="3, 1, 2",
                    example_result="1, 2, 3", limitation="Text uses a different order.",
                    purpose="Find the lowest and highest values.", subtopics=[dict(name="Magnitude", explanation="Compare each pair by its numeric value.")], workflow=["Compare numeric values","Place in ascending order"])), '{"incomplete"'])
    settings = SimpleNamespace(guide_token_limit=400, guide_request_limit=5)
    actual = teach_recording(analysis, DocGenOptions(), settings, "Local test", lambda *args: next(answers),
                             lambda _: None, None, None)
    assert len(actual.topic_explanations) == 2
    assert "1/2" in actual.engine_used
    assert actual.topic_explanations[0].diagram_spec.edges
    assert actual.topic_explanations[1].source_lines == topics[1].source_lines
    assert actual.topic_explanations[1].diagram_spec.diagram_type == "none"
    assert "Draft guide" in actual.class_overview


def test_cancel_long_recording_before_inference():
    analysis = MeetingAnalysis("Numbers", "numbers", "", [], [], [], [], [], "local",
                               topic_explanations=[TopicExplanation("Sort", "", "", "", "")])
    def cancel():
        raise CancelledError()
    with pytest.raises(CancelledError):
        teach_recording(analysis, DocGenOptions(), None, "local", None, lambda _: None, cancel, None)


def test_invalid_draft_retries_within_request_limit():
    topic = TopicExplanation("Sorting", "01:00", "", "", "", source_lines={"1": "[01:00] Sort numbers."})
    analysis = MeetingAnalysis("Numbers", "numbers", "", [], [], [], [], [], "local", topic_explanations=[topic])
    settings = SimpleNamespace(guide_token_limit=400, guide_request_limit=2, guide_retry_limit=2)
    options = DocGenOptions(include_source_refs=False)
    prompts = []

    def complete(prompt, payload, check):
        check()
        prompts.append(str(prompt))
        assert "Sort numbers" in payload
        if len(prompts) == 1:
            return "{}"
        return json.dumps(dict(title="Sorting", definition="Arrange values in order.", mechanism="Compare values.",
                               example_tables=[dict(title="Worked values", columns=["Input", "Output"], rows=[["9, 2", "2, 9"]])], example_input="9, 2", example_result="2, 9", limitation="Order depends on type.",
                               workflow=["Compare values", "Order values"], purpose="Rank values.", subtopics=[dict(name="Ascending order", explanation="Place smaller values before larger values.")]))

    actual = teach_recording(analysis, options, settings, "Local test", complete, lambda _: None, None, None)
    assert len(prompts) == 2 and prompts[0] != prompts[1]
    assert "1/1" in actual.engine_used
    assert not actual.topic_explanations[0].source_lines

def test_power_query_examples_distinguish_copying_rows_and_date_locales():
    from datetime import datetime
    from echonote.query_study import combination_lessons
    passage = "\n".join(["Power Query can append monthly files or merge on product IDs.",
                        "When to use duplicate and when to use reference?",
                        "How do we interpret this date format?"])
    matched = {subject.title: lesson for subject, lesson in combination_lessons(
        passage + "\nChoose a common column. Check the applied steps.")}
    copies = matched["Duplicate a query, reference it, or remove duplicate rows"]
    assert "three rows" in copies.example.result and "two distinct rows" in copies.example.result
    dates = matched["Interpret a text date using its source locale"].example.tables[0]
    for text, british, american in dates.rows:
        assert datetime.strptime(text, "%d/%m/%Y").date().isoformat() == british
        if american == "Conversion error":
            with pytest.raises(ValueError):
                datetime.strptime(text, "%m/%d/%Y")
        else:
            assert datetime.strptime(text, "%m/%d/%Y").date().isoformat() == american

def test_model_indexes_supported_subjects_and_teaches_uncovered_subject():
    rows = ["Power Query can append monthly tables and merge using a common column.",
            "Applied steps produce M code. Change data type, then filter sales.",
            "An index column alone cannot establish a product match.",
            "A custom validation metric measures rejected orders."]
    topic = TopicExplanation("Data operations", "00:40", "", "", "",
                             source_lines={str(i): s for i,s in enumerate(rows)})
    def analysis():
        return MeetingAnalysis("Data", "data", "", [], [], [], [], [], "local", topic_explanations=[topic])
    settings = SimpleNamespace(guide_token_limit=400, guide_request_limit=4, guide_retry_limit=1)
    def select_only(prompt, payload, check):
        assert prompt.schema["title"] == "ChapterCoverage"
        return '{"primary_lesson":1,"additional_subject":""}'
    got = teach_recording(analysis(), DocGenOptions(), settings, "local", select_only, lambda _:None, None, None)
    assert "1/1 chapters completed" in got.engine_used
    assert len(got.topic_explanations) == 1
    def extra(prompt, payload, check):
        if prompt.schema["title"] == "ChapterCoverage":
            return '{"primary_lesson":1,"additional_subject":"Rejected order rate"}'
        if prompt.schema["title"] == "SubjectMatch":
            return '{"lesson":0}'
        assert json.loads(payload)["focus"] == "Rejected order rate"
        return json.dumps(dict(title="Rejected order rate", definition="Share of orders rejected.",
                         mechanism="Divide rejected orders by all submitted orders.", example_tables=[dict(title="Worked values", columns=["Input", "Output"], rows=[["2 of 8", "25 percent"]])], example_input="2 of 8",
                         example_result="25 percent", limitation="Count each order once.",
                         purpose="Track error rates.", subtopics=[dict(name="Denominator", explanation="Use all submitted orders as the denominator.")], workflow=["Count orders","Divide counts"]))
    got = teach_recording(analysis(), DocGenOptions(), settings, "local", extra, lambda _:None, None, None)
    assert got.topic_explanations[-1].expected_result == "25 percent"

def test_modeling_reference_scope_and_excel_sumifs():
    from echonote.query_study import modeling_lessons
    assert not modeling_lessons("Power BI class. In Excel use the SUM function and SUMIFS.")
    assert not modeling_lessons("Use a bridge table to track bridge inspections.")
    references = dict((s.title, lesson) for s, lesson in modeling_lessons(
        "Power BI reports use a calculated column. Compare the DAX measure under different filters."))
    lesson = references["DAX measures, calculated columns and SUM"]
    assert "12 and 15" in lesson.example.result and "27 overall" in lesson.example.result
    assert "VertiPaq" not in " ".join(references)


def test_bare_subtopics_cannot_pass_as_teaching():
    from pydantic import ValidationError
    from echonote.long_recording import SubtopicLesson
    with pytest.raises(ValidationError):
        SubtopicLesson(name="Grouping", explanation="Grouping")


@pytest.mark.parametrize("rejected", [True, False])
def test_review_checkpoint_resumes_at_the_required_stage(rejected):
    topic = TopicExplanation("Parcel arrivals", "", "", "", "", source_lines={"1": "Measure parcel arrivals per hour."})
    def analysis():
        return MeetingAnalysis("Parcels", "parcels", "", [], [], [], [], [], "local", topic_explanations=[topic])

    class Cache(dict):
        put = dict.__setitem__

    cache = Cache(seed=True)
    calls = []
    def write(prompt, payload, check):
        calls.append(str(prompt))
        return json.dumps(dict(title="Parcel arrival rate", definition="The arrival rate describes how many parcels reach the counter over a fixed period. It allows a fair comparison between shifts of different lengths.",
            mechanism="Record the start and finish of the observation window. Divide all parcels received during that window by its length in hours to find an hourly rate.", purpose="A manager can use this rate to plan counter staffing.",
            example_tables=[dict(title="Worked values", columns=["Input", "Output"], rows=[["12 parcels in two hours", "6 parcels per hour"]])], example_input="12 parcels in two hours", example_result="6 parcels per hour",
            limitation="An average hides peaks.", workflow=["Count arrivals", "Divide by hours"],
            subtopics=[dict(name="Observation window", explanation="Use the same observation period for both counts.")]))

    settings = SimpleNamespace(guide_token_limit=500, guide_request_limit=2 if rejected else 1, guide_retry_limit=1)
    first = teach_recording(analysis(), DocGenOptions(), settings, "local", write, lambda _: None, None,
        cache, review=lambda *args: '{"issues":["Specify the time unit."]}')
    assert first.unfinished_lessons == [topic.topic]
    settings.guide_request_limit = 2
    second = teach_recording(analysis(), DocGenOptions(), settings, "local", write, lambda _: None, None,
        cache, review=lambda *args: '{"issues":[]}')
    assert not second.unfinished_lessons
    assert len(calls) == (2 if rejected else 1)
    if rejected:
        assert "Specify the time unit" in calls[-1]


@pytest.mark.parametrize("operation,expected", [
    ("fill_down", [["A"],["A"],["B"]]), ("fill_up", [["A"],["B"],["B"]]),
    ("filter_equals", [["B"]]), ("append", [["A"],["NULL"],["B"],["A"],["NULL"],["B"]])])
def test_example_record_operations_replay(operation, expected):
    from echonote.learning_guide import Table, TableOperation
    source = Table(title="Events", columns=["Group"], rows=[["A"],["NULL"],["B"]])
    output = Table(title="Result", columns=["Group"], rows=expected)
    op = TableOperation(operation=operation, inputs=[0,0] if operation=="append" else [0], output=1,
                        column="Group", value="B")
    op.verify([source, output])
    with pytest.raises(ValueError, match="displayed result"):
        op.verify([source, output.model_copy(update={"rows":[["wrong"]]})])


def test_chapter_decoder_bounds_and_topic_transition_context():
    from echonote.long_recording import teaching_cues, writing_schema

    schema = writing_schema("Print jobs arrive in order.")
    assert "join_check" not in schema["properties"]
    assert "join_check" in writing_schema("Merge on the product key.")["properties"]
    rows = schema["$defs"]["Table"]["properties"]["rows"]
    assert rows["maxItems"] == 4 and rows["items"]["maxItems"] == 6
    cues = teaching_cues(["The next option is priority.", "Urgent jobs move ahead."])
    assert any("priority" in cue and "Urgent jobs" in cue for cue in cues)


def test_result_must_explain_more_than_the_output_table_name():
    from pydantic import ValidationError
    from echonote.long_recording import ChapterDraft

    with pytest.raises(ValidationError, match="table title alone"):
        ChapterDraft(title="Transpose", definition="Exchange rows and columns.",
                     purpose="Change the orientation.", mechanism="Swap the axes.",
                     example_input="One row containing A and B.", example_result="Table B",
                     example_tables=[dict(title="Table B", columns=["Value"], rows=[["A"], ["B"]])],
                     limitation="Transposing also changes the row count.",
                     workflow=["Select the table.", "Transpose the values."],
                     subtopics=[dict(name="Shape", explanation="Two columns become two separate rows.")])


def test_retry_repairs_invalid_field_without_rewriting_valid_example():
    topic = TopicExplanation("Queue", "", "", "", "", source_lines={"1": "Remove the front job."})
    analysis = MeetingAnalysis("Queue", "", "", [], [], [], [], [], "local", topic_explanations=[topic])
    settings = SimpleNamespace(guide_token_limit=500, guide_request_limit=3, guide_retry_limit=2)
    def complete(prompt, data, check):
        if set(prompt.schema["properties"]) == {"subtopics"}:
            assert json.loads(data)["draft"]["example_input"] == "X then Y"
            return json.dumps({"subtopics": [{"name": "Front", "explanation": "The first waiting job leaves before later arrivals."}]})
        return json.dumps(dict(title="Queue", definition="Jobs wait in order.", purpose="Schedule work.",
            mechanism="Remove the oldest job.", limitation="Priorities can change the order.",
            workflow=["Enqueue jobs", "Dequeue the front"], example_input="X then Y", example_result="Y remains.",
            example_tables=[dict(title="Pending", columns=["Job"], rows=[["Y"]])],
            subtopics=[dict(name="Front", explanation="First.")]))
    got = teach_recording(analysis, DocGenOptions(), settings, "local", complete, lambda _: None, None, None)
    assert not got.unfinished_lessons
    assert got.topic_explanations[0].expected_result == "Y remains."


def test_column_concatenation_does_not_select_table_join_lesson():
    from echonote.indexed_guide import explicit_reference_matches

    def matches(text):
        return {title for _, title, _, _ in explicit_reference_matches([(1, text)])}

    title = "Merge orders with a product lookup"
    assert title not in matches("On this table merge the columns with a comma delimiter.")
    assert title in matches("Merge the second table on its product ID.")


def test_resolve_example_pointer_uses_displayed_values_without_changing_source():
    from echonote.long_recording import ChapterDraft
    raw = {"example_input": "example_tables", "example_result": "Only B remains.",
           "example_tables": [dict(title="Waiting", columns=["Job"], rows=[["A"], ["B"]]),
                              dict(title="After dispatch", columns=["Job"], rows=[["B"]])]}
    resolved = ChapterDraft.resolve_table_pointer(raw)
    assert resolved["example_input"] == "Waiting. Job = A. Job = B."
    assert resolved["example_result"] == raw["example_result"]
    assert raw["example_input"] == "example_tables"
def test_corrected_saved_transcript_keeps_explanation_only_route(monkeypatch, tmp_path):
    from dataclasses import replace
    from echonote import summarizer
    from echonote.models import EchoNoteSettings, LlmBackendMode, LocalLlmPreset, TranscriptSegment

    model = tmp_path / "local.gguf"
    model.touch()
    manager = SimpleNamespace(resolve_llama_server=lambda: "llama-server",
                              resolve_llm_model=lambda _: str(model))
    service = summarizer.SummarizerService(manager)
    settings = EchoNoteSettings()
    settings.outputs = ["explanation"]
    settings.llm_backend = LlmBackendMode.ON_DEVICE_LLM
    settings.local_llm_preset = LocalLlmPreset.NEMOTRON_BOLT_E4B
    segment = TranscriptSegment("00:00", "mic", "uncorrected term", offset_seconds=0)
    monkeypatch.setattr(summarizer, "correct_transcript_turns",
                        lambda segments: [replace(segments[0], text="corrected term")])
    monkeypatch.setattr(summarizer, "run_offline_5stage_pipeline", lambda *a, **kw: None)
    monkeypatch.setattr("echonote.long_recording.teach_recording", lambda *a, **kw: kw["transcript"])
    try:
        result = service.analyze([segment], settings, source_markdown="saved transcript")
        assert "corrected term" in result and "uncorrected term" not in result
    finally:
        service.shutdown()

def test_repeated_subject_survives_classifier_selecting_neighbor():
    lines = {"1": "[01:00] A migration client discovers tools through MCP.",
             "2": "[01:05] An MCP tool calls the migration engine for the Tableau workbook.",
             "3": "[01:10] Read the logs to identify the core phases."}
    topic = TopicExplanation("Migration workflow", "", "", "", "", source_lines=lines)
    analysis = MeetingAnalysis("Migration", "", "", [], [], [], [], [], "local", topic_explanations=[topic])
    settings = SimpleNamespace(guide_token_limit=400, guide_request_limit=3)

    def choose_neighbor(prompt, payload, check):
        choices = json.loads(payload)["choices"]
        phase = next(int(n) for n, title in choices.items() if "execution logs" in title)
        return json.dumps(dict(primary_lesson=phase, additional_subject="", other_lessons=[]))

    guide = teach_recording(analysis, DocGenOptions(), settings, "local", None, lambda _: None,
                            None, None, classify=choose_neighbor)
    titles = {lesson.topic for lesson in guide.topic_explanations}
    assert {"Tool calls and migration execution", "Identify migration phases from execution logs"} <= titles


def test_example_cannot_reverse_numeric_table_columns():
    from echonote.long_recording import ChapterDraft
    from pydantic import ValidationError

    example = dict(title="Equipment counts", definition="Reconcile a physical count.",
                   purpose="Find discrepancies.", mechanism="Compare each observation with the ledger.",
                   example_input="Inspect two recorded counts.",
                   example_result="The observed count (100) differs from the register (95).",
                   limitation="A count alone cannot identify an individual object.",
                   workflow=["Read the register", "Check the count"],
                   subtopics=[dict(name="Counts", explanation="Compare quantities from the same snapshot.")],
                   example_tables=[dict(title="Inventory", columns=["Observed", "Register"],
                                        rows=[["100", "100"], ["95", "100"]])])
    with pytest.raises(ValidationError, match="same displayed row"):
        ChapterDraft.model_validate(example)
    example["example_result"] = "The observed count (95) differs from the register (100)."
    ChapterDraft.model_validate(example)


def test_queue_reference_examples_replay_and_respect_capacity():
    from collections import deque
    from echonote.query_study import modeling_lessons
    passage = "First in, first out: a queue keeps arrival order. A bounded queue has a full state."
    lessons = modeling_lessons(passage)
    assert len(lessons) == 2
    for subject, lesson in lessons:
        waiting = deque()
        bounded = "Capacity" in subject.title
        for request, outcome, state in lesson.example.tables[0].rows:
            if request.startswith("enqueue "):
                item = request.split()[1]
                if bounded and waiting:
                    assert outcome == "Full; caller retains " + item
                else:
                    assert outcome == "Accepted"
                    waiting.append(item)
            else:
                assert request == "dequeue"
                assert outcome == ("Returned " + waiting.popleft() if waiting else "Empty; no item returned")
            assert state == (", ".join(waiting) or "Empty")
    assert not modeling_lessons("The storage rack was at fixed capacity.")


def test_review_of_rule_cannot_be_repaired_by_changing_only_example():
    from echonote.long_recording import PendingReview
    review = PendingReview.model_construct(issues=["The example contradicts the stated mechanism."])
    assert not review.example_only()
    review.issues = ["The final table is missing the second row."]
    assert review.example_only()
