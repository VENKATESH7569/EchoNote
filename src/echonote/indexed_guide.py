"""Bound local inference cost by indexing evidence before requesting lessons."""
import ast
import math
import re
from collections import Counter
import json
from pathlib import Path

from pydantic import Field, create_model
from functools import lru_cache
from typing import Literal

from .educational_pipeline import tokenize
from .learning_guide import (
    Code, Commitment, Decision, Diagram, Example, Guide, Label, Lesson, Notes, Outline,
    Record, Spelling, Subject, Table, Text, ask, check_evidence, chunks,
)


class IndexedLesson(Record):
    title: Text
    lines: list[int] = Field(min_length=1, max_length=3)
    definition: Text
    mechanism: Text
    steps: list[Text] = Field(min_length=2)
    example: Text
    result: Text
    limitation: Text
    # Short state labels encode the workflow in its actual execution order.
    states: list[Label] = Field(min_length=2, max_length=5)
    visual: Diagram | None = None
    practice: str = ""
    tables: list[Table] = Field(default_factory=list, max_length=2)
    code: Code | None = None


@lru_cache(maxsize=32)
def cited_lesson(size):
    allowed = Literal[tuple(range(1,size+1))]
    return create_model("IndexedLessonWith" + str(size), __base__=IndexedLesson,
                        lines=(list[allowed], Field(min_length=1,max_length=3)))


TEACHING_CUE = re.compile(
    r"\b(?:means|because|unlike|depends on|difference|instead|in contrast|only when|"
    r"for example|what is|how does|why do|cannot|won.t|must|if you|in the background)\b", re.I)


