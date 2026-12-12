"""Worked examples for Power Query classes, selected by evidence in the recording."""

import json
import re
from functools import lru_cache
from pathlib import Path

from .learning_guide import Lesson, Subject


def is_combination_class(passage):
    return all(re.search(pattern, passage, re.I) for pattern in
               (r"\bpower\s*(?:query|bi)\b", r"\bappend\w*", r"\bmerg(?:e|ing)"))


@lru_cache(maxsize=1)
def _catalog():
    return json.loads(Path(__file__).with_name("query_lessons.json").read_text(encoding="utf8"))


@lru_cache(maxsize=1)
def modeling_catalog():
    return json.loads(Path(__file__).with_name("modeling_lessons.json").read_text(encoding="utf8"))


def is_queue_class(passage):
    return bool(re.search(r"\b(?:queues?|fifo)\b|first.in.{0,8}first.out", passage, re.I)
                and any(re.search(entry["cue"], passage, re.I) for entry in modeling_catalog()
                        if entry.get("domain") == "queue"))


def is_photography_class(passage):
    return bool(re.search(r"\b(?:camera|lens|photograph\w*|shutter|depth of field|f[- ]?stop)\b", passage, re.I)
                and any(re.search(entry["cue"], passage, re.I) for entry in modeling_catalog()
                        if entry.get("domain") == "photography"))


def modeling_lessons(passage):
    """Retrieve grounded modeling lessons only for a relevant technical discussion."""
    modeling = re.search(r"\b(?:tableau|power\s*(?:query|bi)|verti\s*paq)\b", passage, re.I)
    queue = is_queue_class(passage)
    domains = {"queue": queue, "photography": is_photography_class(passage)}
    if not modeling and not any(domains.values()):
        return []
    selected = []
    migration = [entry for entry in _catalog() if entry.get("cross_domain")]
    for entry in modeling_catalog() + migration:
        if not domains.get(entry.get("domain"), modeling):
            continue
        cue = re.compile(entry["cue"], re.I)
        turns = [line for line in passage.splitlines() if cue.search(line)]
        if not turns:
            continue
        clock = re.search(r"\[([\d:]+)\]", turns[0])
        selected.append((Subject(title=entry["title"], sections=[1], source_clock=clock[1] if clock else ""),
                         Lesson.model_validate(entry["lesson"])))
    return selected


def combination_lessons(passage):
    if not is_combination_class(passage):
        return []
    turns = passage.splitlines()
    selected = []
    clock = re.compile(r"\[(\d{1,2}:\d\d(?::\d\d)?)\]")
    for entry in _catalog():
        cue = re.compile(entry["cue"], re.I)
        matches = (turn for turn in turns if cue.search(turn))
        first = next(matches, None)
        if first is None:
            continue
        timestamp = clock.search(first) or next((m for turn in matches if (m := clock.search(turn))), None)
        subject = Subject(title=entry["title"], sections=[1], source_clock=timestamp[1] if timestamp else "")
        selected.append((subject, Lesson.model_validate(entry["lesson"])))
    return selected if len(selected) >= 4 else []


def enrich_combination_class(passage, guide, selected=None):
    selected = combination_lessons(passage) if selected is None else selected
    if not selected:
        return
    # Keep distinct model-authored topics, but replace generic paraphrases of these operations.
    seen = {subject.title.casefold() for subject, _ in selected}
    seen.update({"data structuring", "data redundancy", "data loading optimization", "data merging",
                 "removing unused columns", "combining files with a shared schema"})
    seen.update(alias for subject, aliases in {
        "When data grows down or across": ("horizontal data growth", "vertical data growth", "vertical and horizontal growth"),
        "Normalization and denormalization": ("data redundancy and normalization", "database normalization"),
        "Append monthly tables into one sales history": ("file appending", "appending files", "append queries"),
    }.items() if subject.casefold() in seen for alias in aliases)
    extra = []
    for subject, lesson in zip(guide.outline.subjects, guide.lessons):
        if subject.title.casefold() in seen:
            continue
        # A frequent caption error in lookup demonstrations turns VLOOKUP into a physics formula.
        claims = " ".join((lesson.meaning, lesson.mechanism, lesson.takeaway))
        if re.search(r"velocity formula|common colou?r", claims, re.I) and not re.search(r"distance|displacement|velocity field", passage, re.I):
            continue
        extra.append((subject, lesson))
    pairs = selected + extra
    guide.outline.subjects = [s for s, _ in pairs]
    guide.lessons = [l for _, l in pairs]
    guide.outline.title = "Combining data in Power Query"
    guide.outline.overview = "Start by deciding what one row represents. Append combines more rows of the same kind. Merge adds information by matching keys. The worked examples show how to predict row counts and recognize a wrong match before loading a report."
    guide.outline.summary = guide.outline.overview
