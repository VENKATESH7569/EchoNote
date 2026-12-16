"""Map validated lessons to EchoNote's editable document and library models."""

import re

from .educational_pipeline import sanitize_slug
from .learning_guide import GuideOptions, build_guide
from .models import (
    DOCX_STYLE_LABELS,
    ActionItemEntry,
    BeforeAfterTable,
    CodeExampleSpec,
    DiagramEdge,
    DiagramNode,
    DiagramSpec,
    GlossaryEntry,
    MeetingAnalysis,
    TopicExplanation,
)


def transcript_for_lessons(source):
    """Read each turn once when an EchoNote export also contains its verbatim joined copy."""
    if source.startswith(("# Full Meeting Notes (Live Recording)", "# Complete Video Notes (Live)")):
        header = re.search(r"(?m)^## (?:Chronological Transcript|Continuous Video Notes)\s*$", source)
        if header and source[header.end():].strip():
            return source[header.end():].strip()
    split = re.split(
        r"(?m)^## (?:Continuous (?:Video )?Notes|Full Unbroken Notes)[ \t]*\r?$", source
    )
    if len(split) == 3 and "## Full Unbroken Notes" in source:
        split = [split[0] + "## Timestamped Video Notes" + split[1], split[2]]
    if len(split) != 2:
        return source
    header = re.search(
        r"(?m)^## (?:Complete Transcript|Timestamped Video Notes)[ \t]*\r?$", split[0]
    )
    if not header:
        return source
    transcript = split[0][header.end() :].strip().removesuffix("---").rstrip()
    turns = re.findall(r"(?m)^- \*\*\[[\d:]+\].*?\*\* (.+)$", transcript)
    if turns and " ".join(" ".join(turns).split()) == " ".join(split[1].split()):
        return transcript
    return source


def guide_preferences(options):
    return GuideOptions(
        DOCX_STYLE_LABELS[options.style],
        options.depth.value.title(),
        options.include_diagrams,
        options.include_examples,
        options.include_code,
        options.include_exercises,
        options.include_glossary,
        options.include_source_refs,
        options.detail,
    )


def reviewed_analysis(source, options, engine, complete, progress):
    source = transcript_for_lessons(source)
    prefs = guide_preferences(options)
    guide = build_guide(source, prefs, complete, progress,
                        parallel_sections=engine.startswith(("NVIDIA NIM", "Groq", "Gemini")))
    return map_validated_guide(guide, options, prefs, engine)


