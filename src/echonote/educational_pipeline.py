from __future__ import annotations

import math
import re
from dataclasses import dataclass, field, replace
from difflib import SequenceMatcher
from typing import Callable

from .models import (
    ActionItemEntry,
    BeforeAfterTable,
    ChartBar,
    CodeExampleSpec,
    DiagramEdge,
    DiagramNode,
    DiagramSpec,
    DocGenOptions,
    DocxStylePreset,
    ExplanationDepth,
    GlossaryEntry,
    MeetingAnalysis,
    QAItem,
    TopicExplanation,
    TranscriptSegment,
)

# ---------------------------------------------------------------------------
# Generic anti-keyword blocklist (NEVER emit vague single words as topic titles)
# ---------------------------------------------------------------------------
_GENERIC_SINGLE_WORDS = {
    "data", "step", "steps", "column", "columns", "table", "tables",
    "change", "changes", "value", "values", "row", "rows", "file", "files",
    "item", "items", "thing", "things", "stuff", "part", "section",
    "example", "examples", "point", "points", "sales", "issue", "work",
    "time", "way", "today", "note", "notes", "session", "meeting", "video",
    "concept", "topic", "other", "overview", "summary", "general", "misc",
    "query", "editor", "click", "select", "open", "show", "look",
    "count", "total", "sum", "average", "avg", "min", "max", "number",
    "numbers", "amount", "percent", "score", "scores", "result", "results",
    "gives", "using", "check", "stays", "stay", "every", "existing",
    "remaining", "records", "entry", "entries", "later", "needed", "also",
    "clean", "cleans", "repeatable", "without", "losing",
    "active", "forget", "moving", "last", "several", "spend", "hours",
}

_GENERIC_PHRASES = {
    "data sales", "next step", "other things", "some data", "this table",
    "the column", "new step", "main point", "first topic", "second topic",
    "third topic", "general content", "core topic", "general topic",
    "count total", "total sales", "row count", "category sales",
    "existing transformations", "clean stay", "cleans stay",
}

_STOP_WORDS = {
    "a", "about", "above", "after", "again", "against", "all", "also", "am", "an",
    "and", "any", "are", "as", "at", "be", "because", "been", "before", "being",
    "below", "between", "both", "but", "by", "can", "could", "did", "do", "does",
    "doing", "down", "during", "each", "else", "even", "every", "few", "for",
    "from", "further", "get", "got", "had", "has", "have", "having", "he", "her",
    "here", "hers", "him", "his", "how", "i", "if", "in", "into", "is", "it",
    "its", "just", "know", "like", "may", "me", "might", "more", "most", "must",
    "my", "need", "no", "nor", "not", "now", "of", "off", "okay", "on", "once",
    "one", "only", "or", "other", "our", "ours", "out", "over", "own", "really",
    "right", "same", "say", "see", "she", "should", "so", "some", "such", "than",
    "that", "the", "their", "them", "then", "there", "these", "they", "thing",
    "things", "think", "this", "those", "through", "to", "too", "uh", "um",
    "until", "up", "us", "very", "want", "was", "we", "well", "were", "what",
    "when", "where", "which", "while", "who", "whom", "why", "will", "with",
    "would", "yeah", "yes", "you", "your", "going", "let", "make", "sure",
    "actually", "basically", "today", "yesterday", "tomorrow", "everyone",
    "thanks", "thank", "gonna", "wanna", "kinda", "sorta", "alright", "hello",
    "hi", "hey", "bye", "look", "click", "first", "second", "third",
    "don't", "doesn't", "didn't", "won't", "wouldn't", "can't", "couldn't",
    "shouldn't", "isn't", "aren't", "wasn't", "weren't", "that's", "it's",
    "there's", "they're", "we're", "you're", "i'll", "we'll", "let's",
    "i've", "we've", "don", "doesn", "didn", "won", "isn", "several",
    "two", "three", "four", "five", "huge", "quick",
}

_ACRONYMS = {
    "api", "qa", "ai", "ml", "dl", "ui", "ux", "sql", "sdk", "ci", "cd", "sla",
    "mcp", "llm", "rag", "asr", "vad", "tdt", "gpu", "cpu", "ram", "ide", "nosql",
    "bi", "etl", "elt", "json", "xml", "csv", "yaml", "http", "https", "rest",
    "fhir", "hl7", "ehr", "hipaa", "gdpr", "ebitda", "kpi", "roi", "rbac",
    "jwt", "oauth", "m", "dax", "cli", "cpu", "ram", "kb", "mb", "gb", "ms", "news2",
}

_FILLER_PREFIX_RE = re.compile(
    r"^(?:(?:um+|uh+|er+|ah+|oh+|okay|ok|alright|so|well|yeah|yes|right|also|"
    r"hey|hi|hello|basically|actually|honestly|literally|anyway|got it|you know|"
    r"i mean|can you see(?: my screen)?|can you hear me|hold on|wait a second|"
    r"sorry about that|let me share my screen)\b[\s,.:;-]*)+",
    re.IGNORECASE,
)

_INLINE_FILLER_RE = re.compile(
    r"\b(?:um+|uh+|er+|ah+|you know|i mean|sort of|kind of|basically|actually|"
    r"literally|to be honest|like i said)\b[\s,]*",
    re.IGNORECASE,
)

_STUTTER_WORD_RE = re.compile(r"\b([a-zA-Z]{1,20})(?:\s+\1\b)+", re.IGNORECASE)

_META_CHATTER_RE = re.compile(
    r"^(?:good morning|good afternoon|good evening|thanks for joining|thank you everyone|"
    r"welcome everyone|let['’]?s begin|let us begin|let['’]?s kick off|moving to the|"
    r"can you hear me|can everyone see|hold on|one second|sorry i was muted|"
    r"let['’]?s reconvene|reach out on|talk soon|have a great day|bye everyone)",
    re.IGNORECASE,
)

_TOPIC_INTRO_RE = re.compile(
    r"^(?:(?:first|second|third|fourth|fifth|next|another|the next)\s+(?:topic|concept|part|point|item)\s+(?:is|here is|:)|"
    r"(?:today|now|here|in this session|in this video|in this class|in this tutorial|in this lesson)[,\s]+(?:we|i)(?:\s*(?:'re|are|'ll|will|am))?\s+"
    r"(?:going\s+to\s+|want\s+to\s+)?(?:explain(?:ing)?|cover(?:ing)?|review(?:ing)?|discuss(?:ing)?|look(?:ing)?\s+at|examin(?:e|ing)|talk(?:ing)?\s+about|learn(?:ing)?\s+about)|"
    r"(?:let['’]?s|let\s+us)\s+(?:examine|look\s+at|explore|understand|review|see|check|discuss)|"
    r"(?:i['’]?ll|i\s+will|we['’]?ll|we\s+will|let\s+me)\s+(?:just\s+)?(?:show|walk)\s+(?:you\s+)?(?:how\s+to\s+|through\s+)?|"
    r"(?:you|we)\s+can\s+also\s+(?:check|use|inspect|open|view))\b[\s,:-]*",
    re.IGNORECASE,
)

_IMPERATIVE_VERB_START_RE = re.compile(
    r"^(?:open|check|inspect|configure|use|verify|apply|create|add|remove|filter|group|sort|build|write|read|validate|handle|enable|disable|avoid|run|test)\b",
    re.IGNORECASE,
)

# Presenter / UI narration that MUST NOT become meeting action items
_DEMO_NARRATION_RE = re.compile(
    r"\b(?:i['’]?ll\s+(?:just\s+)?(?:show|click|open|close|select|remove|delete|drag|drop|load|run|Demonstrate|zoom)|"
    r"i\s+(?:am|will)\s+(?:going\s+to\s+)?(?:show|click|open|remove|select|demonstrate|walk\s+you\s+through|type|paste)|"
    r"let\s+me\s+(?:show|click|open|remove|select|demonstrate|zoom|scroll)|"
    r"let['’]?s\s+(?:click|open|look\s+at|try|see|test\s+this|zoom)|"
    r"watch\s+what\s+happens|you\s+can\s+see|if\s+i\s+click|when\s+you\s+click|now\s+if\s+we\s+click)\b",
    re.IGNORECASE,
)

# Genuine commitment / actionable obligation patterns
_GENUINE_ACTION_RE = re.compile(
    r"\b(?:action\s+item(?:\s+for\s+\w+)?|todo|to-do|follow\s+up|assigned\s+to|"
    r"i\s+will\s+(?:take\s+care\s+of|update|benchmark|complete|verify|validate|send|prepare|fix|review|audit|deploy|configure|create|document|share|test|schedule|check|finalize|run|publish)|"
    r"i\s+(?:need|have)\s+to\s+(?:update|complete|verify|validate|send|prepare|fix|review|audit|deploy|configure|finalize|test|share)|"
    r"we\s+(?:need|have|must)\s+(?:to\s+)?(?:verify|validate|finalize|complete|update|upgrade|fix|audit|review|deploy|send|prepare|test|migrate|benchmark|run|schedule))\b",
    re.IGNORECASE,
)

_NAMED_HUMAN_ACTION_RE = re.compile(
    r"^(?:(?:Dr\.?|Prof\.?|Mr\.?|Ms\.?|Nurse)\s+)?([A-Z][a-zA-Z]{1,24}|Person\s+\d+)\s+"
    r"(?:will|shall|needs?\s+to|has\s+to|must)\s+"
    r"(take\s+care\s+of|update|benchmark|complete|verify|validate|send|prepare|fix|review|audit|deploy|configure|create|document|share|test|schedule|check|finalize|follow\s+up|migrate|coordinate|implement|investigate|resolve|run|publish)\b",
)

_NON_PERSON_CAPITALIZED = {
    "the", "this", "that", "these", "those", "it", "they", "we", "you", "i",
    "system", "query", "power", "table", "column", "data", "step", "group",
    "rule", "note", "notes", "monday", "tuesday", "wednesday", "thursday",
    "friday", "saturday", "sunday", "tomorrow", "today", "first", "second",
    "third", "if", "when", "for", "suppose", "after", "before", "advanced",
    "applied", "report", "server", "client", "cache", "index", "database",
}

_DEADLINE_RE = re.compile(
    r"\b(?:by|before|until|on|due)\s+(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|today|the weekend|next week|end of day|eod|next month|\d+\s*(?:pm|am))\b",
    re.IGNORECASE,
)

_DECISION_RE = re.compile(
    r"\b(?:decided|agreed|approved|confirmed|finalized|resolved|settled\s+on|signed\s+off|greenlit|concluded|aligned\s+on|scheduled\s+for|freeze\s+schema|set\s+.*\s+as\s+the\s+default)\b",
    re.IGNORECASE,
)

