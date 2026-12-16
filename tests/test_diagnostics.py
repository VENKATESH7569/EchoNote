import json
import pytest

from echonote.diagnostics import configure, log
from echonote.learning_guide import index_turns, InvalidModelResponse
from echonote.local_llm import IncompleteStructuredResponse


def test_failed_index_retries_preserving_original_source_ids(tmp_path):
    handler = configure(tmp_path)
    calls = []

    def model(system, payload):
        ids = list(map(int, json.loads(payload)["lines"]))
        calls.append(ids)
        if len(ids) > 1:
            raise IncompleteStructuredResponse("private model content")
        return json.dumps(dict(concepts=ids, actions=[], decisions=[]))

    try:
        result = index_turns(model, {3: "private transcript", 12: "private transcript"})
        assert [i.concepts for i in result] == [[3], [12]]
        assert calls == [[3, 12], [3], [12]]
        data = (tmp_path / "backend.log").read_text()
        assert "private" not in data
        assert "IncompleteStructuredResponse" in data and "index.split" in data
        assert "learning_guide.py" in data
    finally:
        log.removeHandler(handler)
        handler.close()


def test_bad_citations_are_never_accepted():
    def model(system, payload):
        return json.dumps(dict(concepts=[42], actions=[], decisions=[]))

    with pytest.raises(InvalidModelResponse):
        index_turns(model, {1: "one", 2: "two"})