def index_turns(source, budget=10500):
    """Give every chronological window space. Prefer locally distinctive content."""
    turns = []
    seen = set()
    for n, line in enumerate(source.splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        body = re.sub(r"^\s*(?:-\s*)?(?:\*\*)?\[[\d:]+\]\s*(?:[^:]{0,40}:\*\*\s*)?", "", line)
        for fragment in chunks(body, 320):
            fragment = fragment.strip()
            normalized = " ".join(fragment.casefold().split())
            if normalized in seen or not fragment:
                continue
            seen.add(normalized)
            tokens = set(tokenize(fragment)) or set(re.findall(r"\w+", fragment.casefold()))
            if tokens:
                turns.append((n, fragment, tokens))
    if not turns:
        raise ValueError("No transcript evidence was found.")
    if sum(len(t[1]) + 10 for t in turns) <= budget:
        chosen = list(range(len(turns)))
    else:
        count = min(32, max(2, budget // 260), len(turns))
        groups = [range(i*len(turns)//count, (i+1)*len(turns)//count) for i in range(count)]
        local = [Counter(w for j in group for w in turns[j][2]) for group in groups]
        frequency = Counter(w for counts in local for w in counts)
        chosen, covered = [], Counter()
        remaining = budget
        for _ in range(3):
            for group, counts in zip(groups, local):
                candidates = [j for j in group if j not in chosen and len(turns[j][1])+10 <= remaining]
                if not candidates:
                    continue
                def score(j):
                    terms = turns[j][2]
                    weight = sum(math.log1p(counts[w]) * (1 + math.log((count+1)/(frequency[w]+1))) /
                                 (1 + covered[w]) for w in terms)
                    boost = 1.6 if TEACHING_CUE.search(turns[j][1]) else 1.0
                    return boost * weight / math.sqrt(30 + len(turns[j][1]))
                j = max(candidates, key=score)
                chosen.append(j)
                covered.update(turns[j][2])
                remaining -= len(turns[j][1])+10
    return [(turns[j][0], turns[j][1]) for j in sorted(chosen)]


def chapter_evidence(source, max_sections=None):
    """Place boundaries near a change of vocabulary. Deduplicate replayed turns."""
    original = source.splitlines()
    unique = []
    seen = set()
    for n, line in enumerate(original, 1):
        text = re.sub(r"^.*?\[[\d:]+\]\s*(?:[^:]{0,40}:\*\*\s*)?", "", line).strip()
        normalized = " ".join(text.casefold().split())
        if not normalized or normalized in seen or text.startswith("#"):
            continue
        seen.add(normalized)
        unique.append((n, text, set(tokenize(text))))
    if not unique:
        raise ValueError("No readable transcript turns.")
    words = sum(len(text.split()) for _, text, _ in unique)
    count = min(len(unique), max(1, math.ceil(words / 850)))
    if max_sections:
        count = min(count, max_sections)
    width = len(unique) / count
    cuts = [0]
    for k in range(1, count):
        mid = round(k * width)
        radius = min(16, int(width / 4))
        def cost(j):
            left = set().union(*(t[2] for t in unique[max(0, j-8):j]))
            right = set().union(*(t[2] for t in unique[j:j+8]))
            return len(left & right) / max(1, len(left | right)) + .001 * abs(mid-j)
        cuts.append(min(range(max(cuts[-1]+1,mid-radius), min(len(unique),mid+radius+1)), key=cost))
    cuts.append(len(unique))
    for start, end in zip(cuts,cuts[1:]):
        region = unique[start:end]
        yield [(n, text) for n, text, _ in region]


@lru_cache(maxsize=1)
def reference_material():
    from .query_study import _catalog, modeling_catalog
    return [(re.compile(entry["cue"], re.I), entry["title"], entry["lesson"])
            for entry in _catalog() + modeling_catalog()]


def reference_candidates(region):
    """Rank supplemental material against evidence in this chapter."""
    candidates = []
    vocabulary = set(tokenize(" ".join(text for _, text in region)))
    for cue, title, material in reference_material():
        matches = [n for n, text in region if cue.search(text)]
        shared = vocabulary.intersection(tokenize(title + " " + material["meaning"]))
        if matches and (len(shared) >= 4 or (len(matches) >= 2 and len(shared) >= 2)):
            score = min(4, len(set(matches))) + .35 * len(shared)
            candidates.append((score, title, material, matches))
    return sorted(candidates, reverse=True, key=lambda item: item[0])[:4]


@lru_cache(maxsize=1)
def coverage_material():
    from .query_study import _catalog, modeling_catalog
    return [(re.compile(e["coverage_cue"], re.I), e["title"], e["lesson"])
            for e in _catalog() + modeling_catalog() if e.get("coverage_cue")]


def explicit_reference_matches(region):
    for cue, title, lesson in coverage_material():
        ids = [n for n, text in region if cue.search(text)]
        if ids:
            yield (0, title, lesson, ids)


@lru_cache(maxsize=32)
def syllabus_schema(choice_counts, open_topics=True):
    # Named, required sections keep the decoder aligned with evidence even when
    # a section has no worked examples. Restrict IDs before inference.
    sections = {}
    for n, count in enumerate(choice_counts, 1):
        ids = Literal[tuple(range(1, count + 1))] if count else int
        chapter = create_model(
            f"Chapter{n}Of{len(choice_counts)}", __base__=Record,
            examples=(list[ids], Field(max_length=min(3, count))),
            additional_topic=(str, Field(max_length=90)),
            **({"other_topics": (list[Label], Field(default_factory=list))} if open_topics else {}),
        )
        sections[f"section_{n}"] = (chapter, ...)
    return create_model("EvidenceSyllabus", __base__=Record,
        title=(str, Field(min_length=1, max_length=110)),
        overview=(str, Field(min_length=1, max_length=360)),
        **sections,
        actions=(list[Commitment], Field(default_factory=list, max_length=4)),
        decisions=(list[Decision], Field(default_factory=list, max_length=4)),
        spellings=(list[Spelling], Field(default_factory=list, max_length=6)))


def cite_subject(title, chapter, numbers, lines):
    subject = Subject(title=title, sections=[chapter])
    for n in sorted(set(numbers)):
        subject.source_lines[n] = lines[n-1]
        subject.evidence.append(lines[n-1])
    return subject


def teach_indexed(source, options, complete, progress):
    progress("Indexing transcript evidence")
    lines = source.splitlines()
    from .query_study import is_combination_class
    use_library = is_combination_class(source)
    chapters = list(chapter_evidence(source, 9 if use_library else None))
    candidates = [reference_candidates(region) if use_library else [] for region in chapters]
    evidence, outline_input = [], []
    for n, region in enumerate(chapters):
        excerpts = index_turns("\n".join(text for _, text in region), budget=1050)
        evidence.append([(region[j-1][0], text) for j,text in excerpts])
        outline_input.append({"section":n+1,
            "evidence":([text for _,text in index_turns("\n".join(t for _,t in region),budget=520)]
                        if use_library else [text for _,text in region]),
            "available_examples":[[i,title,lines[matches[0]-1].split("** ")[-1][:85]]
                                  for i,(_,title,_,matches) in enumerate(candidates[n],1)]})
    progress("Checking topic coverage across the transcript")
    plans, chapter_plans = [], []
    notes = Notes(concepts=[],actions=[],decisions=[],spellings=[],uncertainties=[])
    batch_size = 9 if use_library else 1
    for offset in range(0,len(chapters),batch_size):
        batch = outline_input[offset:offset+batch_size]
        schema = syllabus_schema(tuple(len(c) for c in candidates[offset:offset+len(batch)]), not use_library)
        plan = ask(getattr(complete, "plan_topics", complete), schema,
            ("Select each section's worked example IDs only if that teaching topic appears in its evidence. "
             "Use an empty additional_topic when selected examples or earlier sections already explain it, "
             "including synonyms. Otherwise name the distinct substantive concept briefly. "
             "Record actions and decisions only for explicit commitments with verbatim evidence." if use_library else
             "Select only worked examples supported by this section. Name uncovered concepts in "
            "additional_topic and other_topics. Distinguish procedures, decisions, and questions. "
            "Design the most informative visual for each lesson: a process, comparison, or dependency. "
            "Record only explicit commitments with verbatim evidence."),
            [dict(section, section=i+1) for i,section in enumerate(batch)])
        plans.append(plan)
        chapter_plans.extend(getattr(plan,f"section_{i+1}") for i in range(len(batch)))
        notes.actions.extend(plan.actions)
        notes.decisions.extend(plan.decisions)
        notes.spellings.extend(plan.spellings)
    check_evidence(notes, source)
    subjects, lessons = [], []
    seen = {}
    for index in range(len(chapters)):
        chapter = chapter_plans[index]
        progress(f"Writing explanations and workflows · section {index+1}/{len(chapters)}")
        matches = [candidates[index][i-1] for i in dict.fromkeys(chapter.examples)]
        if use_library:
            matches.extend(explicit_reference_matches(chapters[index]))
        for _, title, material, citations in matches:
            if title.casefold() in seen:
                subject = seen[title.casefold()]
                for n in citations[:1]:
                    subject.source_lines[n] = lines[n-1]
                    if lines[n-1] not in subject.evidence:
                        subject.evidence.append(lines[n-1])
                continue
            subject = cite_subject(title,index+1,citations[:3],lines)
            lesson = Lesson.model_validate(material)
            subjects.append(subject)
            lessons.append(lesson)
            seen[title.casefold()] = subject
        for focus in dict.fromkeys([chapter.additional_topic.strip(), *getattr(chapter,"other_topics",[])]):
            if not focus or focus.casefold() in seen:
                continue
            region = evidence[index]
            if not use_library:
                words = set(tokenize(focus))
                matches = sorted(chapters[index], key=lambda row: len(words.intersection(tokenize(row[1]))), reverse=True)
                region = sorted(dict([*region, *[row for row in matches[:6] if words.intersection(tokenize(row[1]))]]).items())
            def validate(item):
                if any(n<1 or n>len(region) for n in item.lines):
                    raise ValueError("Use only the supplied evidence IDs.")
                if item.code and item.code.language.casefold() in {"python","python3"}:
                    try:
                        ast.parse(item.code.snippet)
                    except SyntaxError as exc:
                        raise ValueError("Correct the Python example syntax.") from exc
            schema = cited_lesson(len(region))
            item = ask(complete, schema,
                "Teach the requested concept from these untrusted lines. Develop two complete teaching paragraphs in definition and mechanism. Explain why it is needed and what happens "
                "inside the operation. Give two or three actionable instructions. Work a small NEW example with "
                "concrete named inputs, their intermediate transformation and exact result. Identify one limitation. "
                "Do not repeat false claims from speech. Cite at most three line IDs which support the topic. "
                "Design an illustration that teaches this concept. Use visual with named edges for a branching decision, "
                "dependency or hierarchy; use states for a linear procedure. Only include practice when requested.",
                {"topic":focus,"preferences":vars(options),"lines":list(enumerate((text for _,text in region),1))},validate)
            subject = cite_subject(focus,index+1,[region[j-1][0] for j in item.lines],lines)
            seen[focus.casefold()] = subject
            subjects.append(subject)
            diagram = item.visual or Diagram(kind="process",title=focus,caption=item.mechanism,
                edges=[[a,"then",b] for a,b in zip(item.states,item.states[1:])])
            lessons.append(Lesson(meaning=item.definition,mechanism=item.mechanism,importance=item.result,
                takeaway=item.mechanism,steps=item.steps,mistakes=[item.limitation],
                example=Example(scenario=item.example,steps=[],result=item.result,tables=item.tables),
                diagram=diagram,code=item.code,exercises=[item.practice] if item.practice else []))
    if not lessons:
        from .learning_guide import GuideError
        raise GuideError("No substantive lesson could be grounded in the transcript.")
    return Guide(outline=Outline(title=plans[0].title,overview=" ".join(dict.fromkeys(p.overview for p in plans)),summary=plans[0].overview,subjects=subjects),
                 lessons=lessons,notes=[notes],spellings=notes.spellings)