_RISK_RE = re.compile(
    r"\b(?:risk|blocker|blocked|high-severity|severity|bottleneck|exhaustion|drain|outage|latency|"
    r"flagged|failing|failed|broken|delay|delayed|vulnerability|critical|concern|constraint|"
    r"never\s+open|pitfall|mistake|information\s+loss|granularity\s+loss|mismatch|data\s+error|null\s+error|cannot\s+write\s+back|write-back)\b",
    re.IGNORECASE,
)

_RULE_RE = re.compile(
    r"\b(?:always|never|must|rule|policy|requirement|standard|ensure|only\s+when|cannot|does\s+not\s+modify|immutable|read-only|mandatory|threshold)\b",
    re.IGNORECASE,
)

_QA_RE = re.compile(
    r"(?:\?$|^(?:why|how|what|when|where|can|does|do|is|should|would|could)\b)",
    re.IGNORECASE,
)

# Domain-agnostic, strictly CONTEXT-GATED Speech-to-Text (STT) repair rules.
# Format: (pattern_re, replacement, context_cue_re, note_label)
_CONTEXT_STT_REPAIRS: list[tuple[re.Pattern[str], str, re.Pattern[str], str]] = [
    (re.compile(r"\bchat\s*boards\b", re.I), "chatbots", re.compile(r"\b(?:agentic|retrieval|augmented|chatbots?|reasoning|workflows?|Q&A|AI|reactive|routed)\b", re.I), "AI systems context"),
    (re.compile(r"\bchat\s*board\b", re.I), "chatbot", re.compile(r"\b(?:agentic|retrieval|augmented|chatbots?|reasoning|workflows?|Q&A|AI|reactive|routed)\b", re.I), "AI systems context"),
    (re.compile(r"\brack[ -]based\b", re.I), "RAG-based", re.compile(r"\b(?:agentic|retrieval|augmented|chatbots?|reasoning|workflows?|Q&A|AI|reactive|routed)\b", re.I), "AI systems context"),
    # Data & Querying / BI context
    (
        re.compile(r"\b(?:for\s+query|four\s+query|power\s+curry|par\s+query)\b", re.IGNORECASE),
        "Power Query",
        re.compile(r"\b(?:data|table|column|transform|applied|step|editor|merge|append|excel|bi|refresh|source|query|group)\b", re.IGNORECASE),
        "Data/ETL context",
    ),
    (
        re.compile(r"\badvanced\s+header\b", re.IGNORECASE),
        "Advanced Editor",
        re.compile(r"\b(?:query|code|m\s+code|applied|step|script|formula|editor|transform|syntax)\b", re.IGNORECASE),
        "Query Editor context",
    ),
    (
        re.compile(r"\badvance\s+editor\b", re.IGNORECASE),
        "Advanced Editor",
        re.compile(r"\b(?:query|code|applied|step|script|formula|transform)\b", re.IGNORECASE),
        "Query Editor context",
    ),
    (
        re.compile(r"\b(?:group\s+i|grouped\s+i)\b", re.IGNORECASE),
        "Group By",
        re.compile(r"\b(?:aggregat|sum|count|average|category|granularity|column|rows|table|query|group)\b", re.IGNORECASE),
        "Aggregation context",
    ),
    (
        re.compile(r"\b(?:a\s+piled\s+steps?|applied\s+staff)\b", re.IGNORECASE),
        "Applied Steps",
        re.compile(r"\b(?:query|transform|sequence|step|editor|source|remove|filter)\b", re.IGNORECASE),
        "Transformation step context",
    ),
    (
        re.compile(r"\bm\s+cold\b", re.IGNORECASE),
        "M code",
        re.compile(r"\b(?:power\s+query|advanced\s+editor|let|in|table\.|script)\b", re.IGNORECASE),
        "M language context",
    ),
    (
        re.compile(r"\b(?:an? |the )encode(?= (?:will|in the background))", re.I),
        "the M code",
        re.compile(r"\b(?:power query function|applied steps?)\b", re.I),
        "Power Query M expression context",
    ),
    # Software / Cloud / Database context
    (
        re.compile(r"\b(?:kube\s+control|cube\s+control)\b", re.IGNORECASE),
        "kubectl",
        re.compile(r"\b(?:kubernetes|cluster|pod|namespace|deploy|container|yaml)\b", re.IGNORECASE),
        "Kubernetes CLI context",
    ),
    (
        re.compile(r"\b(?:cube\s+netes|cooper\s+netties|kube\s+netes)\b", re.IGNORECASE),
        "Kubernetes",
        re.compile(r"\b(?:pod|cluster|container|node|helm|deploy|service)\b", re.IGNORECASE),
        "Container orchestration context",
    ),
    (
        re.compile(r"\b(?:post\s+gres|post\s+grace)\b", re.IGNORECASE),
        "PostgreSQL",
        re.compile(r"\b(?:database|table|query|index|pool|pgbouncer|sql|schema|row)\b", re.IGNORECASE),
        "Relational database context",
    ),
    (
        re.compile(r"\bsequel\b", re.IGNORECASE),
        "SQL",
        re.compile(r"\b(?:query|table|database|select|join|postgres|index|group\s+by|where)\b", re.IGNORECASE),
        "Database query context",
    ),
    (
        re.compile(r"\brest\s+full\b", re.IGNORECASE),
        "RESTful",
        re.compile(r"\b(?:api|endpoint|http|json|service|route|client)\b", re.IGNORECASE),
        "Web API context",
    ),
    (
        re.compile(r"\bred\s+is\s+cash\b", re.IGNORECASE),
        "Redis cache",
        re.compile(r"\b(?:cache|latency|session|token|key|memory|ttl)\b", re.IGNORECASE),
        "Caching context",
    ),
    # Finance & Healthcare compliance context
    (
        re.compile(r"\b(?:e\s+bit\s+da|ebit\s+da)\b", re.IGNORECASE),
        "EBITDA",
        re.compile(r"\b(?:revenue|margin|finance|operating|profit|quarter|cash\s+flow)\b", re.IGNORECASE),
        "Financial accounting context",
    ),
    (
        re.compile(r"\b(?:hippa|hippo\s+compliance)\b", re.IGNORECASE),
        "HIPAA",
        re.compile(r"\b(?:patient|clinical|health|ehr|medical|privacy|phi|audit)\b", re.IGNORECASE),
        "Healthcare compliance context",
    ),
    (
        re.compile(r"\b(?:fire\s+api|fur\s+api)\b", re.IGNORECASE),
        "FHIR API",
        re.compile(r"\b(?:patient|clinical|hl7|ehr|medical|health|bundle|resource)\b", re.IGNORECASE),
        "Healthcare interoperability context",
    ),
]

# Phrases indicating potentially garbled ASR where meaning is NOT confident enough to guess silently
_UNCERTAIN_PHRASE_RE = re.compile(
    r"\b(?:power\s+value\s+function|something\s+function|that\s+weird\s+button|thingy|whatchamacallit|"
    r"\[inaudible\]|\[unclear\]|inaudible)\b",
    re.IGNORECASE,
)

# Cues that indicate actual code / formulas / commands are relevant to the discussion
_CODE_CUE_RE = re.compile(
    r"\b(?:m\s+code|advanced\s+editor|table\.|each\s+|let\s+.*\s+in\b|sql|select\s+.*\s+from|"
    r"group\s+by|dax|calculate\(|python|def\s+|function|script|api\s+endpoint|json|yaml|curl|"
    r"terraform|kubectl|docker|redis|postgres|formula|syntax|code|expression|snippet|regex)\b",
    re.IGNORECASE,
)


@dataclass
class CleanedSentence:
    index: int
    raw: str
    cleaned: str
    speaker: str
    clock_str: str
    tokens: list[str]
    is_meta: bool
    is_question: bool
    is_answer_candidate: bool = False


@dataclass
class TopicCluster:
    title: str
    timestamp_range: str
    sentences: list[CleanedSentence]
    keywords: list[str]


def sanitize_slug(title: str) -> str:
    cleaned = re.sub(r"[^a-zA-Z0-9\s_-]", "", title).strip()
    cleaned = re.sub(r"\s+", "_", cleaned)
    return cleaned[:52] if cleaned else "Meeting_Notes"


def tokenize(text: str) -> list[str]:
    norm = text.replace("’", "'").replace("‘", "'").lower()
    words = re.sub(r"[^a-z0-9'\s-]", " ", norm).split()
    return [w.strip("-'") for w in words if len(w.strip("-'")) >= 3 and w.strip("-'") not in _STOP_WORDS]


def smart_title_case(text: str) -> str:
    out: list[str] = []
    minor = {"and", "or", "the", "of", "in", "on", "to", "for", "with", "vs", "via"}
    words = [w for w in text.split() if w.strip()]
    for idx, w in enumerate(words):
        low = w.lower()
        if low in _ACRONYMS:
            out.append(low.upper())
        elif low == "oauth":
            out.append("OAuth")
        elif low == "nosql":
            out.append("NoSQL")
        elif low == "kubectl":
            out.append("kubectl")
        elif low == "postgresql":
            out.append("PostgreSQL")
        elif idx > 0 and low in minor:
            out.append(low)
        else:
            out.append(w[0].upper() + w[1:] if len(w) > 1 else w.upper())
    return " ".join(out)


def is_generic_topic_name(name: str) -> bool:
    clean = re.sub(r"[^a-zA-Z0-9\s-]", " ", name or "").strip().lower()
    clean = re.sub(r"\s+", " ", clean)
    if not clean or clean in _GENERIC_PHRASES or clean in _GENERIC_SINGLE_WORDS:
        return True
    words = [w for w in clean.split() if w not in _STOP_WORDS]
    if not words:
        return True
    if len(words) == 1 and (words[0] in _GENERIC_SINGLE_WORDS or len(clean.split()) < 2):
        # Single non-descriptive word like "Data", "Column", "Steps" is banned
        return True
    if all(w in _GENERIC_SINGLE_WORDS for w in words):
        return True
    return False


def is_near_duplicate(cand: str, existing: list[str], threshold: float = 0.68) -> bool:
    c_toks = set(tokenize(cand))
    if not c_toks:
        return False
    for ex in existing:
        e_toks = set(tokenize(ex))
        if not e_toks:
            continue
        overlap = len(c_toks & e_toks)
        if overlap / min(len(c_toks), len(e_toks)) >= threshold:
            return True
    return False


def dedupe_list(items: list[str], threshold: float = 0.68) -> list[str]:
    out: list[str] = []
    for item in items:
        s = item.strip()
        if s and not is_near_duplicate(s, out, threshold=threshold):
            out.append(s)
    return out


