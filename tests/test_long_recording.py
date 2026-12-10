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
                    mechanism="Compare pairs to place smaller values first.", example_input="3, 1, 2",
                    example_result="1, 2, 3", limitation="Text uses a different order.",
                    subtopics=["Numeric comparison uses magnitude."], workflow=["Compare numeric values","Place in ascending order"])), '{"incomplete"'])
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
                               example_input="9, 2", example_result="2, 9", limitation="Order depends on type.",
                               workflow=["Compare values", "Order values"], subtopics=["Ascending order."]))

    actual = teach_recording(analysis, options, settings, "Local test", complete, lambda _: None, None, None)
    assert len(prompts) == 2 and prompts[0] != prompts[1]
    assert "1/1" in actual.engine_used
    assert not actual.topic_explanations[0].source_lines
