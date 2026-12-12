"""Compose teaching paragraphs separately from internal analysis and example records."""
import re


def clean(text):
    return " ".join(text.split())


def check_prose(paragraphs):
    parts = [clean(p) for p in paragraphs if p.strip()]
    if any(re.search(r"\b(?:according to|as (?:stated|noted|discussed|mentioned) in) the (?:passages?|transcript|meeting|notes)\b", p, re.I) for p in parts):
        raise ValueError("Teach the idea directly without references to meeting notes or passages.")
    keys = {p.casefold().rstrip(".!?") for p in parts}
    if (not 2 <= len(parts) <= 4 or len(keys) != len(parts)
            or sum(len(p.split()) for p in parts) < 48
            or sum(len(p.split()) >= 16 for p in parts) < 2
            or any(re.match(r"^(?:subtopics|why it matters|workflow|definition|how it works):", p, re.I)
                   for p in parts)):
        raise ValueError("Write two to four distinct teaching paragraphs. Develop the idea, explain its cause and effect, and show where it applies without labels.")


def paragraphs(topic):
    if topic.paragraphs:
        return topic.paragraphs
    parts = []
    for value in (topic.simple_meaning, topic.why_it_matters, topic.how_speaker_explained):
        for text in re.split(r"\n\s*\n", value):
            text = clean(text)
            if text and text not in parts and text != topic.expected_result:
                parts.append(text)
    details = [clean(s) for s in topic.subtopics if len(s.split()) >= 7 and clean(s) not in parts]
    if details:
        parts.append(" ".join(dict.fromkeys(details)))
    if len(parts) > 2 and len(parts[1].split()) < 16:
        parts[:2] = [" ".join(parts[:2])]
    return parts[:3] + ([" ".join(parts[3:])] if len(parts) > 3 else [])


def generic_flow(labels, steps):
    def generic(text):
        if re.match(r"^(?:prepare input|apply core rule|validate state|produce output):", text, re.I):
            return True
        return re.fullmatch(r"(?:(?:identify|prepare|understand|apply|verify|validate|check|process) (?:the )?)?"
                            r"(?:input|output|core (?:rule|logic)|transformation|data|state|results?)[.!]?",
                            clean(text).lower())
    return bool(labels) and (all(generic(s) for s in labels) or labels == steps)