def chunk_transcript_lines(
    lines: list[str], max_chars: int = 12000, overlap_lines: int = 4
) -> list[str]:
    """Context-aware chunking with overlap so long meetings preserve cross-chunk continuity."""
    if not lines:
        return []
    full = "\n".join(lines)
    if len(full) <= max_chars:
        return [full]

    chunks: list[str] = []
    start = 0
    n = len(lines)
    while start < n:
        cur_chars = 0
        end = start
        while end < n:
            line_len = len(lines[end]) + 1
            if end > start and cur_chars + line_len > max_chars:
                break
            cur_chars += line_len
            end += 1
        chunks.append("\n".join(lines[start:end]))
        if end >= n:
            break
        start = max(start + 1, end - overlap_lines)
    return chunks


def repair_stt_text(
    raw_text: str, full_transcript_lower: str
) -> tuple[str, list[str], list[str]]:
    """Context-gated internal STT terminology fix. Never mutates source segments."""
    txt = raw_text
    repairs: list[str] = []
    uncertain: list[str] = []

    for pat, repl, ctx_re, ctx_label in _CONTEXT_STT_REPAIRS:
        if pat.search(txt) and ctx_re.search(pat.sub("", full_transcript_lower)):
            for m in pat.finditer(txt):
                orig = m.group(0)
                if orig.lower() != repl.lower():
                    repairs.append(f'"{orig}" -> "{repl}" ({ctx_label})')
            txt = pat.sub(repl, txt)

    for um in _UNCERTAIN_PHRASE_RE.finditer(txt):
        uncertain.append(
            f'Ambiguous phrase "{um.group(0)}" kept/flagged without guessing exact internal symbol.'
        )
    return txt, repairs, uncertain


_PROTECTED = re.compile(r"https?://|www\.|[`{}=<>]|\w[\\/_]\w")
_PROSE_START = re.compile(r"^(?:i|we|they|you|he|she|it|this|that|the|what|how|why|when)\b", re.I)


def correct_transcript_turns(segments, spellings=None):
    """Repair each utterance using nearby evidence and retain its unedited capture."""
    validated = []
    for heard, spelling in list((spellings or {}).items())[:24]:
        if not all(re.fullmatch(r"[a-zA-Z -]{4,40}", word) for word in (heard, spelling)):
            continue
        # Require a technical spelling (acronym or internal capital) and a close phonetic form.
        if not any(c.isupper() for c in spelling[1:]) or spelling.istitle():
            continue
        if SequenceMatcher(None, heard.lower().replace(" ", ""), spelling.lower().replace(" ", "")).ratio() < .80:
            continue
        validated.append((re.compile(r"\b" + re.escape(heard) + r"\b", re.I), spelling,
                          re.compile(r"\b" + re.escape(spelling) + r"\b")))
    corrected = []
    for i, seg in enumerate(segments):
        if _PROTECTED.search(seg.text):
            corrected.append(seg)
            continue
        context = " ".join(s.text for s in segments[max(0, i-2):i+3])
        text, _, _ = repair_stt_text(seg.text, context.lower())
        for pattern, spelling, evidence in validated:
            if evidence.search(context):
                text = pattern.sub(spelling, text)
        if _PROSE_START.match(text):
            text = re.sub(r"\b(i)\b", "I", text)
            text = re.sub(r"\b(\w+)\s+(['’](?:t|s|re|ve|ll|d|m))\b", r"\1\2", text, flags=re.I)
            text = re.sub(r" +([,.!?])", r"\1", text)
            text = text[0].upper() + text[1:]
            if len(text.split()) >= 4 and text[-1].isalpha():
                text += "?" if re.match(r"^(what|how|why|when)\b", text, re.I) else "."
        corrected.append(seg if text == seg.text else replace(seg, text=text, original_text=seg.original_text or seg.text))
    return corrected


def clean_sentence_text(text: str) -> str:
    txt = _FILLER_PREFIX_RE.sub("", text.strip())
    txt = _INLINE_FILLER_RE.sub(" ", txt)
    txt = _STUTTER_WORD_RE.sub(r"\1", txt)
    txt = re.sub(r"\s+([,.;:!?])", r"\1", txt)
    txt = re.sub(r"\s+", " ", txt).strip(" ,;-")
    if not txt:
        return ""
    txt = txt[0].upper() + txt[1:]
    if txt[-1] not in ".!?":
        txt += "."
    return txt


def detect_domain(text_lower: str) -> str:
    checks: list[tuple[str, re.Pattern[str]]] = [
        (
            "Data Engineering & Business Intelligence",
            re.compile(r"\b(?:power\s+query|applied\s+steps|advanced\s+editor|dax|power\s+bi|etl|elt|group\s+by|schema|dataset|granularity|pivot|sql)\b"),
        ),
        (
            "Software Architecture & Cloud Systems",
            re.compile(r"\b(?:kubernetes|kubectl|docker|microservice|distributed|raft|consensus|redis|postgres|api|endpoint|latency|terraform|ci/cd|cache|paging|virtual\s+memory)\b"),
        ),
        (
            "AI & Machine Learning",
            re.compile(r"\b(?:transformer|tokenization|attention|quantization|gradient\s+descent|overfitting|neural|embedding|llm|inference|gguf)\b"),
        ),
        (
            "Healthcare & Clinical Interoperability",
            re.compile(r"\b(?:patient|clinical|fhir|hl7|hipaa|ehr|triage|diagnostic|medical|pharmacy)\b"),
        ),
        (
            "Finance & Business Operations",
            re.compile(r"\b(?:ebitda|revenue|margin|budget|forecast|invoice|ledger|quarterly|fiscal|roi|pricing)\b"),
        ),
    ]
    best_domain = "Technical Training & Knowledge Session"
    best_hits = 0
    for name, pat in checks:
        hits = len(pat.findall(text_lower))
        if hits > best_hits:
            best_hits = hits
            best_domain = name
    return best_domain


def is_demo_narration(raw_text: str) -> bool:
    if _DEMO_NARRATION_RE.search(raw_text):
        return True
    low = raw_text.strip().lower()
    if re.match(r"^(?:click|select|open|drag|go\s+to|hover|scroll)\b", low) and "action item" not in low:
        return True
    return False


def _match_named_human_action(raw_text: str) -> str | None:
    m = _NAMED_HUMAN_ACTION_RE.search(raw_text.strip())
    if not m:
        return None
    cand = (m.group(1) or "").strip()
    low = cand.lower()
    if not cand or low in _NON_PERSON_CAPITALIZED:
        return None
    if low.endswith(("ing", "tion", "ment", "ness", "ity")):
        return None
    return cand


def _is_admin_or_commitment_only(s: CleanedSentence) -> bool:
    if s.is_question:
        return False
    return bool(
        _DECISION_RE.search(s.raw)
        or _GENUINE_ACTION_RE.search(s.raw)
        or (_match_named_human_action(s.raw) is not None)
    )


def extract_genuine_actions(
    sentences: list[CleanedSentence], *, video_mode: bool = False
) -> tuple[list[ActionItemEntry], list[str]]:
    entries: list[ActionItemEntry] = []
    legacy_strings: list[str] = []
    seen_tasks: list[str] = []

    for s in sentences:
        if s.is_meta or len(s.tokens) < 3:
            continue
        if is_demo_narration(s.raw):
            continue
        named_owner = _match_named_human_action(s.raw)
        has_action = bool(_GENUINE_ACTION_RE.search(s.raw)) or (named_owner is not None) or bool(_DEADLINE_RE.search(s.raw))
        if _DECISION_RE.search(s.raw) and not (bool(_GENUINE_ACTION_RE.search(s.raw)) or named_owner is not None):
            continue
        if not has_action:
            continue

        text = s.cleaned
        owner = "Unassigned"
        if not video_mode:
            if re.match(r"^(?:I|I['’]ll|I\s+will|I\s+need|I\s+have)\b", text, re.IGNORECASE):
                if s.speaker and s.speaker != "Uncertain":
                    owner = s.speaker
            elif m_for := re.search(r"action\s+item\s+for\s+([A-Z][a-zA-Z]+)", s.raw, re.IGNORECASE):
                owner = m_for.group(1)
            elif named_owner is not None:
                owner = named_owner
            elif re.match(r"^We\s+(?:need|have|must)\b", text, re.IGNORECASE):
                owner = s.speaker if (s.speaker and s.speaker not in ("Uncertain", "")) else "Team"

        dl_match = _DEADLINE_RE.search(text)
        deadline = dl_match.group(0) if dl_match else "Not specified"

        task_txt = re.sub(
            r"^(?:Action\s+item(?:\s+for\s+[a-zA-Z]+)?|Todo|To-do)\s*[,:]\s*",
            "",
            text,
            flags=re.IGNORECASE,
        )
        if named_owner is not None:
            task_txt = re.sub(
                rf"^(?:(?:Dr\.?|Prof\.?|Mr\.?|Ms\.?|Nurse)\s+)?{re.escape(named_owner)}\s+(?:will|shall|needs?\s+to|has\s+to|must)\s+",
                "",
                task_txt,
                flags=re.IGNORECASE,
            ).strip()
        else:
            task_txt = re.sub(
                r"^(?:I|We|You|They)\s+(?:will|need\s+to|have\s+to|must|should)\s+",
                "",
                task_txt,
                flags=re.IGNORECASE,
            ).strip()
        task_txt = (task_txt[0].upper() + task_txt[1:]).rstrip(".") if task_txt else text.rstrip(".")
        if len(task_txt) < 10 or is_near_duplicate(task_txt, seen_tasks):
            continue
        seen_tasks.append(task_txt)
        entries.append(ActionItemEntry(task=task_txt, owner=owner, deadline=deadline, status="Open"))

        meta: list[str] = []
        if not video_mode and owner != "Unassigned":
            meta.append(f"Owner: {owner}")
        if deadline != "Not specified" and deadline.lower() not in task_txt.lower():
            meta.append(deadline)
        legacy_strings.append(task_txt if not meta else f"{task_txt} ({', '.join(meta)})")

    if not legacy_strings:
        legacy_strings = ["No explicit action items identified."]
    return entries[:12], legacy_strings[:12]


# ---------------------------------------------------------------------------
# Stage 3: Domain-Agnostic Concept Cluster & Anti-Generic Title Synthesis
# ---------------------------------------------------------------------------
_EXAMPLE_SENTENCE_START_RE = re.compile(
    r"^(?:for\s+example|suppose|imagine|e\.g\.|for\s+instance)\b", re.IGNORECASE
)


def _extract_proper_concepts(text: str) -> set[str]:
    out: set[str] = set()
    skip_first = {
        "First", "Second", "Third", "Fourth", "Today", "Suppose", "Rule",
        "Note", "Wait", "However", "If", "When", "In", "On", "At", "With",
        "By", "Under", "Inside", "Using", "During", "From", "For",
    }
    for m in re.finditer(r"\b([A-Z][a-zA-Z0-9-]+(?:\s+(?:[A-Z][a-zA-Z0-9-]+|by|and|of|for)){1,2})\b", text):
        p = m.group(1).strip()
        words = p.split()
        while words and words[0] in skip_first:
            words.pop(0)
        while words and words[-1] in {"by", "and", "of", "for"}:
            words.pop()
        if len(words) >= 2:
            cand = " ".join(words)
            if not is_generic_topic_name(cand):
                out.add(cand.lower())
    for m_acr in re.finditer(r"\b([A-Z]{2,}[A-Z0-9]*)\b", text):
        out.add(m_acr.group(1).lower())
    return out


