from datetime import datetime

from echonote.storage import MeetingStorage


def test_recordings_started_in_the_same_second_get_separate_drafts(tmp_path):
    started = datetime(2026, 1, 2, 12, 30)
    storage = MeetingStorage()
    first = storage.create_draft_folder(started, str(tmp_path))
    (first / "notes.md").write_text("First recording", encoding="utf-8")
    second = storage.create_draft_folder(started, str(tmp_path))
    assert first != second
    assert list(second.iterdir()) == []
    assert (first / "notes.md").read_text(encoding="utf-8") == "First recording"