def map_validated_guide(guide, options, prefs, engine):
    topics, exercises, glossary = [], [], {}
    for subject, lesson in zip(guide.outline.subjects, guide.lessons):
        visual = DiagramSpec(diagram_type="none")
        if prefs.diagrams and lesson.diagram:
            spec = lesson.diagram
            edges = [
                (left, verb, right)
                for left, verb, right in spec.edges
                if not (
                    left == right
                    and verb.casefold() in {"unchanged", "remains unchanged"}
                )
            ] or spec.edges
            names = dict.fromkeys(
                label for left, _, right in edges for label in (left, right)
            )
            ids = {label: str(i) for i, label in enumerate(names)}
            visual = DiagramSpec(
                spec.kind,
                spec.title,
                spec.caption,
                [DiagramNode(i, name) for name, i in ids.items()],
                [DiagramEdge(ids[a], ids[b], verb) for a, verb, b in edges],
            )
        example = lesson.example if prefs.examples else None
        comparison = None
        if example and example.tables:
            first, *rest = example.tables
            last = rest[-1] if rest else None
            comparison = BeforeAfterTable(
                subject.title,
                subject.title,
                first.title,
                first.columns,
                first.rows,
                last.title if last else "",
                last.columns if last else [],
                last.rows if last else [],
            )
            if last and prefs.diagrams and not lesson.diagram:
                visual = DiagramSpec(
                    "before_after",
                    subject.title,
                    example.result,
                    before_after=comparison,
                )
        refs = []
        for line in subject.evidence:
            match = re.search(r"\[(\d{1,2}:\d\d(?::\d\d)?)\]", line)
            if match and match[1] not in refs:
                refs.append(match[1])
        if not refs:
            refs = ([f"Notes line {n}" for n in subject.source_lines] or
                    [f"Notes section {i}" for i in subject.sections])
        code = lesson.code if prefs.code else None
        topics.append(
            TopicExplanation(
                topic=subject.title,
                timestamp_range=", ".join(refs),
                simple_meaning=lesson.meaning,
                paragraphs=lesson.paragraphs,
                implementation=lesson.implementation,
                show_code=lesson.show_code,
                show_interface=lesson.show_interface,
                figure_contains_example=lesson.figure_contains_example,
                how_speaker_explained=lesson.mechanism,
                why_it_matters=lesson.importance,
                real_example=(
                    " ".join([example.scenario, *example.steps]) if example else ""
                ),
                expected_result=" ".join([example.result, *(
                    f"{c.left} {c.operation} {c.right} = {c.result}." for c in example.calculations
                )]) if example else "",
                before_after_table=comparison,
                illustration_brief=lesson.illustration_brief,
                worked_tables=[t.model_dump() for t in example.tables] if example else [],
                subtopics=lesson.subtopics,
                workflow_steps=lesson.steps,
                real_world_use_cases=lesson.uses,
                common_mistakes=lesson.mistakes,
                best_practices=lesson.practices,
                key_takeaway=lesson.takeaway,
                diagram_spec=visual,
                technical_corrections=lesson.technical_corrections,
                source_lines={str(n): line for n, line in subject.source_lines.items()},
                educational_notes=lesson.interview_questions if prefs.exercises else [],
                meeting_facts=subject.meeting_facts
                if prefs.references
                else [],
                code_examples=[
                    CodeExampleSpec(
                        "Illustrative example",
                        code.language,
                        code.snippet,
                        code.purpose,
                        code.walkthrough,
                        code.inputs,
                        code.outputs,
                        code.dependencies,
                        [code.troubleshooting],
                    )
                ]
                if code
                else [],
            )
        )
        exercises.extend(lesson.exercises)
        glossary.update(lesson.glossary)
    actions = {}
    decisions = {}
    for note in guide.notes:
        for action in note.actions:
            actions[action.evidence.casefold()] = ActionItemEntry(
                action.task,
                action.owner or "Not specified",
                action.deadline or "Not specified",
                action.status or "Not specified",
            )
        for d in note.decisions:
            decisions[d.evidence.casefold()] = d.decision
    return MeetingAnalysis(
        transcript_spellings={s.heard: s.spelling for s in guide.spellings},
        meeting_title=guide.outline.title,
        folder_slug=sanitize_slug(guide.outline.title),
        executive_summary=guide.outline.summary,
        class_overview=guide.outline.overview,
        meeting_purpose=guide.outline.overview,
        domain="",
        target_audience=options.depth.value.title(),
        topics_discussed=[s.title for s in guide.outline.subjects],
        topic_explanations=topics,
        decisions_made=list(decisions.values()),
        important_points=[topic.key_takeaway for topic in topics if topic.key_takeaway],
        action_items=[a.task for a in actions.values()],
        action_item_entries=list(actions.values()),
        risks_and_blockers=[],
        engine_used=engine + " (reviewed lessons)",
        learning_outcomes=[t.key_takeaway for t in topics],
        practice_exercises=exercises if prefs.exercises else [],
        glossary=[GlossaryEntry(k, v) for k, v in glossary.items()]
        if prefs.glossary
        else [],
        uncertain_interpretations=[u for n in guide.notes for u in n.uncertainties],
        code_relevant=any(t.code_examples for t in topics),
        doc_style=options.style.value,
        explanation_depth=options.depth.value,
    )