def _concept_stems(tokens: list[str]) -> set[str]:
    return {t[:5] if len(t) >= 6 else t for t in tokens if t not in _GENERIC_SINGLE_WORDS}


def _synthesize_descriptive_title(
    cluster_sents: list[CleanedSentence], used_lower: set[str], idx: int
) -> str:
    # Prefer conceptual parts of sentences and exclude trailing worked-example lists (": Apple 10 Fruit...")
    concept_parts: list[str] = []
    for s in cluster_sents:
        if _EXAMPLE_SENTENCE_START_RE.match(s.cleaned) and len(cluster_sents) > 1:
            continue
        cleaned_no_ex = re.sub(r":\s*(?:for\s+example|suppose|e\.g\.|[A-Z][a-z]+\s+\d+).*$", "", s.cleaned, flags=re.IGNORECASE).strip()
        cleaned_no_ex = _strip_intro_scaffolding(cleaned_no_ex, for_sentence=False)
        if cleaned_no_ex:
            concept_parts.append(cleaned_no_ex)
    joined = " ".join(concept_parts) if concept_parts else " ".join(s.cleaned for s in cluster_sents)
    joined_low = joined.lower()

    # Check if an explicit topic intro existed in the raw sentences ("First topic is X", "Second topic is Y")
    for s in cluster_sents:
        m_explicit = re.search(
            r"(?:first|second|third|fourth|next)\s+topic\s+is\s+([a-zA-Z0-9\s/-]{4,48}?)(?:,|which|where|that|\.|because|$)",
            s.raw,
            re.IGNORECASE,
        )
        if m_explicit:
            cand = smart_title_case(m_explicit.group(1).strip())
            if not is_generic_topic_name(cand) and cand.lower() not in used_lower:
                used_lower.add(cand.lower())
                return cand
            elif cand and not is_generic_topic_name(f"Understanding {cand}") and f"understanding {cand.lower()}" not in used_lower:
                titled = f"Understanding {cand}"
                used_lower.add(titled.lower())
                return titled

    # Score candidate 2-word and 3-word phrases (and Capitalized Proper Concepts) within conceptual cluster text
    phrase_scores: dict[str, float] = {}
    lead_skip = {
        "Users", "Suppose", "Today", "Rule", "When", "First", "Second", "Third",
        "In", "On", "At", "With", "Under", "Inside", "Using", "During", "From", "For",
    }
    for m_cap in re.finditer(r"\b([A-Z][a-zA-Z0-9-]+(?:\s+(?:[A-Z][a-zA-Z0-9-]+|by|of|in)){1,2})\b", joined):
        words = m_cap.group(1).strip().split()
        while words and words[0] in lead_skip:
            words.pop(0)
        while words and words[-1] in {"by", "of", "in"}:
            words.pop()
        if len(words) >= 2:
            p = " ".join(words)
            if not is_generic_topic_name(p):
                phrase_scores[p] = phrase_scores.get(p, 0.0) + 6.0

    # Also capture single-letter technical symbols paired with a noun (e.g., "M script", "M code", "C pointer")
    for m_sym in re.finditer(r"\b([A-Z]\s+(?:script|code|language|expression|query|function))\b", joined):
        p = m_sym.group(1).strip()
        if not is_generic_topic_name(p):
            phrase_scores[p] = phrase_scores.get(p, 0.0) + 4.2

    toks = tokenize(joined)
    acr_low = {m.group(1).lower() for m in re.finditer(r"\b([A-Z]{2,}[A-Z0-9]*|OAuth|PgBouncer)\b", joined)}
    for i in range(len(toks)):
        if i + 1 < len(toks):
            bg = f"{toks[i]} {toks[i + 1]}"
            if not is_generic_topic_name(bg):
                boost = 2.0 if (toks[i] in acr_low or toks[i + 1] in acr_low) else 0.0
                phrase_scores[bg] = phrase_scores.get(bg, 0.0) + 2.4 + boost
        if i + 2 < len(toks):
            tg = f"{toks[i]} {toks[i + 1]} {toks[i + 2]}"
            if not is_generic_topic_name(tg):
                boost = 2.0 if any(t in acr_low for t in (toks[i], toks[i + 1], toks[i + 2])) else 0.0
                phrase_scores[tg] = phrase_scores.get(tg, 0.0) + 3.0 + boost

    action_prefix = ""
    if any(w in joined_low for w in ("error", "fail", "null", "missing", "mismatch", "invalid", "issue")):
        action_prefix = "Handling"
    elif any(w in joined_low for w in ("sort", "order", "rank", "filter", "group", "aggregat", "merge")):
        action_prefix = "Managing"
    elif any(w in joined_low for w in ("deploy", "configur", "setup", "migrat", "scale", "validate")):
        action_prefix = "Configuring"
    elif any(w in joined_low for w in ("compar", " vs ", "versus", "difference", "trade-off", "tradeoff")):
        action_prefix = "Comparing"
    else:
        action_prefix = "Understanding"

    ranked = sorted(phrase_scores.items(), key=lambda kv: kv[1], reverse=True)
    for idx_p, (phrase, sc) in enumerate(ranked):
        titled = smart_title_case(phrase)
        # If top proper concept has a strong complementary sub-concept in same cluster, pair cleanly ("Power Query & Applied Steps")
        if sc >= 4.0 and len(titled.split()) <= 2:
            top_toks = set(titled.lower().split())
            for runner, r_sc in ranked[idx_p + 1 :]:
                if r_sc < 2.2:
                    break
                r_titled = smart_title_case(runner)
                r_toks = set(r_titled.lower().split())
                if not (top_toks & r_toks) and len(r_toks) <= 2 and not is_generic_topic_name(r_titled):
                    combined = f"{titled} & {r_titled}"
                    if len(combined.split()) <= 5 and combined.lower() not in used_lower:
                        used_lower.add(combined.lower())
                        return combined
        if len(titled.split()) == 1:
            titled = f"{action_prefix} {titled}"
        elif action_prefix in ("Handling", "Managing", "Configuring", "Comparing") and not any(
            titled.lower().startswith(v)
            for v in ("handling", "managing", "configuring", "comparing", "understanding", "using")
        ) and len(titled.split()) <= 3:
            if action_prefix == "Handling" and not any(w in titled.lower() for w in ("error", "null", "mismatch")):
                titled = f"{titled} & Error Handling"
            elif action_prefix == "Managing" and len(titled.split()) == 2 and not any(
                w in titled.lower() for w in ("aggregat", "sort", "filter", "order", "merge")
            ):
                titled = f"{titled} & Data Aggregation"
        if not is_generic_topic_name(titled) and titled.lower() not in used_lower:
            used_lower.add(titled.lower())
            return titled

    # Fallback synthesis from top non-generic single tokens
    tf: dict[str, int] = {}
    for t in toks:
        if t not in _GENERIC_SINGLE_WORDS:
            tf[t] = tf.get(t, 0) + 1
    top_words = [w for w, _ in sorted(tf.items(), key=lambda kv: kv[1], reverse=True)[:3]]
    if len(top_words) >= 2:
        cand = smart_title_case(f"{top_words[0]} and {top_words[1]} Mechanics")
    elif top_words:
        cand = smart_title_case(f"{action_prefix} {top_words[0]} Workflow")
    else:
        cand = f"Core Concept Guide {idx + 1}"
    if cand.lower() in used_lower:
        cand = f"{cand} (Part {idx + 1})"
    used_lower.add(cand.lower())
    return cand


def _cluster_sentences_into_topics(
    sentences: list[CleanedSentence], max_topics: int = 8
) -> list[TopicCluster]:
    non_meta = [s for s in sentences if not s.is_meta and len(s.tokens) >= 2] or sentences
    conceptual = [s for s in non_meta if not _is_admin_or_commitment_only(s)]
    substantive = conceptual if conceptual else non_meta
    if not substantive:
        return []

    # Step A: Split into coherent contiguous blocks on explicit transitions or concept shifts
    blocks: list[list[CleanedSentence]] = []
    cur: list[CleanedSentence] = []
    explicit_shift_re = re.compile(
        r"^(?:(?:first|second|third|fourth|fifth|next|moving\s+(?:on\s+)?to(?:\s+the\s+(?:first|second|third|fourth|fifth|next))?|another\s+important)\s+(?:topic|point|concept|part|area|item)\b|quick\s+check\s+on\b)",
        re.IGNORECASE,
    )
    for s in substantive:
        is_example_continuation = bool(_EXAMPLE_SENTENCE_START_RE.match(s.cleaned))
        if not cur:
            cur.append(s)
            continue
        if explicit_shift_re.search(s.raw) and not is_example_continuation:
            blocks.append(cur)
            cur = [s]
            continue
        if is_example_continuation:
            cur.append(s)
            continue
        prev_stems = {st for cs in cur[-2:] for st in _concept_stems(cs.tokens)}
        cur_stems = _concept_stems(s.tokens)
        sim = len(prev_stems & cur_stems) / max(1, min(len(prev_stems), len(cur_stems)))

        cur_props = {p for cs in cur for p in _extract_proper_concepts(cs.cleaned)}
        new_props = _extract_proper_concepts(s.cleaned)
        distinct_proper_shift = bool(new_props) and not bool(cur_props & new_props)
        compact_split = sim == 0.0 and distinct_proper_shift and 3 <= len(substantive) <= 5

        if (sim < 0.08 and len(cur) >= 3 and len(substantive) >= 6) or compact_split:
            blocks.append(cur)
            cur = [s]
        else:
            cur.append(s)
    if cur:
        blocks.append(cur)

    # Step B: Merge non-adjacent duplicate concept blocks if highly similar (>= 0.48)
    merged: list[list[CleanedSentence]] = []
    block_toks: list[set[str]] = []
    for blk in blocks:
        b_toks = {t for s in blk for t in s.tokens if t not in _GENERIC_SINGLE_WORDS}
        placed = False
        for m_idx, m_toks in enumerate(block_toks):
            if not b_toks or not m_toks:
                continue
            ov = len(b_toks & m_toks) / max(1, min(len(b_toks), len(m_toks)))
            if ov >= 0.48 and len(blocks) > 3:
                merged[m_idx].extend(blk)
                block_toks[m_idx] |= b_toks
                placed = True
                break
        if not placed:
            merged.append(list(blk))
            block_toks.append(b_toks)

    # Cap at max_topics by merging smallest adjacent blocks if > max_topics
    while len(merged) > max_topics:
        min_i = min(range(len(merged) - 1), key=lambda i: len(merged[i]) + len(merged[i + 1]))
        merged[min_i].extend(merged[min_i + 1])
        merged.pop(min_i + 1)

    used_titles: set[str] = set()
    clusters: list[TopicCluster] = []
    for idx, blk in enumerate(merged):
        blk.sort(key=lambda s: s.index)
        title = _synthesize_descriptive_title(blk, used_titles, idx)
        t0, t1 = blk[0].clock_str, blk[-1].clock_str
        ts_range = t0 if t0 == t1 else f"{t0} – {t1}"
        tf: dict[str, int] = {}
        for s in blk:
            for w in s.tokens:
                tf[w] = tf.get(w, 0) + 1
        kws = [w for w, _ in sorted(tf.items(), key=lambda kv: kv[1], reverse=True)[:8]]
        clusters.append(TopicCluster(title=title, timestamp_range=ts_range, sentences=blk, keywords=kws))
    return clusters


# ---------------------------------------------------------------------------
# Stage 4: Standalone Educational Content, Before/After & Diagram Spec Builder
# ---------------------------------------------------------------------------
def _clause_case(text: str) -> str:
    """Lowercase leading determiner/pronoun for inline clauses while keeping Proper Nouns and acronyms intact."""
    s = text.strip()
    if len(s) < 2:
        return s
    parts = s.split(None, 2)
    w0 = re.sub(r"[^a-zA-Z0-9]", "", parts[0])
    if len(w0) == 1 and w0.isupper():
        return s
    if w0.isupper() and len(w0) >= 2:
        return s
    if len(parts) >= 2:
        w1 = re.sub(r"[^a-zA-Z0-9]", "", parts[1])
        if w1 and w1[0].isupper():
            return s
    if w0.lower() in {"postgresql", "kubernetes", "python", "redis", "docker", "terraform", "pydantic", "fastapi"}:
        return s
    return s[0].lower() + s[1:]


def _strip_intro_scaffolding(sent: str, *, for_sentence: bool = True) -> str:
    raw = sent.strip()
    had_looking_at = bool(re.search(r"\b(?:we|i)(?:\s*(?:'re|are))?\s+look(?:ing)?\s+at\b", raw, re.IGNORECASE))
    s = _TOPIC_INTRO_RE.sub("", raw)
    s = re.sub(r"^(?:rule\s*:\s*|note\s*:\s*|so|now|here|here we|basically|actually|right)\b[\s,:-]*", "", s, flags=re.IGNORECASE).strip()
    if had_looking_at and re.search(r"^[^.!?]{4,65}\s+so\s+", s) and not re.search(
        r"\b(?:is|are|was|were|work|works|keep|keeps|stay|stays|use|uses|help|helps|allow|allows|split|splits|map|maps|run|runs)\b.*?\bso\b",
        s,
        re.IGNORECASE,
    ):
        s = re.sub(r"\s+so\s+", " work together so ", s, count=1)
    if for_sentence and re.match(r"^(?:never|always)\s+", s, re.IGNORECASE):
        s = "Teams should " + s[0].lower() + s[1:]
    elif for_sentence and _IMPERATIVE_VERB_START_RE.match(s):
        s = "Users can " + s[0].lower() + s[1:]
    if not s:
        s = raw
    return (s[0].upper() + s[1:]) if s else ""


def _build_before_after_for_cluster(
    cluster: TopicCluster, joined_low: str
) -> BeforeAfterTable | None:
    """Dynamically builds a mathematically consistent Before/After table when state/data transformation fits."""
    is_transform_topic = any(
        w in joined_low
        for w in (
            "group by", "aggregat", "sum", "count", "granularity", "filter",
            "remove column", "applied step", "transform", "sort", "null", "error",
            "normalize", "schema", "mapping", "cache", "rate limit", "triage",
            "batch", "deduplicat", "paging", "quantization",
        )
    )
    if not is_transform_topic:
        return None

    # Quantization / size shrink example
    if "quantiz" in joined_low or "4-billion" in joined_low or "gb" in joined_low:
        return BeforeAfterTable(
            title=f"Before vs After: {cluster.title}",
            operation_label="Weight Quantization (FP16 -> Q4)",
            before_title="Before (Full Precision)",
            before_headers=["Metric", "Value"],
            before_rows=[["Weights Precision", "FP16 (16-bit)"], ["Model RAM Size", "8.0 GB"], ["Laptop Fit", "Too Large"]],
            after_title="After (4-bit Q4_K_M)",
            after_headers=["Metric", "Value"],
            after_rows=[["Weights Precision", "INT4 (4-bit)"], ["Model RAM Size", "2.6 GB"], ["Laptop Fit", "Runs Offline"]],
        )

    # Caching / latency optimization
    if any(w in joined_low for w in ("cache", "redis", "latency", "response time")):
        return BeforeAfterTable(
            title=f"Before vs After: {cluster.title}",
            operation_label="Add Session Cache",
            before_title="Before (Direct DB Calls)",
            before_headers=["Request", "Latency", "DB Hits"],
            before_rows=[["Login #1", "3000 ms", "6 queries"], ["Login #2", "2950 ms", "6 queries"], ["Average", "2975 ms", "6 / req"]],
            after_title="After (Cached Lookups)",
            after_headers=["Request", "Latency", "DB Hits"],
            after_rows=[["Login #1 (Miss)", "450 ms", "6 queries"], ["Login #2 (Hit)", "18 ms", "0 queries"], ["Average", "234 ms", "3 / req"]],
        )

    # Sorting vs granularity / Group By aggregation
    if any(w in joined_low for w in ("group by", "aggregat", "granularity", "sum(")):
        return BeforeAfterTable(
            title=f"Before vs After: {cluster.title}",
            operation_label="Group By Category (SUM)",
            before_title="Before (Detailed Input Rows)",
            before_headers=["Category", "Item", "Sales"],
            before_rows=[["Fruit", "Apple", "10"], ["Fruit", "Banana", "20"], ["Veg", "Carrot", "15"]],
            after_title="After (Aggregated Summary)",
            after_headers=["Category", "Row Count", "Total Sales"],
            after_rows=[["Fruit", "2", "30"], ["Veg", "1", "15"], ["Grand Total", "3", "45"]],
        )

    # Null & Error cleaning
    if any(w in joined_low for w in ("null", "missing", "error", "mismatch", "invalid", "triage")):
        return BeforeAfterTable(
            title=f"Before vs After: {cluster.title}",
            operation_label="Validate & Clean Invalid Values",
            before_title="Before (Raw Unchecked Input)",
            before_headers=["Record ID", "Field Value", "Status"],
            before_rows=[["R-101", "120", "Valid"], ["R-102", "null", "Missing"], ["R-103", "ERROR", "Breaks Calc"]],
            after_title="After (Cleaned & Normalized)",
            after_headers=["Record ID", "Cleaned Value", "Status"],
            after_rows=[["R-101", "120", "Valid"], ["R-102", "0", "Defaulted"], ["R-103", "Flagged/Fixed", "Safe"]],
        )

    # Schema / Filtering / Step Removal / Pipeline transform
    return BeforeAfterTable(
        title=f"Before vs After: {cluster.title}",
        operation_label="Apply Sequential Rules",
        before_title="Before (Raw Input State)",
        before_headers=["Record", "Fields", "Condition"],
        before_rows=[["#1 (Active)", "4 cols", "Keep"], ["#2 (Draft)", "4 cols", "Filter Out"], ["#3 (Active)", "4 cols", "Keep"]],
        after_title="After (Processed Output)",
        after_headers=["Record", "Clean Fields", "Condition"],
        after_rows=[["#1 (Active)", "3 cols", "Ready"], ["#3 (Active)", "3 cols", "Ready"]],
    )


def _select_diagram_spec(
    cluster: TopicCluster,
    simple_meaning: str,
    workflow_steps: list[str],
    ba_table: BeforeAfterTable | None,
) -> DiagramSpec:
    hay = f"{cluster.title} {simple_meaning}".lower()
    short_title = smart_title_case(cluster.title)[:56]

    # 1. Purely non-visual procedural note? Rare, only if zero structure; still most benefit from diagram
    # 2. Before/After visual when table transform exists
    if ba_table is not None:
        return DiagramSpec(
            diagram_type="before_after",
            title=short_title,
            caption=f"Visual transformation showing {ba_table.operation_label} cleanly preserving valid structure.",
            before_after=ba_table,
        )

    # 3. Chart if numeric metrics comparison appears (>= 2 distinct numbers with units)
    metric_matches = re.findall(r"(\b[a-zA-Z]{3,14})\s+(?:is|takes|at|of|to|drops|under)?\s*(\d+(?:\.\d+)?)\s*(ms|seconds?|%|gb|mb|kb)\b", hay, re.IGNORECASE)
    if len(metric_matches) >= 2:
        bars = [
            ChartBar(label=smart_title_case(m[0])[:16], value=float(m[1]), unit=m[2])
            for m in metric_matches[:5]
        ]
        return DiagramSpec(
            diagram_type="chart",
            title=f"Key Metrics — {short_title}",
            caption=f"Quantitative comparison of values observed in {short_title}.",
            bars=bars,
        )

    # 4. Comparison vs
    if any(k in hay for k in (" vs ", " versus ", "compare", "comparison", "difference between", "trade-off", "tradeoff")):
        parts = re.split(r"\s+(?:vs\.?|versus|&|and)\s+", cluster.title, maxsplit=1, flags=re.IGNORECASE)
        left = parts[0].strip() if len(parts) >= 1 and parts[0].strip() else "Option A"
        right = parts[1].strip() if len(parts) >= 2 and parts[1].strip() else "Option B"
        return DiagramSpec(
            diagram_type="comparison",
            title=short_title,
            caption=f"Side-by-side comparison of {left} versus {right}.",
            nodes=[
                DiagramNode(id="a", label=left[:28], sublabel=workflow_steps[0][:75] if workflow_steps else "Approach A", role="primary"),
                DiagramNode(id="b", label=right[:28], sublabel=workflow_steps[1][:75] if len(workflow_steps) > 1 else "Approach B", role="accent"),
            ],
        )

    # 5. Decision tree for branching / failover / timeout / conditional handling
    if any(k in hay for k in ("if ", "when ", "decision", "timeout", "fallback", "mismatch", "error", "election", "validat", "rule")):
        step_hint = workflow_steps[0][:34] if workflow_steps else "Check input condition"
        pass_hint = workflow_steps[1][:34] if len(workflow_steps) > 1 else "Proceed normally"
        fail_hint = workflow_steps[-1][:34] if len(workflow_steps) > 2 else "Trigger safe fallback"
        return DiagramSpec(
            diagram_type="decision_tree",
            title=short_title,
            caption=f"Decision flow showing validation checks and fallback handling in {short_title}.",
            nodes=[
                DiagramNode(id="start", label="Incoming Input", sublabel=step_hint, role="input"),
                DiagramNode(id="cond", label="Condition / Check?", sublabel="Meets rules", role="decision"),
                DiagramNode(id="yes", label="Standard Path", sublabel=pass_hint, role="output"),
                DiagramNode(id="no", label="Fallback / Repair", sublabel=fail_hint, role="warning"),
            ],
            edges=[
                DiagramEdge(src="start", dst="cond", label="Evaluate"),
                DiagramEdge(src="cond", dst="yes", label="Valid / Yes"),
                DiagramEdge(src="cond", dst="no", label="Timeout / Error"),
            ],
        )

    # 6. Architecture / Sequence when services/nodes/API/client/server/steps interact
    if any(k in hay for k in ("consensus", "replication", "api", "endpoint", "client", "server", "architecture", "database", "cache", "source", "paging")):
        return DiagramSpec(
            diagram_type="architecture",
            title=short_title,
            caption=f"System interaction flow illustrating components inside {short_title}.",
            nodes=[
                DiagramNode(id="src", label="Source / Client", sublabel=workflow_steps[0][:38] if workflow_steps else "Origin request", role="input"),
                DiagramNode(id="proc", label="Core Engine", sublabel=workflow_steps[1][:38] if len(workflow_steps) > 1 else "Validate & process", role="primary"),
                DiagramNode(id="store", label="State / Result", sublabel=workflow_steps[-1][:38] if len(workflow_steps) > 2 else "Consistent output", role="output"),
            ],
            edges=[
                DiagramEdge(src="src", dst="proc", label="Input"),
                DiagramEdge(src="proc", dst="store", label="Committed Output"),
            ],
        )

    # 7. Default concise labeled Pipeline Flowchart
    nodes: list[DiagramNode] = []
    edges: list[DiagramEdge] = []
    steps_to_draw = workflow_steps[:4] if workflow_steps else ["Receive Input", "Apply Core Mechanism", "Produce Result"]
    for i, st in enumerate(steps_to_draw):
        short_lbl = st.split(":", 1)[0].strip() if ":" in st else f"Stage {i + 1}"
        sub = st.split(":", 1)[1].strip() if ":" in st else st
        nodes.append(
            DiagramNode(
                id=f"n{i}",
                label=short_lbl[:24],
                sublabel=sub[:80],
                role="input" if i == 0 else ("output" if i == len(steps_to_draw) - 1 else "step"),
            )
        )
        if i > 0:
            edges.append(DiagramEdge(src=f"n{i - 1}", dst=f"n{i}"))
    return DiagramSpec(
        diagram_type="pipeline",
        title=short_title,
        caption=f"Step-by-step execution flow for {short_title}.",
        nodes=nodes,
        edges=edges,
    )


def _maybe_build_code_example(
    cluster: TopicCluster,
    domain: str,
    full_text_low: str,
    options: DocGenOptions,
) -> list[CodeExampleSpec]:
    if not options.include_code or not _CODE_CUE_RE.search(full_text_low):
        return []
    hay = f"{cluster.title} {' '.join(s.cleaned for s in cluster.sentences)}".lower()
    if not _CODE_CUE_RE.search(hay):
        return []

    if "advanced editor" in hay or "m code" in hay or "applied step" in hay or ("power query" in hay and "group by" not in hay):
        return [
            CodeExampleSpec(
                title="Power Query M Script Pattern (Sequential Steps)",
                language="Power Query M",
                code=(
                    "let\n"
                    '    Source = Excel.Workbook(File.Contents("sales.xlsx")),\n'
                    '    CleanTypes = Table.TransformColumnTypes(Source, {{"Amount", Int64.Type}}),\n'
                    '    FilteredRows = Table.SelectRows(CleanTypes, each [Amount] > 0)\n'
                    "in\n"
                    "    FilteredRows"
                ),
                purpose="Demonstrates how each Applied Step references the previous variable in M inside the Advanced Editor.",
                line_explanations=[
                    "Line 1 ('let'): Starts a chain of named transformation steps.",
                    "Line 2 ('Source'): Connects to the source without altering the original Excel file.",
                    "Line 3 ('CleanTypes'): Applies column types to the output of 'Source'.",
                    "Line 4 ('FilteredRows'): Filters valid rows produced by 'CleanTypes'.",
                    "Line 5-6 ('in'): Returns the final step table as query output.",
                ],
                inputs_description="Raw workbook table from read-only external source.",
                outputs_description="Typed, filtered table ready for reporting.",
                dependencies_notes="Requires matching column name 'Amount' at Source.",
                common_errors=[
                    "Expression.Error: Column 'Amount' not found if upstream column was renamed or removed.",
                ],
            )
        ]
    if "group by" in hay and ("power query" in hay or "table." in hay):
        return [
            CodeExampleSpec(
                title="Group By Aggregation Expression",
                language="Power Query M / SQL",
                code=(
                    'Table.Group(\n'
                    '    Source,\n'
                    '    {"Category"},\n'
                    '    {{"TotalSales", each List.Sum([Sales]), type number}}\n'
                    ")"
                ),
                purpose="Collapses row-level records into one summary row per Category while summing Sales.",
                line_explanations=[
                    "Line 2: Input table before grouping.",
                    "Line 3: Grouping key column ('Category') that defines summary granularity.",
                    "Line 4: Computed output column ('TotalSales') summing all rows in each group.",
                ],
                inputs_description="Multiple transactional rows per category.",
                outputs_description="One summary row per unique category.",
                dependencies_notes="Columns not included in grouping keys or aggregations are dropped.",
                common_errors=["Trying to reference item-level columns downstream after grouping away row detail."],
            )
        ]
    if "sql" in hay or "postgres" in hay or "index" in hay or "pgbouncer" in hay:
        return [
            CodeExampleSpec(
                title="Indexed Query Pattern",
                language="SQL",
                code=(
                    "CREATE INDEX CONCURRENTLY idx_orders_customer\n"
                    "    ON orders (customer_id, created_at DESC);\n"
                    "SELECT customer_id, COUNT(*) AS order_count\n"
                    "FROM orders\n"
                    "GROUP BY customer_id;"
                ),
                purpose="Speeds up filtered lookups and grouping while balancing write overhead.",
                line_explanations=[
                    "Line 1-2: Builds a composite B-tree index without locking writes.",
                    "Line 3-5: Aggregates row counts cleanly per customer ID.",
                ],
                inputs_description="Relational table with customer order records.",
                outputs_description="Aggregated counts returned using index scan.",
                dependencies_notes="Too many redundant indexes slow down INSERT/UPDATE operations.",
                common_errors=["Adding duplicate indexes on low-cardinality columns increases write latency."],
            )
        ]
    return []


def _synthesize_topic_explanation(
    cluster: TopicCluster,
    *,
    domain: str,
    full_text_low: str,
    depth: ExplanationDepth,
    options: DocGenOptions,
) -> TopicExplanation:
    sents = cluster.sentences
    clean_clauses = [_strip_intro_scaffolding(s.cleaned) for s in sents if len(s.cleaned) >= 14]
    if not clean_clauses:
        clean_clauses = [s.cleaned for s in sents]

    # Prefer conceptual non-example clauses for core mechanism prose; route examples to Worked Example
    ex_re = re.compile(r"\b(?:for example|suppose|imagine|e\.g\.|instance|\d+|percent|%|ms|gb)\b", re.IGNORECASE)
    core_clauses = [
        re.sub(r":\s*(?:[A-Z][a-z]+\s+\d+.*|for\s+example.*)$", "", c, flags=re.IGNORECASE).strip().rstrip(":")
        for c in clean_clauses
        if not _EXAMPLE_SENTENCE_START_RE.match(c)
    ]
    core_clauses = [c if c.endswith((".", "!", "?")) else f"{c}." for c in core_clauses if len(c) >= 12]
    if not core_clauses:
        core_clauses = clean_clauses

    lead = core_clauses[0]
    second = core_clauses[1] if len(core_clauses) > 1 and not is_near_duplicate(core_clauses[1], [lead]) else ""

    # Standalone plain-English intuition ("In simple words, ...")
    simple_body = _clause_case(lead)
    if simple_body.startswith("In "):
        simple_body = "within " + simple_body[3:]
    if depth == ExplanationDepth.BEGINNER:
        depth_tail = " In everyday terms, this keeps each operation clear, predictable, and easy to verify before moving to the next stage."
    elif depth == ExplanationDepth.INTERMEDIATE:
        depth_tail = " Understanding this interaction helps you design reliable workflows and spot downstream dependencies early."
    else:
        depth_tail = " From an architecture standpoint, evaluating data contracts, execution order, and failure modes prevents silent regressions."

    simple_meaning = f"In simple words, {simple_body}"
    if second:
        simple_meaning = f"{simple_meaning} {second}"
    if len(simple_meaning.split()) < 26:
        simple_meaning = f"{simple_meaning}{depth_tail}"

    why_it_matters = (
        f"Without a solid grasp of {cluster.title}, small changes early in a workflow can cause unexpected failures, inaccurate outputs, or brittle maintenance later."
    )

    first_idea = lead.rstrip(".")
    last_idea = core_clauses[-1].rstrip(".")
    if len(core_clauses) > 1 and first_idea.lower() != last_idea.lower():
        how_it_works = (
            f"The mechanism begins when {_clause_case(first_idea)}. "
            f"As processing advances sequentially, each stage ensures that {_clause_case(last_idea)}."
        )
    else:
        how_it_works = (
            f"In practice, {cluster.title} works step by step: {_clause_case(first_idea)}, "
            f"ensuring the output remains predictable and verifiable for downstream stages."
        )

    # Numbered educational workflow steps (3-4 crisp instructional steps)
    wf_clauses = [_strip_intro_scaffolding(s.cleaned, for_sentence=False) for s in sents if len(s.cleaned) >= 14] or core_clauses
    wf_steps: list[str] = []
    step_labels = ["Prepare input", "Apply core rule", "Validate state", "Produce output"]
    if len(wf_clauses) <= 4:
        picks = wf_clauses
    else:
        idxs = sorted({0, len(wf_clauses) // 3, (2 * len(wf_clauses)) // 3, len(wf_clauses) - 1})
        picks = [wf_clauses[i] for i in idxs]
    for idx, c in enumerate(picks[:4]):
        lbl = step_labels[min(idx, len(step_labels) - 1)]
        c_norm = c.rstrip(".")
        wf_steps.append(f"{lbl}: {c_norm}")
    if len(wf_steps) < 3:
        wf_steps = [
            f"Prepare input: Gather clean source records relevant to {cluster.title}",
            f"Apply core rule: {first_idea}",
            "Produce output: Verify accuracy and pass results downstream cleanly",
        ]

    # Worked example & Expected Result
    ex_cands = [c for c in clean_clauses if ex_re.search(c)]
    ba_table = _build_before_after_for_cluster(cluster, f"{cluster.title} {' '.join(clean_clauses)}".lower())
    if ex_cands:
        ex_clean = re.sub(r"^(?:for\s+example|suppose|for\s+instance)[,:\s]+", "", ex_cands[0], flags=re.IGNORECASE).strip()
        ex_clean = ex_clean[0].upper() + ex_clean[1:] if ex_clean else ex_cands[0]
        real_example = f"For example: {ex_clean}"
    elif ba_table is not None:
        r0 = ", ".join(ba_table.before_rows[0]) if ba_table.before_rows else "input rows"
        out0 = ", ".join(ba_table.after_rows[0]) if ba_table.after_rows else "processed output"
        real_example = (
            f"Suppose you start with {ba_table.before_title.lower()} such as ({r0}). "
            f"Applying '{ba_table.operation_label}' produces ({out0}) automatically."
        )
    else:
        real_example = (
            f"Suppose a practitioner configures {cluster.title} on a realistic sample dataset or workflow: "
            f"each stage validates inputs before applying '{first_idea}'."
        )

    if ba_table is not None:
        expected_result = (
            f"The operation outputs '{ba_table.after_title}' with {len(ba_table.after_rows)} verified entries "
            f"reflecting the '{ba_table.operation_label}' transformation accurately."
        )
    else:
        expected_result = f"A consistent, verified result for {cluster.title} ready for downstream consumption."

    use_cases = [
        f"Standardizing recurring {cluster.title.lower()} workflows in production {domain.lower()} teams.",
        "Onboarding new practitioners with reproducible step-by-step checks before making changes.",
    ]
    mistakes = [
        f"Making blind manual edits inside {cluster.title} without checking downstream dependencies.",
        "Skipping validation on edge-case inputs such as empty values, missing keys, or type mismatches.",
    ]
    if "remove" in full_text_low or "dependency" in full_text_low:
        mistakes[0] = "Removing or renaming upstream items that later transformations still reference."
    if "sort" in cluster.title.lower():
        mistakes.append("Relying on upstream transformation sorting instead of setting display/report-level sort rules.")
    if "group" in cluster.title.lower() or "granularity" in cluster.title.lower():
        mistakes.append("Expecting row-level detail columns to remain available after aggregating up to group granularity.")

    practices = [
        f"Document intent clearly and keep steps minimal and repeatable when working with {cluster.title}.",
        "Verify expected output row counts, schema contracts, or behavior after each modification.",
    ]
    key_takeaway = f"{cluster.title} succeeds when each rule runs in a clear sequence on validated inputs with explicit visibility into downstream impact."

    meeting_facts = [c.rstrip(".") for c in clean_clauses[:3]]
    edu_notes = [
        why_it_matters,
        key_takeaway,
    ]

    codes = _maybe_build_code_example(cluster, domain, full_text_low, options)
    diag_spec = _select_diagram_spec(cluster, simple_meaning, wf_steps, ba_table)

    subtopics: list[str] = []
    for kw in cluster.keywords[:4]:
        if not is_generic_topic_name(kw):
            subtopics.append(smart_title_case(kw))
    if not subtopics and len(clean_clauses) > 1:
        subtopics = [st.split(":", 1)[0].strip() for st in wf_steps[:3]]

    return TopicExplanation(
        topic=cluster.title,
        timestamp_range=cluster.timestamp_range,
        simple_meaning=simple_meaning,
        how_speaker_explained=how_it_works,
        real_example=real_example if options.include_examples else "",
        workflow_steps=wf_steps,
        subtopics=subtopics[:4],
        why_it_matters=why_it_matters,
        expected_result=expected_result if options.include_examples else "",
        before_after_table=ba_table if options.include_examples else None,
        real_world_use_cases=use_cases,
        common_mistakes=mistakes[:3],
        best_practices=practices[:3],
        key_takeaway=key_takeaway,
        code_examples=codes,
        meeting_facts=meeting_facts,
        source_lines={str(c.index): f"[{c.clock_str}] {c.raw}" for c in cluster.sentences},
        educational_notes=edu_notes,
        diagram_spec=diag_spec if options.include_diagrams else DiagramSpec(diagram_type="none", title=cluster.title),
    )


# ---------------------------------------------------------------------------
# Stage 5: Quality Validation & Auto-Repair Gate (Deterministic + LLM Hook)
# ---------------------------------------------------------------------------
def _verify_before_after_math(ba: BeforeAfterTable) -> BeforeAfterTable:
    """Validates numeric consistency in Before/After tables (e.g., Sales Total row) and repairs if off."""
    try:
        if (
            len(ba.before_headers) == 3
            and len(ba.after_headers) == 3
            and ba.before_headers[0].lower() == "category"
            and ba.before_headers[2].lower() == "sales"
        ):
            sums: dict[str, float] = {}
            counts: dict[str, int] = {}
            for row in ba.before_rows:
                if len(row) >= 3:
                    cat = row[0]
                    val = float(row[2])
                    sums[cat] = sums.get(cat, 0.0) + val
                    counts[cat] = counts.get(cat, 0) + 1
            rebuilt: list[list[str]] = []
            grand_sum = 0.0
            grand_cnt = 0
            for cat, tot in sums.items():
                cnt = counts[cat]
                grand_sum += tot
                grand_cnt += cnt
                tot_s = str(int(tot)) if tot.is_integer() else f"{tot:.2f}"
                rebuilt.append([cat, str(cnt), tot_s])
            gs = str(int(grand_sum)) if grand_sum.is_integer() else f"{grand_sum:.2f}"
            rebuilt.append(["Grand Total", str(grand_cnt), gs])
            ba.after_rows = rebuilt
    except Exception:
        pass
    return ba


def validate_and_repair_analysis(
    analysis: MeetingAnalysis, options: DocGenOptions
) -> MeetingAnalysis:
    """Stage 5 Quality Gate: prevents generic titles, broken grammar, math mismatches, or irrelevant code."""
    repaired_topics: list[TopicExplanation] = []
    seen_titles: set[str] = set()

    for idx, te in enumerate(analysis.topic_explanations):
        title = te.topic.strip()
        if is_generic_topic_name(title):
            title = f"{smart_title_case(analysis.domain.split('&')[0])} Concept {idx + 1}: {smart_title_case(title)}"
        if title.lower() in seen_titles:
            title = f"{title} ({idx + 1})"
        seen_titles.add(title.lower())

        simple = te.simple_meaning.strip()
        simple = clean_sentence_text(simple) or f"In simple words, this covers {title} and its practical behavior."
        if not simple.lower().startswith("in simple words"):
            low_body = simple[0].lower() + simple[1:] if len(simple) > 1 else simple
            simple = f"In simple words, {low_body}"

        ba = _verify_before_after_math(te.before_after_table) if te.before_after_table else None
        diag = te.diagram_spec
        if not options.include_diagrams:
            diag = DiagramSpec(diagram_type="none", title=title)
        elif diag is not None:
            # Clamp node labels so diagram boxes never clip long transcript sentences
            clean_nodes = [
                DiagramNode(
                    id=n.id,
                    label=n.label[:30].strip() or "Step",
                    sublabel=n.sublabel[:90].strip(),
                    role=n.role,
                )
                for n in diag.nodes[:6]
            ]
            diag = DiagramSpec(
                diagram_type=diag.diagram_type or "pipeline",
                title=(diag.title or title)[:58],
                caption=diag.caption[:180],
                nodes=clean_nodes,
                edges=diag.edges,
                bars=diag.bars[:6],
                before_after=_verify_before_after_math(diag.before_after) if diag.before_after else ba,
            )

        codes = te.code_examples if (options.include_code and analysis.code_relevant) else []
        repaired_topics.append(
            TopicExplanation(
                topic=title,
                timestamp_range=te.timestamp_range or "00:00",
                simple_meaning=simple,
                how_speaker_explained=clean_sentence_text(te.how_speaker_explained) or simple,
                real_example=(clean_sentence_text(te.real_example) if (options.include_examples and te.real_example) else ""),
                workflow_steps=[clean_sentence_text(w).rstrip(".") for w in te.workflow_steps if w.strip()],
                subtopics=te.subtopics,
                why_it_matters=clean_sentence_text(te.why_it_matters),
                expected_result=clean_sentence_text(te.expected_result) if options.include_examples else "",
                before_after_table=ba if options.include_examples else None,
                real_world_use_cases=te.real_world_use_cases,
                common_mistakes=te.common_mistakes,
                best_practices=te.best_practices,
                key_takeaway=clean_sentence_text(te.key_takeaway),
                code_examples=codes,
                meeting_facts=te.meeting_facts if options.include_source_refs else [],
                source_lines=te.source_lines if options.include_source_refs else {},
                educational_notes=te.educational_notes,
                related_topics=te.related_topics,
                diagram_spec=diag,
            )
        )

    # Link related topics sequentially
    for i, te in enumerate(repaired_topics):
        rels = [repaired_topics[j].topic for j in (i - 1, i + 1) if 0 <= j < len(repaired_topics)]
        te.related_topics = rels

    clean_topics_discussed = [
        t for t in analysis.topics_discussed if not is_generic_topic_name(t)
    ] or [te.topic for te in repaired_topics]

    clean_decisions = [
        clean_sentence_text(d).rstrip(".")
        for d in analysis.decisions_made
        if d.strip()
    ]
    clean_actions = [
        a.strip() for a in analysis.action_items if a.strip() and not is_demo_narration(a)
    ] or ["No explicit action items identified."]

    analysis.topic_explanations = repaired_topics
    analysis.topics_discussed = clean_topics_discussed[:10]
    analysis.decisions_made = clean_decisions[:8]
    analysis.action_items = clean_actions[:12]
    analysis.action_item_entries = [
        e for e in analysis.action_item_entries if not is_demo_narration(e.task)
    ]
    return analysis


def _build_glossary(
    topics: list[TopicExplanation], full_text_clean: str, domain: str
) -> list[GlossaryEntry]:
    entries: list[GlossaryEntry] = []
    seen: set[str] = set()
    # Extract technical capitalized acronyms or domain phrases
    known_defs = {
        "Power Query": "Self-service data preparation engine that transforms inputs via repeatable steps without mutating source files.",
        "Applied Steps": "Ordered sequence of transformations executed sequentially during query refresh.",
        "Advanced Editor": "Code view exposing the underlying query script generated by step actions.",
        "Group By": "Aggregation operation that collapses detailed rows into category summaries.",
        "SQL": "Structured Query Language for querying and managing relational database tables.",
        "EBITDA": "Earnings Before Interest, Taxes, Depreciation, and Amortization — core operating profitability metric.",
        "FHIR": "Fast Healthcare Interoperability Resources standard for structured clinical data exchange.",
        "HIPAA": "Health Insurance Portability and Accountability Act protecting patient medical records.",
        "Redis": "High-speed in-memory key-value store frequently used for session caching.",
        "Terraform": "Infrastructure-as-Code tool for declaratively provisioning cloud resources.",
        "Kubernetes": "Container orchestration platform automating deployment, scaling, and health recovery.",
        "Quantization": "Precision reduction technique compressing neural network weights to run efficiently on local hardware.",
    }
    for term, defn in known_defs.items():
        if re.search(rf"\b{re.escape(term)}\b", full_text_clean, re.IGNORECASE) and term.lower() not in seen:
            seen.add(term.lower())
            entries.append(GlossaryEntry(term=term, definition=defn, context=domain))
    for te in topics:
        t_clean = te.topic.strip()
        if t_clean.lower() not in seen:
            seen.add(t_clean.lower())
            defn = te.simple_meaning.replace("In simple words, ", "").strip()
            entries.append(GlossaryEntry(term=t_clean, definition=defn[:220], context=f"Section @ {te.timestamp_range}"))
    return entries[:12]


# ---------------------------------------------------------------------------
# Public Entry Point for Offline 5-Stage Pipeline
# ---------------------------------------------------------------------------
def run_offline_5stage_pipeline(
    segments: list[TranscriptSegment],
    *,
    video_mode: bool = False,
    title_hint: str = "",
    doc_options: DocGenOptions | None = None,
    on_stage_progress: Callable[[str], None] | None = None,
    max_topics: int = 8,
) -> MeetingAnalysis:
    options = (doc_options or DocGenOptions()).with_preset_defaults()

    def report(msg: str) -> None:
        if on_stage_progress is not None:
            try:
                on_stage_progress(msg)
            except Exception:
                pass

    report("Analyzing meeting notes...")
    non_empty = [s for s in segments if s.text.strip()]
    if not non_empty:
        clean_hint = smart_title_case(title_hint) if title_hint.strip() else "Empty Audio Session"
        return MeetingAnalysis(
            meeting_title=clean_hint,
            folder_slug=sanitize_slug(clean_hint),
            executive_summary="No speech was detected during this session.",
            topics_discussed=["No speech detected"],
            decisions_made=["None recorded"],
            important_points=["No transcript text captured."],
            action_items=["No explicit action items identified."],
            risks_and_blockers=[],
            engine_used="Offline ML (5-Stage Educational Pipeline)",
            doc_style=options.style.value,
            explanation_depth=options.depth.value,
        )

    raw_full_lower = " ".join(s.text.lower() for s in non_empty)
    domain = detect_domain(raw_full_lower)

    report("Cleaning transcript...")
    cleaned_sents: list[CleanedSentence] = []
    all_repairs: list[str] = []
    all_uncertain: list[str] = []
    prev_cleaned_low = ""
    idx = 0
    for seg in non_empty:
        repaired, rep_notes, unc_notes = repair_stt_text(seg.text, raw_full_lower)
        all_repairs.extend(rep_notes)
        all_uncertain.extend(unc_notes)
        for part in re.split(
            r"(?<=[.!?])\s+|;\s+|,\s+(?:and|while|but)\s+(?=(?:(?:Dr\.?|Prof\.?|Mr\.?|Ms\.?|Nurse)\s+)?(?:[A-Z][a-zA-Z]+|Person\s+\d+|I|We|They)\s+(?:will|shall|needs?\s+to|has\s+to|have\s+to|must|should|agreed\s+to|decided\s+to)\b)",
            repaired,
        ):
            cleaned = clean_sentence_text(part)
            if len(cleaned) < 12:
                continue
            low = cleaned.lower()
            if low == prev_cleaned_low:
                continue
            prev_cleaned_low = low
            toks = tokenize(cleaned)
            if len(toks) < 2:
                continue
            cleaned_sents.append(
                CleanedSentence(
                    index=idx,
                    raw=part.strip(),
                    cleaned=cleaned,
                    speaker="" if video_mode else (seg.speaker_label or "Person 1"),
                    clock_str=seg.clock_str,
                    tokens=toks,
                    is_meta=bool(_META_CHATTER_RE.search(cleaned)),
                    is_question=bool(_QA_RE.search(part.strip())),
                )
            )
            idx += 1

    all_repairs = list(dict.fromkeys(all_repairs))
    all_uncertain = list(dict.fromkeys(all_uncertain))
    if not cleaned_sents:
        cleaned_sents = [
            CleanedSentence(
                index=0,
                raw=non_empty[0].text,
                cleaned=clean_sentence_text(non_empty[0].text) or non_empty[0].text,
                speaker="" if video_mode else (non_empty[0].speaker_label or "Person 1"),
                clock_str=non_empty[0].clock_str,
                tokens=tokenize(non_empty[0].text) or ["overview"],
                is_meta=False,
                is_question=False,
            )
        ]

    report("Identifying topics...")
    clusters = _cluster_sentences_into_topics(cleaned_sents, max_topics=max_topics)
    topic_titles = [c.title for c in clusters]
    title = (
        title_hint.strip()[:80]
        if title_hint.strip()
        else (f"{topic_titles[0]} & Core Concepts"[:80] if topic_titles else "Educational Study Guide")
    )

    cleaned_full_text = " ".join(s.cleaned for s in cleaned_sents)
    code_relevant = bool(_CODE_CUE_RE.search(cleaned_full_text.lower()))

    report("Generating explanations...")
    topic_explanations = [
        _synthesize_topic_explanation(
            c,
            domain=domain,
            full_text_low=cleaned_full_text.lower(),
            depth=options.depth,
            options=options,
        )
        for c in clusters
    ]

    # Genuine decisions, rules, risks, highlights, QA, and filtered action items
    active = [s for s in cleaned_sents if not s.is_meta] or cleaned_sents
    decisions: list[str] = []
    risks: list[str] = []
    rules: list[str] = []
    highlights: list[str] = []
    qa_items: list[QAItem] = []

    for i, s in enumerate(active):
        if _DECISION_RE.search(s.raw):
            d = re.sub(r"^(?:We|Participants|The team)\s+(?:decided|agreed|approved|confirmed|finalized|resolved|aligned on)\s+(?:to\s+|that\s+)?", "", s.cleaned, flags=re.IGNORECASE).strip()
            decisions.append((d[0].upper() + d[1:] if d else s.cleaned).rstrip("."))
        if _RISK_RE.search(s.raw):
            risks.append(s.cleaned.rstrip("."))
        if _RULE_RE.search(s.raw) and len(s.tokens) >= 4:
            rules.append(s.cleaned.rstrip("."))
        if s.is_question and i + 1 < len(active):
            ans = active[i + 1].cleaned
            qa_items.append(QAItem(question=s.cleaned, answer=ans, topic=topic_titles[0] if topic_titles else ""))
        elif len(s.tokens) >= 5 and not is_demo_narration(s.raw) and not _is_admin_or_commitment_only(s):
            highlights.append(_strip_intro_scaffolding(s.cleaned).rstrip("."))

    dedup_dec = dedupe_list(decisions)[:8]
    dedup_risk = dedupe_list(risks)[:6]
    dedup_rules = dedupe_list(rules)[:8]
    dedup_hl = dedupe_list(highlights)[:8]
    action_entries, action_strings = extract_genuine_actions(active, video_mode=video_mode)

    # Rich standalone narrative executive summary (keeps 'This session focused on...' compatibility!)
    speakers = sorted({s.speaker for s in active if s.speaker and s.speaker != "Uncertain"})
    spk_note = f" among {', '.join(speakers[:5])}" if (not video_mode and len(speakers) > 1) else ""
    topic_list_str = ", ".join(topic_titles[:6])
    if video_mode:
        p1 = f"These visual learning notes cover {topic_list_str} within {domain}, synthesized across {len(active)} key concepts."
    else:
        p1 = f"This session focused on {topic_list_str}{spk_note} within {domain}, distilled across {len(active)} substantive points."
    p2 = (
        "Each identified concept is explained from first principles in plain English, separating session observations from independent instructional explanations, visual diagrams, and practical examples."
    )
    p3_bits: list[str] = []
    if dedup_dec:
        p3_bits.append(f"Key principles and decisions include: {'; '.join(dedup_dec[:4])}.")
    if action_entries:
        p3_bits.append(f"{len(action_entries)} concrete follow-up action{'s' if len(action_entries) != 1 else ''} identified.")
    elif not video_mode:
        p3_bits.append("No explicit follow-up commitments were assigned during this instructional session.")
    exec_summary = "\n\n".join([p1, p2, *([" ".join(p3_bits)] if p3_bits else [])])

    class_overview = (
        f"A standalone plain-English visual guide to {topic_list_str} ({domain}). "
        f"Written at the {options.depth.value.title()} level with clear mental models, step-by-step mechanisms, diagrams, and concrete worked examples."
    )

    best_practices_summary = dedupe_list([bp for te in topic_explanations for bp in te.best_practices])[:8]
    learning_outcomes = [f"Explain how {te.topic} works and when to apply it safely." for te in topic_explanations[:6]]
    practice_exercises = [
        f"Walk through a custom input for '{te.topic}' and predict the expected result before running it."
        for te in topic_explanations[:5]
    ] if options.include_exercises else []
    glossary = _build_glossary(topic_explanations, cleaned_full_text, domain) if options.include_glossary else []

    analysis = MeetingAnalysis(
        meeting_title=title,
        folder_slug=sanitize_slug(title),
        executive_summary=exec_summary,
        topics_discussed=topic_titles,
        decisions_made=dedup_dec or (
            ["Key ideas and explanations are summarized above."]
            if video_mode
            else ["No explicit decisions were finalized during the discussion."]
        ),
        important_points=dedup_hl or ["Key takeaways are organized in each concept guide above."],
        action_items=action_strings,
        risks_and_blockers=dedup_risk,
        engine_used="Offline ML (5-Stage Educational Pipeline)",
        class_overview=class_overview,
        topic_explanations=topic_explanations,
        domain=domain,
        meeting_purpose=f"Build practical clarity on {topic_list_str}",
        target_audience="Beginners and Intermediate Practitioners" if options.depth == ExplanationDepth.BEGINNER else "Engineers and Domain Practitioners",
        action_item_entries=action_entries,
        business_rules=dedup_rules,
        qa_items=qa_items[:6],
        best_practices_summary=best_practices_summary,
        learning_outcomes=learning_outcomes,
        practice_exercises=practice_exercises,
        glossary=glossary,
        stt_repairs=all_repairs[:15] if options.include_source_refs else [],
        uncertain_interpretations=all_uncertain[:10] if options.include_source_refs else [],
        code_relevant=code_relevant,
        doc_style=options.style.value,
        explanation_depth=options.depth.value,
    )

    report("Validating content...")
    return validate_and_repair_analysis(analysis, options)
