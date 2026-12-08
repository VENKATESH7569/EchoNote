import 'dart:math';

import '../models/meeting_models.dart';

const Set<String> _genericSingleWords = {
  'data', 'step', 'steps', 'column', 'columns', 'table', 'tables',
  'change', 'changes', 'value', 'values', 'row', 'rows', 'file', 'files',
  'item', 'items', 'thing', 'things', 'stuff', 'part', 'section',
  'example', 'examples', 'point', 'points', 'sales', 'issue', 'work',
  'time', 'way', 'today', 'note', 'notes', 'session', 'meeting', 'video',
  'concept', 'topic', 'other', 'overview', 'summary', 'general', 'misc',
  'query', 'editor', 'click', 'select', 'open', 'show', 'look',
  'count', 'total', 'sum', 'average', 'avg', 'min', 'max', 'number',
  'numbers', 'amount', 'percent', 'score', 'scores', 'result', 'results',
  'gives', 'using', 'check', 'stays', 'stay', 'every', 'existing',
  'remaining', 'records', 'entry', 'entries', 'later', 'needed', 'also',
  'clean', 'cleans', 'repeatable', 'without', 'losing',
  'active', 'forget', 'moving', 'last', 'several', 'spend', 'hours',
};

const Set<String> _genericPhrases = {
  'data sales', 'next step', 'other things', 'some data', 'this table',
  'the column', 'new step', 'main point', 'first topic', 'second topic',
  'third topic', 'general content', 'core topic', 'general topic',
  'count total', 'total sales', 'row count', 'category sales',
  'existing transformations', 'clean stay', 'cleans stay',
};

const Set<String> _stopWords = {
  'a', 'about', 'above', 'after', 'again', 'against', 'all', 'also', 'am', 'an',
  'and', 'any', 'are', 'as', 'at', 'be', 'because', 'been', 'before', 'being',
  'below', 'between', 'both', 'but', 'by', 'can', 'could', 'did', 'do', 'does',
  'doing', 'down', 'during', 'each', 'else', 'even', 'every', 'few', 'for',
  'from', 'further', 'get', 'got', 'had', 'has', 'have', 'having', 'he', 'her',
  'here', 'hers', 'him', 'his', 'how', 'i', 'if', 'in', 'into', 'is', 'it',
  'its', 'just', 'know', 'like', 'may', 'me', 'might', 'more', 'most', 'must',
  'my', 'need', 'no', 'nor', 'not', 'now', 'of', 'off', 'okay', 'on', 'once',
  'one', 'only', 'or', 'other', 'our', 'ours', 'out', 'over', 'own', 'really',
  'right', 'same', 'say', 'see', 'she', 'should', 'so', 'some', 'such', 'than',
  'that', 'the', 'their', 'them', 'then', 'there', 'these', 'they', 'thing',
  'things', 'think', 'this', 'those', 'through', 'to', 'too', 'uh', 'um',
  'until', 'up', 'us', 'very', 'want', 'was', 'we', 'well', 'were', 'what',
  'when', 'where', 'which', 'while', 'who', 'whom', 'why', 'will', 'with',
  'would', 'yeah', 'yes', 'you', 'your', 'going', 'let', 'make', 'sure',
  'actually', 'basically', 'today', 'yesterday', 'tomorrow', 'everyone',
  'thanks', 'thank', 'gonna', 'wanna', 'kinda', 'sorta', 'alright', 'hello',
  'hi', 'hey', 'bye', 'look', 'click', 'first', 'second', 'third',
  "don't", "doesn't", "didn't", "won't", "wouldn't", "can't", "couldn't",
  "shouldn't", "isn't", "aren't", "wasn't", "weren't", "that's", "it's",
  "there's", "they're", "we're", "you're", "i'll", "we'll", "let's",
  "i've", "we've", 'don', 'doesn', 'didn', 'won', 'isn', 'several',
  'two', 'three', 'four', 'five', 'huge', 'quick',
};

const Set<String> _acronyms = {
  'api', 'qa', 'ai', 'ml', 'dl', 'ui', 'ux', 'sql', 'sdk', 'ci', 'cd', 'sla',
  'mcp', 'llm', 'rag', 'asr', 'vad', 'tdt', 'gpu', 'cpu', 'ram', 'ide', 'nosql',
  'bi', 'etl', 'elt', 'json', 'xml', 'csv', 'yaml', 'http', 'https', 'rest',
  'fhir', 'hl7', 'ehr', 'hipaa', 'gdpr', 'ebitda', 'kpi', 'roi', 'rbac',
  'jwt', 'oauth', 'm', 'dax', 'cli', 'kb', 'mb', 'gb', 'ms', 'news2',
};

final RegExp _fillerPrefixRegex = RegExp(
  r"^(?:(?:um+|uh+|er+|ah+|oh+|okay|ok|alright|so|well|yeah|yes|right|also|"
  r"hey|hi|hello|basically|actually|honestly|literally|anyway|got it|you know|"
  r"i mean|can you see(?: my screen)?|can you hear me|hold on|wait a second|"
  r"sorry about that|let me share my screen)\b[\s,.:;-]*)+",
  caseSensitive: false,
);

final RegExp _inlineFillerRegex = RegExp(
  r"\b(?:um+|uh+|er+|ah+|you know|i mean|sort of|kind of|basically|actually|"
  r"literally|to be honest|like i said)\b[\s,]*",
  caseSensitive: false,
);

final RegExp _stutterWordRegex = RegExp(
  r'\b([a-zA-Z]{1,20})(?:\s+\1\b)+',
  caseSensitive: false,
);

final RegExp _metaChatterRegex = RegExp(
  r"^(?:good morning|good afternoon|good evening|thanks for joining|thank you everyone|"
  r"welcome everyone|let['’]?s begin|let us begin|let['’]?s kick off|moving to the|"
  r"can you hear me|can everyone see|hold on|one second|sorry i was muted|"
  r"let['’]?s reconvene|reach out on|talk soon|have a great day|bye everyone)",
  caseSensitive: false,
);

final RegExp _topicIntroRegex = RegExp(
  r"^(?:(?:first|second|third|fourth|fifth|next|another|the next)\s+(?:topic|concept|part|point|item)\s+(?:is|here is|:)|"
  r"(?:today|now|here|in this session|in this video|in this class|in this tutorial|in this lesson)[,\s]+(?:we|i)(?:\s*(?:'re|are|'ll|will|am))?\s+"
  r"(?:going\s+to\s+|want\s+to\s+)?(?:explain(?:ing)?|cover(?:ing)?|review(?:ing)?|discuss(?:ing)?|look(?:ing)?\s+at|examin(?:e|ing)|talk(?:ing)?\s+about|learn(?:ing)?\s+about)|"
  r"(?:let['’]?s|let\s+us)\s+(?:examine|look\s+at|explore|understand|review|see|check|discuss)|"
  r"(?:i['’]?ll|i\s+will|we['’]?ll|we\s+will|let\s+me)\s+(?:just\s+)?(?:show|walk)\s+(?:you\s+)?(?:how\s+to\s+|through\s+)?|"
  r"(?:you|we)\s+can\s+also\s+(?:check|use|inspect|open|view))\b[\s,:-]*",
  caseSensitive: false,
);

final RegExp _imperativeVerbStartRegex = RegExp(
  r'^(?:open|check|inspect|configure|use|verify|apply|create|add|remove|filter|group|sort|build|write|read|validate|handle|enable|disable|avoid|run|test)\b',
  caseSensitive: false,
);

final RegExp _demoNarrationRegex = RegExp(
  r"\b(?:i['’]?ll\s+(?:just\s+)?(?:show|click|open|close|select|remove|delete|drag|drop|load|run|demonstrate|zoom)|"
  r"i\s+(?:am|will)\s+(?:going\s+to\s+)?(?:show|click|open|remove|select|demonstrate|walk\s+you\s+through|type|paste)|"
  r"let\s+me\s+(?:show|click|open|remove|select|demonstrate|zoom|scroll)|"
  r"let['’]?s\s+(?:click|open|look\s+at|try|see|test\s+this|zoom)|"
  r"watch\s+what\s+happens|you\s+can\s+see|if\s+i\s+click|when\s+you\s+click|now\s+if\s+we\s+click)\b",
  caseSensitive: false,
);

final RegExp _genuineActionRegex = RegExp(
  r"\b(?:action\s+item(?:\s+for\s+\w+)?|todo|to-do|follow\s+up|assigned\s+to|"
  r"i\s+will\s+(?:take\s+care\s+of|update|benchmark|complete|verify|validate|send|prepare|fix|review|audit|deploy|configure|create|document|share|test|schedule|check|finalize|run|publish)|"
  r"i\s+(?:need|have)\s+to\s+(?:update|complete|verify|validate|send|prepare|fix|review|audit|deploy|configure|finalize|test|share)|"
  r"we\s+(?:need|have|must)\s+(?:to\s+)?(?:verify|validate|finalize|complete|update|upgrade|fix|audit|review|deploy|send|prepare|test|migrate|benchmark|run|schedule))\b",
  caseSensitive: false,
);

final RegExp _namedHumanActionRegex = RegExp(
  r'^(?:(?:Dr\.?|Prof\.?|Mr\.?|Ms\.?|Nurse)\s+)?([A-Z][a-zA-Z]{1,24}|Person\s+\d+)\s+'
  r'(?:will|shall|needs?\s+to|has\s+to|must)\s+'
  r'(take\s+care\s+of|update|benchmark|complete|verify|validate|send|prepare|fix|review|audit|deploy|configure|create|document|share|test|schedule|check|finalize|follow\s+up|migrate|coordinate|implement|investigate|resolve|run|publish)\b',
);

const Set<String> _nonPersonCapitalized = {
  'the', 'this', 'that', 'these', 'those', 'it', 'they', 'we', 'you', 'i',
  'system', 'query', 'power', 'table', 'column', 'data', 'step', 'group',
  'rule', 'note', 'notes', 'monday', 'tuesday', 'wednesday', 'thursday',
  'friday', 'saturday', 'sunday', 'tomorrow', 'today', 'first', 'second',
  'third', 'if', 'when', 'for', 'suppose', 'after', 'before', 'advanced',
  'applied', 'report', 'server', 'client', 'cache', 'index', 'database',
};

final RegExp _deadlineRegex = RegExp(
  r'\b(?:by|before|until|on|due)\s+(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|today|the weekend|next week|end of day|eod|next month|\d+\s*(?:pm|am))\b',
  caseSensitive: false,
);

final RegExp _decisionRegex = RegExp(
  r'\b(?:decided|agreed|approved|confirmed|finalized|resolved|settled\s+on|signed\s+off|greenlit|concluded|aligned\s+on|scheduled\s+for|freeze\s+schema|set\s+.*\s+as\s+the\s+default)\b',
  caseSensitive: false,
);

final RegExp _riskRegex = RegExp(
  r'\b(?:risk|blocker|blocked|high-severity|severity|bottleneck|exhaustion|drain|outage|latency|'
  r'flagged|failing|failed|broken|delay|delayed|vulnerability|critical|concern|constraint|'
  r'never\s+open|pitfall|mistake|information\s+loss|granularity\s+loss|mismatch|data\s+error|null\s+error|cannot\s+write\s+back|write-back)\b',
  caseSensitive: false,
);

final RegExp _ruleRegex = RegExp(
  r'\b(?:always|never|must|rule|policy|requirement|standard|ensure|only\s+when|cannot|does\s+not\s+modify|immutable|read-only|mandatory|threshold)\b',
  caseSensitive: false,
);

final RegExp _qaRegex = RegExp(
  r'(?:\?$|^(?:why|how|what|when|where|can|does|do|is|should|would|could)\b)',
  caseSensitive: false,
);

final RegExp _uncertainPhraseRegex = RegExp(
  r'\b(?:power\s+value\s+function|something\s+function|that\s+weird\s+button|thingy|whatchamacallit|'
  r'\[inaudible\]|\[unclear\]|inaudible)\b',
  caseSensitive: false,
);

final RegExp _codeCueRegex = RegExp(
  r'\b(?:m\s+code|advanced\s+editor|table\.|each\s+|let\s+.*\s+in\b|sql|select\s+.*\s+from|'
  r'group\s+by|dax|calculate\(|python|def\s+|function|script|api\s+endpoint|json|yaml|curl|'
  r'terraform|kubectl|docker|redis|postgres|formula|syntax|code|expression|snippet|regex)\b',
  caseSensitive: false,
);

class _SttRepairRule {
  const _SttRepairRule({
    required this.pattern,
    required this.replacement,
    required this.contextCue,
    required this.contextLabel,
  });

  final RegExp pattern;
  final String replacement;
  final RegExp contextCue;
  final String contextLabel;
}

final List<_SttRepairRule> _contextSttRepairs = [
  _SttRepairRule(pattern: RegExp(r'\bchat\s*boards\b', caseSensitive: false), replacement: 'chatbots',
      contextCue: RegExp(r'\b(?:agentic|retrieval|augmented|chatbots?|reasoning|workflows?|Q&A|AI|reactive|routed)\b', caseSensitive: false), contextLabel: 'AI systems context'),
  _SttRepairRule(pattern: RegExp(r'\bchat\s*board\b', caseSensitive: false), replacement: 'chatbot',
      contextCue: RegExp(r'\b(?:agentic|retrieval|augmented|chatbots?|reasoning|workflows?|Q&A|AI|reactive|routed)\b', caseSensitive: false), contextLabel: 'AI systems context'),
  _SttRepairRule(pattern: RegExp(r'\brack[ -]based\b', caseSensitive: false), replacement: 'RAG-based',
      contextCue: RegExp(r'\b(?:agentic|retrieval|augmented|chatbots?|reasoning|workflows?|Q&A|AI|reactive|routed)\b', caseSensitive: false), contextLabel: 'AI systems context'),
  _SttRepairRule(
    pattern: RegExp(r'\b(?:for\s+query|four\s+query|power\s+curry|par\s+query)\b', caseSensitive: false),
    replacement: 'Power Query',
    contextCue: RegExp(r'\b(?:data|table|column|transform|applied|step|editor|merge|append|excel|bi|refresh|source|query|group)\b', caseSensitive: false),
    contextLabel: 'Data/ETL context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\badvanced\s+header\b', caseSensitive: false),
    replacement: 'Advanced Editor',
    contextCue: RegExp(r'\b(?:query|code|m\s+code|applied|step|script|formula|editor|transform|syntax)\b', caseSensitive: false),
    contextLabel: 'Query Editor context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\badvance\s+editor\b', caseSensitive: false),
    replacement: 'Advanced Editor',
    contextCue: RegExp(r'\b(?:query|code|applied|step|script|formula|transform)\b', caseSensitive: false),
    contextLabel: 'Query Editor context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\b(?:group\s+i|grouped\s+i)\b', caseSensitive: false),
    replacement: 'Group By',
    contextCue: RegExp(r'\b(?:aggregat|sum|count|average|category|granularity|column|rows|table|query|group)\b', caseSensitive: false),
    contextLabel: 'Aggregation context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\b(?:a\s+piled\s+steps?|applied\s+staff)\b', caseSensitive: false),
    replacement: 'Applied Steps',
    contextCue: RegExp(r'\b(?:query|transform|sequence|step|editor|source|remove|filter)\b', caseSensitive: false),
    contextLabel: 'Transformation step context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\bm\s+cold\b', caseSensitive: false),
    replacement: 'M code',
    contextCue: RegExp(r'\b(?:power\s+query|advanced\s+editor|let|in|table\.|script)\b', caseSensitive: false),
    contextLabel: 'M language context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\b(?:an? |the )encode(?= (?:will|in the background))', caseSensitive: false),
    replacement: 'the M code',
    contextCue: RegExp(r'\b(?:power query function|applied steps?)\b', caseSensitive: false),
    contextLabel: 'Power Query M expression context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\b(?:kube\s+control|cube\s+control)\b', caseSensitive: false),
    replacement: 'kubectl',
    contextCue: RegExp(r'\b(?:kubernetes|cluster|pod|namespace|deploy|container|yaml)\b', caseSensitive: false),
    contextLabel: 'Kubernetes CLI context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\b(?:cube\s+netes|cooper\s+netties|kube\s+netes)\b', caseSensitive: false),
    replacement: 'Kubernetes',
    contextCue: RegExp(r'\b(?:pod|cluster|container|node|helm|deploy|service)\b', caseSensitive: false),
    contextLabel: 'Container orchestration context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\b(?:post\s+gres|post\s+grace)\b', caseSensitive: false),
    replacement: 'PostgreSQL',
    contextCue: RegExp(r'\b(?:database|table|query|index|pool|pgbouncer|sql|schema|row)\b', caseSensitive: false),
    contextLabel: 'Relational database context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\bsequel\b', caseSensitive: false),
    replacement: 'SQL',
    contextCue: RegExp(r'\b(?:query|table|database|select|join|postgres|index|group\s+by|where)\b', caseSensitive: false),
    contextLabel: 'Database query context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\brest\s+full\b', caseSensitive: false),
    replacement: 'RESTful',
    contextCue: RegExp(r'\b(?:api|endpoint|http|json|service|route|client)\b', caseSensitive: false),
    contextLabel: 'Web API context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\bred\s+is\s+cash\b', caseSensitive: false),
    replacement: 'Redis cache',
    contextCue: RegExp(r'\b(?:cache|latency|session|token|key|memory|ttl)\b', caseSensitive: false),
    contextLabel: 'Caching context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\b(?:e\s+bit\s+da|ebit\s+da)\b', caseSensitive: false),
    replacement: 'EBITDA',
    contextCue: RegExp(r'\b(?:revenue|margin|finance|operating|profit|quarter|cash\s+flow)\b', caseSensitive: false),
    contextLabel: 'Financial accounting context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\b(?:hippa|hippo\s+compliance)\b', caseSensitive: false),
    replacement: 'HIPAA',
    contextCue: RegExp(r'\b(?:patient|clinical|health|ehr|medical|privacy|phi|audit)\b', caseSensitive: false),
    contextLabel: 'Healthcare compliance context',
  ),
  _SttRepairRule(
    pattern: RegExp(r'\b(?:fire\s+api|fur\s+api)\b', caseSensitive: false),
    replacement: 'FHIR API',
    contextCue: RegExp(r'\b(?:patient|clinical|hl7|ehr|medical|health|bundle|resource)\b', caseSensitive: false),
    contextLabel: 'Healthcare interoperability context',
  ),
];

class CleanedSentence {
  CleanedSentence({
    required this.index,
    required this.raw,
    required this.cleaned,
    required this.speaker,
    required this.clockStr,
    required this.tokens,
    required this.isMeta,
    required this.isQuestion,
  });

  final int index;
  final String raw;
  final String cleaned;
  final String speaker;
  final String clockStr;
  final List<String> tokens;
  final bool isMeta;
  final bool isQuestion;
}

class TopicCluster {
  TopicCluster({
    required this.title,
    required this.timestampRange,
    required this.sentences,
    required this.keywords,
  });

  final String title;
  final String timestampRange;
  final List<CleanedSentence> sentences;
  final List<String> keywords;
}

String sanitizeSlug(String title) {
  final cleaned = title
      .replaceAll(RegExp(r'[^a-zA-Z0-9\s_-]'), '')
      .trim()
      .replaceAll(RegExp(r'\s+'), '_');
  if (cleaned.isEmpty) return 'Meeting_Notes';
  return cleaned.length > 52 ? cleaned.substring(0, 52) : cleaned;
}

List<String> tokenize(String text) {
  return text
      .replaceAll('’', "'")
      .replaceAll('‘', "'")
      .toLowerCase()
      .replaceAll(RegExp(r"[^a-z0-9'\s-]"), ' ')
      .split(RegExp(r'\s+'))
      .map((w) => w.replaceAll(RegExp(r"^[-']+|[-']+$"), ''))
      .where((w) => w.length >= 3 && !_stopWords.contains(w))
      .toList();
}

String smartTitleCase(String text) {
  const minor = {'and', 'or', 'the', 'of', 'in', 'on', 'to', 'for', 'with', 'vs', 'via'};
  final words = text.split(RegExp(r'\s+')).where((w) => w.trim().isNotEmpty).toList();
  final out = <String>[];
  for (var idx = 0; idx < words.length; idx++) {
    final w = words[idx];
    final low = w.toLowerCase();
    if (_acronyms.contains(low)) {
      out.add(low.toUpperCase());
    } else if (low == 'oauth') {
      out.add('OAuth');
    } else if (low == 'nosql') {
      out.add('NoSQL');
    } else if (low == 'kubectl') {
      out.add('kubectl');
    } else if (low == 'postgresql') {
      out.add('PostgreSQL');
    } else if (idx > 0 && minor.contains(low)) {
      out.add(low);
    } else {
      out.add(w.length > 1 ? '${w[0].toUpperCase()}${w.substring(1)}' : w.toUpperCase());
    }
  }
  return out.join(' ');
}

bool isGenericTopicName(String name) {
  final clean = name
      .replaceAll(RegExp(r'[^a-zA-Z0-9\s-]'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ')
      .toLowerCase();
  if (clean.isEmpty ||
      _genericPhrases.contains(clean) ||
      _genericSingleWords.contains(clean)) {
    return true;
  }
  final words = clean.split(' ').where((w) => !_stopWords.contains(w)).toList();
  if (words.isEmpty) return true;
  if (words.length == 1 &&
      (_genericSingleWords.contains(words.first) || clean.split(' ').length < 2)) {
    return true;
  }
  if (words.every(_genericSingleWords.contains)) return true;
  return false;
}

bool isNearDuplicate(String cand, List<String> existing, {double threshold = 0.68}) {
  final cToks = tokenize(cand).toSet();
  if (cToks.isEmpty) return false;
  for (final ex in existing) {
    final eToks = tokenize(ex).toSet();
    if (eToks.isEmpty) continue;
    final overlap = cToks.intersection(eToks).length;
    if (overlap / min(cToks.length, eToks.length) >= threshold) return true;
  }
  return false;
}

List<String> dedupeList(List<String> items, {double threshold = 0.68}) {
  final out = <String>[];
  for (final item in items) {
    final s = item.trim();
    if (s.isNotEmpty && !isNearDuplicate(s, out, threshold: threshold)) {
      out.add(s);
    }
  }
  return out;
}

/// Select diverse evidence across chronological windows, preserving original line IDs.
Map<int, String> indexTeachingTurns(List<String> lines, {int budget = 5300}) {
  final turns = <({int id, String text, Set<String> terms})>[];
  final seen = <String>{};
  final prefix = RegExp(r'^\s*(?:-\s*)?(?:\*\*)?\[[\d:]+\]\s*(?:[^:]{0,40}:\*\*\s*)?');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].replaceFirst(prefix, '').trim();
    if (line.isEmpty || line.startsWith('#') || !seen.add(line.toLowerCase())) continue;
    for (var start = 0; start < line.length; start += 300) {
      final text = line.substring(start, min(start + 300, line.length));
      final terms = tokenize(text).toSet();
      if (terms.isNotEmpty) turns.add((id: i + 1, text: text, terms: terms));
    }
  }
  final selected = <int, String>{};
  final covered = <String>{};
  final windows = min(24, turns.length);
  for (var pass = 0; pass < 3; pass++) {
    for (var w = 0; w < windows; w++) {
      var best = -1;
      var high = -1.0;
      for (var j = w * turns.length ~/ windows; j < (w + 1) * turns.length ~/ windows; j++) {
        final t = turns[j];
        if (selected.containsKey(t.id) || t.text.length + 8 > budget) continue;
        final score = t.terms.difference(covered).length / sqrt(t.text.length + 30);
        if (score > high) { best = j; high = score; }
      }
      if (best >= 0) {
        final t = turns[best];
        selected[t.id] = t.text;
        covered.addAll(t.terms);
        budget -= t.text.length + 8;
      }
    }
  }
  return Map.fromEntries(selected.entries.toList()..sort((a,b) => a.key.compareTo(b.key)));
}

List<String> chunkTranscriptLines(
  List<String> lines, {
  int maxChars = 12000,
  int overlapLines = 4,
}) {
  if (lines.isEmpty) return [];
  final full = lines.join('\n');
  if (full.length <= maxChars) return [full];

  final chunks = <String>[];
  var start = 0;
  final n = lines.length;
  while (start < n) {
    var curChars = 0;
    var end = start;
    while (end < n) {
      final lineLen = lines[end].length + 1;
      if (end > start && curChars + lineLen > maxChars) break;
      curChars += lineLen;
      end++;
    }
    chunks.add(lines.sublist(start, end).join('\n'));
    if (end >= n) break;
    start = max(start + 1, end - overlapLines);
  }
  return chunks;
}

({String repaired, List<String> repairs, List<String> uncertain}) repairSttText(
  String rawText,
  String fullTranscriptLower,
) {
  var txt = rawText;
  final repairs = <String>[];
  final uncertain = <String>[];

  for (final rule in _contextSttRepairs) {
    if (rule.pattern.hasMatch(txt) && rule.contextCue.hasMatch(fullTranscriptLower.replaceAll(rule.pattern, ''))) {
      for (final m in rule.pattern.allMatches(txt)) {
        final orig = m.group(0) ?? '';
        if (orig.isNotEmpty && orig.toLowerCase() != rule.replacement.toLowerCase()) {
          repairs.add('"$orig" -> "${rule.replacement}" (${rule.contextLabel})');
        }
      }
      txt = txt.replaceAll(rule.pattern, rule.replacement);
    }
  }

  for (final um in _uncertainPhraseRegex.allMatches(txt)) {
    uncertain.add(
      'Ambiguous phrase "${um.group(0)}" kept/flagged without guessing exact internal symbol.',
    );
  }
  return (repaired: txt, repairs: repairs, uncertain: uncertain);
}

List<TranscriptSegment> correctTranscriptTurns(List<TranscriptSegment> segments) {
  final protected = RegExp(r'https?://|www\.|[\x60{}=<>]|\w[\\/_]\w');
  final prose = RegExp(r'^(?:i|we|they|you|he|she|it|this|that|the|what|how|why|when)\b', caseSensitive: false);
  return List.generate(segments.length, (i) {
    final seg = segments[i];
    if (protected.hasMatch(seg.text)) return seg;
    final context = segments.sublist(max(0, i - 2), min(segments.length, i + 3)).map((s) => s.text).join(' ').toLowerCase();
    var text = repairSttText(seg.text, context).repaired;
    if (prose.hasMatch(text)) {
      text = text.replaceAll(RegExp(r'\bi\b'), 'I')
          .replaceAllMapped(RegExp(r"\b(\w+)\s+(['’](?:t|s|re|ve|ll|d|m))\b", caseSensitive: false), (m) => '${m[1]}${m[2]}')
          .replaceAllMapped(RegExp(r' +([,.!?])'), (m) => m[1]!);
      text = text[0].toUpperCase() + text.substring(1);
      if (text.split(RegExp(r'\s+')).length >= 4 && RegExp(r'[a-zA-Z]$').hasMatch(text)) {
        text += RegExp(r'^(what|how|why|when)\b', caseSensitive: false).hasMatch(text) ? '?' : '.';
      }
    }
    return text == seg.text ? seg : TranscriptSegment.fromJson({...seg.toJson(), 'text': text, 'originalText': seg.originalText ?? seg.text});
  });
}

String cleanSentenceText(String text) {
  var txt = text.trim().replaceFirst(_fillerPrefixRegex, '');
  txt = txt.replaceAll(_inlineFillerRegex, ' ');
  txt = txt.replaceAllMapped(_stutterWordRegex, (m) => m.group(1) ?? '');
  txt = txt.replaceAllMapped(RegExp(r'\s+([,.;:!?])'), (m) => m.group(1) ?? '');
  txt = txt.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^[ ,;-]+|[ ,;-]+$'), '');
  if (txt.isEmpty) return '';
  txt = '${txt[0].toUpperCase()}${txt.substring(1)}';
  final last = txt[txt.length - 1];
  if (last != '.' && last != '!' && last != '?') {
    txt = '$txt.';
  }
  return txt;
}

String detectDomain(String textLower) {
  final checks = <(String, RegExp)>[
    (
      'Data Engineering & Business Intelligence',
      RegExp(r'\b(?:power\s+query|applied\s+steps|advanced\s+editor|dax|power\s+bi|etl|elt|group\s+by|schema|dataset|granularity|pivot|sql)\b'),
    ),
    (
      'Software Architecture & Cloud Systems',
      RegExp(r'\b(?:kubernetes|kubectl|docker|microservice|distributed|raft|consensus|redis|postgres|api|endpoint|latency|terraform|ci/cd|cache|paging|virtual\s+memory)\b'),
    ),
    (
      'AI & Machine Learning',
      RegExp(r'\b(?:transformer|tokenization|attention|quantization|gradient\s+descent|overfitting|neural|embedding|llm|inference|gguf)\b'),
    ),
    (
      'Healthcare & Clinical Interoperability',
      RegExp(r'\b(?:patient|clinical|fhir|hl7|hipaa|ehr|triage|diagnostic|medical|pharmacy)\b'),
    ),
    (
      'Finance & Business Operations',
      RegExp(r'\b(?:ebitda|revenue|margin|budget|forecast|invoice|ledger|quarterly|fiscal|roi|pricing)\b'),
    ),
  ];
  var bestDomain = 'Technical Training & Knowledge Session';
  var bestHits = 0;
  for (final (name, pat) in checks) {
    final hits = pat.allMatches(textLower).length;
    if (hits > bestHits) {
      bestHits = hits;
      bestDomain = name;
    }
  }
  return bestDomain;
}

bool isDemoNarration(String rawText) {
  if (_demoNarrationRegex.hasMatch(rawText)) return true;
  final low = rawText.trim().toLowerCase();
  if (RegExp(r'^(?:click|select|open|drag|go\s+to|hover|scroll)\b').hasMatch(low) &&
      !low.contains('action item')) {
    return true;
  }
  return false;
}

String _stripTrailingPeriod(String s) {
  final t = s.trim();
  return t.endsWith('.') ? t.substring(0, t.length - 1) : t;
}

String? _matchNamedHumanAction(String rawText) {
  final m = _namedHumanActionRegex.firstMatch(rawText.trim());
  if (m == null) return null;
  final cand = (m.group(1) ?? '').trim();
  final low = cand.toLowerCase();
  if (cand.isEmpty || _nonPersonCapitalized.contains(low)) return null;
  if (low.endsWith('ing') ||
      low.endsWith('tion') ||
      low.endsWith('ment') ||
      low.endsWith('ness') ||
      low.endsWith('ity')) {
    return null;
  }
  return cand;
}

bool _isAdminOrCommitmentOnly(CleanedSentence s) {
  if (s.isQuestion) return false;
  return _decisionRegex.hasMatch(s.raw) ||
      _genuineActionRegex.hasMatch(s.raw) ||
      _matchNamedHumanAction(s.raw) != null;
}

({List<ActionItemEntry> entries, List<String> legacyStrings}) extractGenuineActions(
  List<CleanedSentence> sentences, {
  bool videoMode = false,
}) {
  final entries = <ActionItemEntry>[];
  final legacyStrings = <String>[];
  final seenTasks = <String>[];

  for (final s in sentences) {
    if (s.isMeta || s.tokens.length < 3) continue;
    if (isDemoNarration(s.raw)) continue;
    final namedOwner = _matchNamedHumanAction(s.raw);
    final hasAction = _genuineActionRegex.hasMatch(s.raw) ||
        namedOwner != null ||
        _deadlineRegex.hasMatch(s.raw);
    if (_decisionRegex.hasMatch(s.raw) &&
        !(_genuineActionRegex.hasMatch(s.raw) || namedOwner != null)) {
      continue;
    }
    if (!hasAction) continue;

    final text = s.cleaned;
    var owner = 'Unassigned';
    if (!videoMode) {
      final spkNorm = s.speaker == 'You (Mic)' ? 'You' : s.speaker;
      if (RegExp(r"^(?:I|I['’]ll|I\s+will|I\s+need|I\s+have)\b", caseSensitive: false)
          .hasMatch(text)) {
        if (spkNorm.isNotEmpty && spkNorm != 'Uncertain') {
          owner = spkNorm;
        }
      } else {
        final mFor = RegExp(r'action\s+item\s+for\s+([A-Z][a-zA-Z]+)', caseSensitive: false)
            .firstMatch(s.raw);
        if (mFor != null) {
          owner = mFor.group(1) ?? 'Unassigned';
        } else if (namedOwner != null) {
          owner = namedOwner;
        } else if (RegExp(r'^We\s+(?:need|have|must)\b', caseSensitive: false)
            .hasMatch(text)) {
          owner = (spkNorm.isNotEmpty && spkNorm != 'Uncertain') ? spkNorm : 'Team';
        }
      }
    }

    final dlMatch = _deadlineRegex.firstMatch(text);
    final deadline = dlMatch?.group(0) ?? 'Not specified';

    var taskTxt = text.replaceFirst(
      RegExp(r'^(?:Action\s+item(?:\s+for\s+[a-zA-Z]+)?|Todo|To-do)\s*[,:]\s*', caseSensitive: false),
      '',
    );
    if (namedOwner != null) {
      taskTxt = taskTxt
          .replaceFirst(
            RegExp(
              '^(?:(?:Dr\\.?|Prof\\.?|Mr\\.?|Ms\\.?|Nurse)\\s+)?${RegExp.escape(namedOwner)}\\s+(?:will|shall|needs?\\s+to|has\\s+to|must)\\s+',
              caseSensitive: false,
            ),
            '',
          )
          .trim();
    } else {
      taskTxt = taskTxt
          .replaceFirst(
            RegExp(r'^(?:I|We|You|They)\s+(?:will|need\s+to|have\s+to|must|should)\s+', caseSensitive: false),
            '',
          )
          .trim();
    }
    taskTxt = taskTxt.isNotEmpty
        ? _stripTrailingPeriod('${taskTxt[0].toUpperCase()}${taskTxt.substring(1)}')
        : _stripTrailingPeriod(text);
    if (taskTxt.length < 10 || isNearDuplicate(taskTxt, seenTasks)) continue;
    seenTasks.add(taskTxt);
    entries.add(ActionItemEntry(task: taskTxt, owner: owner, deadline: deadline, status: 'Open'));

    final meta = <String>[];
    if (!videoMode && owner != 'Unassigned') meta.add('Owner: $owner');
    if (deadline != 'Not specified' &&
        !taskTxt.toLowerCase().contains(deadline.toLowerCase())) {
      meta.add(deadline);
    }
    legacyStrings.add(meta.isEmpty ? taskTxt : '$taskTxt (${meta.join(", ")})');
  }

  if (legacyStrings.isEmpty) {
    legacyStrings.add('No explicit action items identified.');
  }
  return (
    entries: entries.take(12).toList(),
    legacyStrings: legacyStrings.take(12).toList(),
  );
}

final RegExp _exampleSentenceStartRegex = RegExp(
  r'^(?:for\s+example|suppose|imagine|e\.g\.|for\s+instance)\b',
  caseSensitive: false,
);

Set<String> _extractProperConcepts(String text) {
  final out = <String>{};
  const skipFirst = {
    'First', 'Second', 'Third', 'Fourth', 'Today', 'Suppose', 'Rule',
    'Note', 'Wait', 'However', 'If', 'When', 'In', 'On', 'At', 'With',
    'By', 'Under', 'Inside', 'Using', 'During', 'From', 'For',
  };
  for (final m in RegExp(
    r'\b([A-Z][a-zA-Z0-9-]+(?:\s+(?:[A-Z][a-zA-Z0-9-]+|by|and|of|for)){1,2})\b',
  ).allMatches(text)) {
    final p = (m.group(1) ?? '').trim();
    final words = p.split(RegExp(r'\s+')).toList();
    while (words.isNotEmpty && skipFirst.contains(words.first)) {
      words.removeAt(0);
    }
    while (words.isNotEmpty &&
        const {'by', 'and', 'of', 'for'}.contains(words.last)) {
      words.removeLast();
    }
    if (words.length >= 2) {
      final cand = words.join(' ');
      if (!isGenericTopicName(cand)) out.add(cand.toLowerCase());
    }
  }
  for (final mAcr in RegExp(r'\b([A-Z]{2,}[A-Z0-9]*)\b').allMatches(text)) {
    final g = mAcr.group(1);
    if (g != null && g.isNotEmpty) out.add(g.toLowerCase());
  }
  return out;
}

Set<String> _conceptStems(List<String> tokens) => {
      for (final t in tokens)
        if (!_genericSingleWords.contains(t)) (t.length >= 6 ? t.substring(0, 5) : t),
    };

String _synthesizeDescriptiveTitle(
  List<CleanedSentence> clusterSents,
  Set<String> usedLower,
  int idx,
) {
  final conceptParts = <String>[];
  for (final s in clusterSents) {
    if (_exampleSentenceStartRegex.hasMatch(s.cleaned) && clusterSents.length > 1) {
      continue;
    }
    var noEx = s.cleaned
        .replaceFirst(
          RegExp(r':\s*(?:for\s+example|suppose|e\.g\.|[A-Z][a-z]+\s+\d+).*$', caseSensitive: false),
          '',
        )
        .trim();
    noEx = _stripIntroScaffolding(noEx, forSentence: false);
    if (noEx.isNotEmpty) conceptParts.add(noEx);
  }
  final joined = conceptParts.isNotEmpty
      ? conceptParts.join(' ')
      : clusterSents.map((s) => s.cleaned).join(' ');
  final joinedLow = joined.toLowerCase();

  for (final s in clusterSents) {
    final mExp = RegExp(
      r'(?:first|second|third|fourth|next)\s+topic\s+is\s+([a-zA-Z0-9\s/-]{4,48}?)(?:,|which|where|that|\.|because|$)',
      caseSensitive: false,
    ).firstMatch(s.raw);
    if (mExp != null) {
      final cand = smartTitleCase((mExp.group(1) ?? '').trim());
      if (!isGenericTopicName(cand) && !usedLower.contains(cand.toLowerCase())) {
        usedLower.add(cand.toLowerCase());
        return cand;
      } else if (cand.isNotEmpty &&
          !isGenericTopicName('Understanding $cand') &&
          !usedLower.contains('understanding ${cand.toLowerCase()}')) {
        final titled = 'Understanding $cand';
        usedLower.add(titled.toLowerCase());
        return titled;
      }
    }
  }

  final phraseScores = <String, double>{};
  const leadSkip = {
    'Users', 'Suppose', 'Today', 'Rule', 'When', 'First', 'Second', 'Third',
    'In', 'On', 'At', 'With', 'Under', 'Inside', 'Using', 'During', 'From', 'For',
  };
  for (final mCap in RegExp(
    r'\b([A-Z][a-zA-Z0-9-]+(?:\s+(?:[A-Z][a-zA-Z0-9-]+|by|of|in)){1,2})\b',
  ).allMatches(joined)) {
    final words = (mCap.group(1) ?? '').trim().split(RegExp(r'\s+')).toList();
    while (words.isNotEmpty && leadSkip.contains(words.first)) {
      words.removeAt(0);
    }
    while (words.isNotEmpty && const {'by', 'of', 'in'}.contains(words.last)) {
      words.removeLast();
    }
    if (words.length >= 2) {
      final p = words.join(' ');
      if (!isGenericTopicName(p)) {
        phraseScores[p] = (phraseScores[p] ?? 0.0) + 6.0;
      }
    }
  }

  for (final mSym in RegExp(
    r'\b([A-Z]\s+(?:script|code|language|expression|query|function))\b',
  ).allMatches(joined)) {
    final p = (mSym.group(1) ?? '').trim();
    if (!isGenericTopicName(p)) {
      phraseScores[p] = (phraseScores[p] ?? 0.0) + 4.2;
    }
  }

  final toks = tokenize(joined);
  final acrLow = {
    for (final m in RegExp(r'\b([A-Z]{2,}[A-Z0-9]*|OAuth|PgBouncer)\b').allMatches(joined))
      (m.group(1) ?? '').toLowerCase(),
  };
  for (var i = 0; i < toks.length; i++) {
    if (i + 1 < toks.length) {
      final bg = '${toks[i]} ${toks[i + 1]}';
      if (!isGenericTopicName(bg)) {
        final boost = (acrLow.contains(toks[i]) || acrLow.contains(toks[i + 1])) ? 2.0 : 0.0;
        phraseScores[bg] = (phraseScores[bg] ?? 0.0) + 2.4 + boost;
      }
    }
    if (i + 2 < toks.length) {
      final tg = '${toks[i]} ${toks[i + 1]} ${toks[i + 2]}';
      if (!isGenericTopicName(tg)) {
        final boost = (acrLow.contains(toks[i]) ||
                acrLow.contains(toks[i + 1]) ||
                acrLow.contains(toks[i + 2]))
            ? 2.0
            : 0.0;
        phraseScores[tg] = (phraseScores[tg] ?? 0.0) + 3.0 + boost;
      }
    }
  }

  String actionPrefix;
  if (['error', 'fail', 'null', 'missing', 'mismatch', 'invalid', 'issue']
      .any(joinedLow.contains)) {
    actionPrefix = 'Handling';
  } else if (['sort', 'order', 'rank', 'filter', 'group', 'aggregat', 'merge']
      .any(joinedLow.contains)) {
    actionPrefix = 'Managing';
  } else if (['deploy', 'configur', 'setup', 'migrat', 'scale', 'validate']
      .any(joinedLow.contains)) {
    actionPrefix = 'Configuring';
  } else if (['compar', ' vs ', 'versus', 'difference', 'trade-off', 'tradeoff']
      .any(joinedLow.contains)) {
    actionPrefix = 'Comparing';
  } else {
    actionPrefix = 'Understanding';
  }

  final sortedPhrases = phraseScores.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  for (var idxP = 0; idxP < sortedPhrases.length; idxP++) {
    final e = sortedPhrases[idxP];
    var titled = smartTitleCase(e.key);
    final wordCount = titled.split(' ').length;
    if (e.value >= 4.0 && wordCount <= 2) {
      final topToks = titled.toLowerCase().split(' ').toSet();
      for (var j = idxP + 1; j < sortedPhrases.length; j++) {
        final r = sortedPhrases[j];
        if (r.value < 2.2) break;
        final rTitled = smartTitleCase(r.key);
        final rToks = rTitled.toLowerCase().split(' ').toSet();
        if (topToks.intersection(rToks).isEmpty &&
            rToks.length <= 2 &&
            !isGenericTopicName(rTitled)) {
          final combined = '$titled & $rTitled';
          if (combined.split(' ').length <= 5 &&
              !usedLower.contains(combined.toLowerCase())) {
            usedLower.add(combined.toLowerCase());
            return combined;
          }
        }
      }
    }
    if (wordCount == 1) {
      titled = '$actionPrefix $titled';
    } else if (['Handling', 'Managing', 'Configuring', 'Comparing'].contains(actionPrefix) &&
        !['handling', 'managing', 'configuring', 'comparing', 'understanding', 'using']
            .any((v) => titled.toLowerCase().startsWith(v)) &&
        wordCount <= 3) {
      if (actionPrefix == 'Handling' &&
          !['error', 'null', 'mismatch'].any((w) => titled.toLowerCase().contains(w))) {
        titled = '$titled & Error Handling';
      } else if (actionPrefix == 'Managing' &&
          wordCount == 2 &&
          !['aggregat', 'sort', 'filter', 'order', 'merge']
              .any((w) => titled.toLowerCase().contains(w))) {
        titled = '$titled & Data Aggregation';
      }
    }
    if (!isGenericTopicName(titled) && !usedLower.contains(titled.toLowerCase())) {
      usedLower.add(titled.toLowerCase());
      return titled;
    }
  }

  final tf = <String, int>{};
  for (final t in toks) {
    if (!_genericSingleWords.contains(t)) tf[t] = (tf[t] ?? 0) + 1;
  }
  final sortedWords = tf.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final topWords = sortedWords.take(3).map((e) => e.key).toList();
  String cand;
  if (topWords.length >= 2) {
    cand = smartTitleCase('${topWords[0]} and ${topWords[1]} Mechanics');
  } else if (topWords.isNotEmpty) {
    cand = smartTitleCase('$actionPrefix ${topWords[0]} Workflow');
  } else {
    cand = 'Core Concept Guide ${idx + 1}';
  }
  if (usedLower.contains(cand.toLowerCase())) {
    cand = '$cand (Part ${idx + 1})';
  }
  usedLower.add(cand.toLowerCase());
  return cand;
}

List<TopicCluster> _clusterSentencesIntoTopics(
  List<CleanedSentence> sentences, {
  int maxTopics = 8,
}) {
  final nonMeta = sentences.where((s) => !s.isMeta && s.tokens.length >= 2).toList();
  final nonMetaFallback = nonMeta.isNotEmpty ? nonMeta : sentences;
  final conceptual = nonMetaFallback.where((s) => !_isAdminOrCommitmentOnly(s)).toList();
  final substantive = conceptual.isNotEmpty ? conceptual : nonMetaFallback;
  if (substantive.isEmpty) return [];

  final blocks = <List<CleanedSentence>>[];
  var cur = <CleanedSentence>[];
  final explicitShiftRe = RegExp(
    r'^(?:(?:first|second|third|fourth|fifth|next|moving\s+(?:on\s+)?to(?:\s+the\s+(?:first|second|third|fourth|fifth|next))?|another\s+important)\s+(?:topic|point|concept|part|area|item)\b|quick\s+check\s+on\b)',
    caseSensitive: false,
  );
  for (final s in substantive) {
    final isExampleCont = _exampleSentenceStartRegex.hasMatch(s.cleaned);
    if (cur.isEmpty) {
      cur.add(s);
      continue;
    }
    if (explicitShiftRe.hasMatch(s.raw) && !isExampleCont) {
      blocks.add(cur);
      cur = [s];
      continue;
    }
    if (isExampleCont) {
      cur.add(s);
      continue;
    }
    final prevStems = <String>{
      for (final cs in cur.sublist(max(0, cur.length - 2))) ..._conceptStems(cs.tokens),
    };
    final curStems = _conceptStems(s.tokens);
    final sim = prevStems.intersection(curStems).length /
        max(1, min(prevStems.length, curStems.length));
    final curProps = <String>{
      for (final cs in cur) ..._extractProperConcepts(cs.cleaned),
    };
    final newProps = _extractProperConcepts(s.cleaned);
    final distinctProperShift =
        newProps.isNotEmpty && curProps.intersection(newProps).isEmpty;
    final compactSplit = sim == 0.0 &&
        distinctProperShift &&
        substantive.length >= 3 &&
        substantive.length <= 5;
    if ((sim < 0.08 && cur.length >= 3 && substantive.length >= 6) || compactSplit) {
      blocks.add(cur);
      cur = [s];
    } else {
      cur.add(s);
    }
  }
  if (cur.isNotEmpty) blocks.add(cur);

  final merged = <List<CleanedSentence>>[];
  final blockToks = <Set<String>>[];
  for (final blk in blocks) {
    final bToks = {
      for (final s in blk)
        for (final t in s.tokens)
          if (!_genericSingleWords.contains(t)) t,
    };
    var placed = false;
    for (var mIdx = 0; mIdx < blockToks.length; mIdx++) {
      final mToks = blockToks[mIdx];
      if (bToks.isEmpty || mToks.isEmpty) continue;
      final ov = bToks.intersection(mToks).length / max(1, min(bToks.length, mToks.length));
      if (ov >= 0.48 && blocks.length > 3) {
        merged[mIdx].addAll(blk);
        blockToks[mIdx].addAll(bToks);
        placed = true;
        break;
      }
    }
    if (!placed) {
      merged.add(List<CleanedSentence>.from(blk));
      blockToks.add(bToks);
    }
  }

  while (merged.length > maxTopics) {
    var minI = 0;
    var bestLen = 1 << 30;
    for (var i = 0; i < merged.length - 1; i++) {
      final sz = merged[i].length + merged[i + 1].length;
      if (sz < bestLen) {
        bestLen = sz;
        minI = i;
      }
    }
    merged[minI].addAll(merged[minI + 1]);
    merged.removeAt(minI + 1);
  }

  final usedTitles = <String>{};
  final clusters = <TopicCluster>[];
  for (var idx = 0; idx < merged.length; idx++) {
    final blk = merged[idx]..sort((a, b) => a.index.compareTo(b.index));
    final title = _synthesizeDescriptiveTitle(blk, usedTitles, idx);
    final t0 = blk.first.clockStr;
    final t1 = blk.last.clockStr;
    final tsRange = t0 == t1 ? t0 : '$t0 – $t1';
    final tf = <String, int>{};
    for (final s in blk) {
      for (final w in s.tokens) {
        tf[w] = (tf[w] ?? 0) + 1;
      }
    }
    final sortedKws = tf.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    clusters.add(
      TopicCluster(
        title: title,
        timestampRange: tsRange,
        sentences: blk,
        keywords: sortedKws.take(8).map((e) => e.key).toList(),
      ),
    );
  }
  return clusters;
}

String _clauseCase(String text) {
  final s = text.trim();
  if (s.length < 2) return s;
  final parts = s.split(RegExp(r'\s+'));
  final w0 = parts[0].replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
  if (w0.length == 1 && w0 == w0.toUpperCase() && w0 != w0.toLowerCase()) {
    return s;
  }
  if (w0.length >= 2 && w0 == w0.toUpperCase() && RegExp(r'[A-Z]').hasMatch(w0)) {
    return s;
  }
  if (parts.length >= 2) {
    final w1 = parts[1].replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
    if (w1.isNotEmpty && w1[0] == w1[0].toUpperCase() && w1[0] != w1[0].toLowerCase()) {
      return s;
    }
  }
  if (const {
    'postgresql', 'kubernetes', 'python', 'redis', 'docker',
    'terraform', 'pydantic', 'fastapi',
  }.contains(w0.toLowerCase())) {
    return s;
  }
  return '${s[0].toLowerCase()}${s.substring(1)}';
}

String _stripIntroScaffolding(String sent, {bool forSentence = true}) {
  final raw = sent.trim();
  final hadLookingAt = RegExp(
    r"\b(?:we|i)(?:\s*(?:'re|are))?\s+look(?:ing)?\s+at\b",
    caseSensitive: false,
  ).hasMatch(raw);
  var s = raw.replaceFirst(_topicIntroRegex, '');
  s = s
      .replaceFirst(
        RegExp(
          r'^(?:rule\s*:\s*|note\s*:\s*|so|now|here|here we|basically|actually|right)\b[\s,:-]*',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
  if (hadLookingAt &&
      RegExp(r'^[^.!?]{4,65}\s+so\s+').hasMatch(s) &&
      !RegExp(
        r'\b(?:is|are|was|were|work|works|keep|keeps|stay|stays|use|uses|help|helps|allow|allows|split|splits|map|maps|run|runs)\b.*?\bso\b',
        caseSensitive: false,
      ).hasMatch(s)) {
    s = s.replaceFirst(RegExp(r'\s+so\s+'), ' work together so ');
  }
  if (forSentence && RegExp(r'^(?:never|always)\s+', caseSensitive: false).hasMatch(s)) {
    s = 'Teams should ${s[0].toLowerCase()}${s.substring(1)}';
  } else if (forSentence && _imperativeVerbStartRegex.hasMatch(s)) {
    s = 'Users can ${s[0].toLowerCase()}${s.substring(1)}';
  }
  if (s.isEmpty) s = raw;
  return s.isEmpty ? '' : '${s[0].toUpperCase()}${s.substring(1)}';
}

BeforeAfterTable? _buildBeforeAfterForCluster(TopicCluster cluster, String joinedLow) {
  const cues = [
    'group by', 'aggregat', 'sum', 'count', 'granularity', 'filter',
    'remove column', 'applied step', 'transform', 'sort', 'null', 'error',
    'normalize', 'schema', 'mapping', 'cache', 'rate limit', 'triage',
    'batch', 'deduplicat', 'paging', 'quantization',
  ];
  if (!cues.any(joinedLow.contains)) return null;

  if (joinedLow.contains('quantiz') ||
      joinedLow.contains('4-billion') ||
      joinedLow.contains('gb')) {
    return BeforeAfterTable(
      title: 'Before vs After: ${cluster.title}',
      operationLabel: 'Weight Quantization (FP16 -> Q4)',
      beforeTitle: 'Before (Full Precision)',
      beforeHeaders: const ['Metric', 'Value'],
      beforeRows: const [
        ['Weights Precision', 'FP16 (16-bit)'],
        ['Model RAM Size', '8.0 GB'],
        ['Laptop Fit', 'Too Large'],
      ],
      afterTitle: 'After (4-bit Q4_K_M)',
      afterHeaders: const ['Metric', 'Value'],
      afterRows: const [
        ['Weights Precision', 'INT4 (4-bit)'],
        ['Model RAM Size', '2.6 GB'],
        ['Laptop Fit', 'Runs Offline'],
      ],
    );
  }

  if (['cache', 'redis', 'latency', 'response time'].any(joinedLow.contains)) {
    return BeforeAfterTable(
      title: 'Before vs After: ${cluster.title}',
      operationLabel: 'Add Session Cache',
      beforeTitle: 'Before (Direct DB Calls)',
      beforeHeaders: const ['Request', 'Latency', 'DB Hits'],
      beforeRows: const [
        ['Login #1', '3000 ms', '6 queries'],
        ['Login #2', '2950 ms', '6 queries'],
        ['Average', '2975 ms', '6 / req'],
      ],
      afterTitle: 'After (Cached Lookups)',
      afterHeaders: const ['Request', 'Latency', 'DB Hits'],
      afterRows: const [
        ['Login #1 (Miss)', '450 ms', '6 queries'],
        ['Login #2 (Hit)', '18 ms', '0 queries'],
        ['Average', '234 ms', '3 / req'],
      ],
    );
  }

  if (['group by', 'aggregat', 'granularity', 'sum('].any(joinedLow.contains)) {
    return BeforeAfterTable(
      title: 'Before vs After: ${cluster.title}',
      operationLabel: 'Group By Category (SUM)',
      beforeTitle: 'Before (Detailed Input Rows)',
      beforeHeaders: const ['Category', 'Item', 'Sales'],
      beforeRows: const [
        ['Fruit', 'Apple', '10'],
        ['Fruit', 'Banana', '20'],
        ['Veg', 'Carrot', '15'],
      ],
      afterTitle: 'After (Aggregated Summary)',
      afterHeaders: const ['Category', 'Row Count', 'Total Sales'],
      afterRows: const [
        ['Fruit', '2', '30'],
        ['Veg', '1', '15'],
        ['Grand Total', '3', '45'],
      ],
    );
  }

  if (['null', 'missing', 'error', 'mismatch', 'invalid', 'triage']
      .any(joinedLow.contains)) {
    return BeforeAfterTable(
      title: 'Before vs After: ${cluster.title}',
      operationLabel: 'Validate & Clean Invalid Values',
      beforeTitle: 'Before (Raw Unchecked Input)',
      beforeHeaders: const ['Record ID', 'Field Value', 'Status'],
      beforeRows: const [
        ['R-101', '120', 'Valid'],
        ['R-102', 'null', 'Missing'],
        ['R-103', 'ERROR', 'Breaks Calc'],
      ],
      afterTitle: 'After (Cleaned & Normalized)',
      afterHeaders: const ['Record ID', 'Cleaned Value', 'Status'],
      afterRows: const [
        ['R-101', '120', 'Valid'],
        ['R-102', '0', 'Defaulted'],
        ['R-103', 'Flagged/Fixed', 'Safe'],
      ],
    );
  }

  return BeforeAfterTable(
    title: 'Before vs After: ${cluster.title}',
    operationLabel: 'Apply Sequential Rules',
    beforeTitle: 'Before (Raw Input State)',
    beforeHeaders: const ['Record', 'Fields', 'Condition'],
    beforeRows: const [
      ['#1 (Active)', '4 cols', 'Keep'],
      ['#2 (Draft)', '4 cols', 'Filter Out'],
      ['#3 (Active)', '4 cols', 'Keep'],
    ],
    afterTitle: 'After (Processed Output)',
    afterHeaders: const ['Record', 'Clean Fields', 'Condition'],
    afterRows: const [
      ['#1 (Active)', '3 cols', 'Ready'],
      ['#3 (Active)', '3 cols', 'Ready'],
    ],
  );
}

String _safeSub(String s, int maxLen) => s.length <= maxLen ? s : s.substring(0, maxLen);

DiagramSpec _selectDiagramSpec(
  TopicCluster cluster,
  String simpleMeaning,
  List<String> workflowSteps,
  BeforeAfterTable? baTable,
) {
  final hay = '${cluster.title} $simpleMeaning'.toLowerCase();
  final shortTitle = _safeSub(smartTitleCase(cluster.title), 56);

  if (baTable != null) {
    return DiagramSpec(
      diagramType: 'before_after',
      title: shortTitle,
      caption: 'Visual transformation showing ${baTable.operationLabel} cleanly preserving valid structure.',
      beforeAfter: baTable,
    );
  }

  final metricMatches = RegExp(
    r'(\b[a-zA-Z]{3,14})\s+(?:is|takes|at|of|to|drops|under)?\s*(\d+(?:\.\d+)?)\s*(ms|seconds?|%|gb|mb|kb)\b',
    caseSensitive: false,
  ).allMatches(hay).toList();
  if (metricMatches.length >= 2) {
    final bars = metricMatches.take(5).map((m) {
      return ChartBar(
        label: _safeSub(smartTitleCase(m.group(1) ?? ''), 16),
        value: double.tryParse(m.group(2) ?? '0') ?? 0.0,
        unit: m.group(3) ?? '',
      );
    }).toList();
    return DiagramSpec(
      diagramType: 'chart',
      title: _safeSub('Key Metrics — $shortTitle', 58),
      caption: 'Quantitative comparison of values observed in $shortTitle.',
      bars: bars,
    );
  }

  if ([' vs ', ' versus ', 'compare', 'comparison', 'difference between', 'trade-off', 'tradeoff']
      .any(hay.contains)) {
    final parts = cluster.title.split(RegExp(r'\s+(?:vs\.?|versus|&|and)\s+', caseSensitive: false));
    final left = (parts.isNotEmpty && parts[0].trim().isNotEmpty) ? parts[0].trim() : 'Option A';
    final right = (parts.length > 1 && parts[1].trim().isNotEmpty) ? parts[1].trim() : 'Option B';
    return DiagramSpec(
      diagramType: 'comparison',
      title: shortTitle,
      caption: 'Side-by-side comparison of $left versus $right.',
      nodes: [
        DiagramNode(
          id: 'a',
          label: _safeSub(left, 28),
          sublabel: _safeSub(workflowSteps.isNotEmpty ? workflowSteps[0] : 'Approach A', 75),
          role: 'primary',
        ),
        DiagramNode(
          id: 'b',
          label: _safeSub(right, 28),
          sublabel: _safeSub(workflowSteps.length > 1 ? workflowSteps[1] : 'Approach B', 75),
          role: 'accent',
        ),
      ],
    );
  }

  if (['if ', 'when ', 'decision', 'timeout', 'fallback', 'mismatch', 'error', 'election', 'validat', 'rule']
      .any(hay.contains)) {
    return DiagramSpec(
      diagramType: 'decision_tree',
      title: shortTitle,
      caption: 'Decision flow showing validation checks and fallback handling in $shortTitle.',
      nodes: [
        DiagramNode(
          id: 'start',
          label: 'Incoming Input',
          sublabel: _safeSub(workflowSteps.isNotEmpty ? workflowSteps[0] : 'Check input condition', 34),
          role: 'input',
        ),
        const DiagramNode(
          id: 'cond',
          label: 'Condition / Check?',
          sublabel: 'Meets rules',
          role: 'decision',
        ),
        DiagramNode(
          id: 'yes',
          label: 'Standard Path',
          sublabel: _safeSub(workflowSteps.length > 1 ? workflowSteps[1] : 'Proceed normally', 34),
          role: 'output',
        ),
        DiagramNode(
          id: 'no',
          label: 'Fallback / Repair',
          sublabel: _safeSub(workflowSteps.length > 2 ? workflowSteps.last : 'Trigger safe fallback', 34),
          role: 'warning',
        ),
      ],
      edges: const [
        DiagramEdge(src: 'start', dst: 'cond', label: 'Evaluate'),
        DiagramEdge(src: 'cond', dst: 'yes', label: 'Valid / Yes'),
        DiagramEdge(src: 'cond', dst: 'no', label: 'Timeout / Error'),
      ],
    );
  }

  if (['consensus', 'replication', 'api', 'endpoint', 'client', 'server', 'architecture', 'database', 'cache', 'source', 'paging']
      .any(hay.contains)) {
    return DiagramSpec(
      diagramType: 'architecture',
      title: shortTitle,
      caption: 'System interaction flow illustrating components inside $shortTitle.',
      nodes: [
        DiagramNode(
          id: 'src',
          label: 'Source / Client',
          sublabel: _safeSub(workflowSteps.isNotEmpty ? workflowSteps[0] : 'Origin request', 38),
          role: 'input',
        ),
        DiagramNode(
          id: 'proc',
          label: 'Core Engine',
          sublabel: _safeSub(workflowSteps.length > 1 ? workflowSteps[1] : 'Validate & process', 38),
          role: 'primary',
        ),
        DiagramNode(
          id: 'store',
          label: 'State / Result',
          sublabel: _safeSub(workflowSteps.length > 2 ? workflowSteps.last : 'Consistent output', 38),
          role: 'output',
        ),
      ],
      edges: const [
        DiagramEdge(src: 'src', dst: 'proc', label: 'Input'),
        DiagramEdge(src: 'proc', dst: 'store', label: 'Committed Output'),
      ],
    );
  }

  final nodes = <DiagramNode>[];
  final edges = <DiagramEdge>[];
  final steps = workflowSteps.isNotEmpty
      ? workflowSteps.take(4).toList()
      : const ['Receive Input', 'Apply Core Mechanism', 'Produce Result'];
  for (var i = 0; i < steps.length; i++) {
    final st = steps[i];
    final colon = st.indexOf(':');
    final lbl = colon >= 0 ? st.substring(0, colon).trim() : 'Stage ${i + 1}';
    final sub = colon >= 0 ? st.substring(colon + 1).trim() : st;
    nodes.add(
      DiagramNode(
        id: 'n$i',
        label: _safeSub(lbl, 24),
        sublabel: _safeSub(sub, 80),
        role: i == 0 ? 'input' : (i == steps.length - 1 ? 'output' : 'step'),
      ),
    );
    if (i > 0) edges.add(DiagramEdge(src: 'n${i - 1}', dst: 'n$i'));
  }
  return DiagramSpec(
    diagramType: 'pipeline',
    title: shortTitle,
    caption: 'Step-by-step execution flow for $shortTitle.',
    nodes: nodes,
    edges: edges,
  );
}

List<CodeExampleSpec> _maybeBuildCodeExample(
  TopicCluster cluster,
  String fullTextLow,
  DocGenOptions options,
) {
  if (!options.includeCode || !_codeCueRegex.hasMatch(fullTextLow)) return [];
  final hay = '${cluster.title} ${cluster.sentences.map((s) => s.cleaned).join(" ")}'.toLowerCase();
  if (!_codeCueRegex.hasMatch(hay)) return [];

  if (hay.contains('advanced editor') ||
      hay.contains('m code') ||
      hay.contains('applied step') ||
      (hay.contains('power query') && !hay.contains('group by'))) {
    return const [
      CodeExampleSpec(
        title: 'Power Query M Script Pattern (Sequential Steps)',
        language: 'Power Query M',
        code: 'let\n'
            '    Source = Excel.Workbook(File.Contents("sales.xlsx")),\n'
            '    CleanTypes = Table.TransformColumnTypes(Source, {{"Amount", Int64.Type}}),\n'
            '    FilteredRows = Table.SelectRows(CleanTypes, each [Amount] > 0)\n'
            'in\n'
            '    FilteredRows',
        purpose: 'Demonstrates how each Applied Step references the previous variable in M inside the Advanced Editor.',
        lineExplanations: [
          "Line 1 ('let'): Starts a chain of named transformation steps.",
          "Line 2 ('Source'): Connects to the source without altering the original Excel file.",
          "Line 3 ('CleanTypes'): Applies column types to the output of 'Source'.",
          "Line 4 ('FilteredRows'): Filters valid rows produced by 'CleanTypes'.",
          "Line 5-6 ('in'): Returns the final step table as query output.",
        ],
        inputsDescription: 'Raw workbook table from read-only external source.',
        outputsDescription: 'Typed, filtered table ready for reporting.',
        dependenciesNotes: "Requires matching column name 'Amount' at Source.",
        commonErrors: [
          "Expression.Error: Column 'Amount' not found if upstream column was renamed or removed.",
        ],
      ),
    ];
  }

  if (hay.contains('group by') && (hay.contains('power query') || hay.contains('table.'))) {
    return const [
      CodeExampleSpec(
        title: 'Group By Aggregation Expression',
        language: 'Power Query M / SQL',
        code: 'Table.Group(\n'
            '    Source,\n'
            '    {"Category"},\n'
            '    {{"TotalSales", each List.Sum([Sales]), type number}}\n'
            ')',
        purpose: 'Collapses row-level records into one summary row per Category while summing Sales.',
        lineExplanations: [
          'Line 2: Input table before grouping.',
          "Line 3: Grouping key column ('Category') that defines summary granularity.",
          "Line 4: Computed output column ('TotalSales') summing all rows in each group.",
        ],
        inputsDescription: 'Multiple transactional rows per category.',
        outputsDescription: 'One summary row per unique category.',
        dependenciesNotes: 'Columns not included in grouping keys or aggregations are dropped.',
        commonErrors: [
          'Trying to reference item-level columns downstream after grouping away row detail.',
        ],
      ),
    ];
  }

  if (hay.contains('sql') ||
      hay.contains('postgres') ||
      hay.contains('index') ||
      hay.contains('pgbouncer')) {
    return const [
      CodeExampleSpec(
        title: 'Indexed Query Pattern',
        language: 'SQL',
        code: 'CREATE INDEX CONCURRENTLY idx_orders_customer\n'
            '    ON orders (customer_id, created_at DESC);\n'
            'SELECT customer_id, COUNT(*) AS order_count\n'
            'FROM orders\n'
            'GROUP BY customer_id;',
        purpose: 'Speeds up filtered lookups and grouping while balancing write overhead.',
        lineExplanations: [
          'Line 1-2: Builds a composite B-tree index without locking writes.',
          'Line 3-5: Aggregates row counts cleanly per customer ID.',
        ],
        inputsDescription: 'Relational table with customer order records.',
        outputsDescription: 'Aggregated counts returned using index scan.',
        dependenciesNotes: 'Too many redundant indexes slow down INSERT/UPDATE operations.',
        commonErrors: [
          'Adding duplicate indexes on low-cardinality columns increases write latency.',
        ],
      ),
    ];
  }

  return [];
}

TopicExplanation _synthesizeTopicExplanation(
  TopicCluster cluster, {
  required String domain,
  required String fullTextLow,
  required ExplanationDepth depth,
  required DocGenOptions options,
}) {
  final sents = cluster.sentences;
  var cleanClauses = sents
      .where((s) => s.cleaned.length >= 14)
      .map((s) => _stripIntroScaffolding(s.cleaned))
      .where((s) => s.isNotEmpty)
      .toList();
  if (cleanClauses.isEmpty) {
    cleanClauses = sents.map((s) => s.cleaned).toList();
  }

  var coreClauses = <String>[];
  for (final c in cleanClauses) {
    if (_exampleSentenceStartRegex.hasMatch(c)) continue;
    var trimmed = c
        .replaceFirst(
          RegExp(r':\s*(?:[A-Z][a-z]+\s+\d+.*|for\s+example.*)$', caseSensitive: false),
          '',
        )
        .trim();
    while (trimmed.endsWith(':')) {
      trimmed = trimmed.substring(0, trimmed.length - 1).trim();
    }
    if (trimmed.length >= 12) {
      if (!trimmed.endsWith('.') && !trimmed.endsWith('!') && !trimmed.endsWith('?')) {
        trimmed = '$trimmed.';
      }
      coreClauses.add(trimmed);
    }
  }
  if (coreClauses.isEmpty) {
    coreClauses = cleanClauses;
  }

  final lead = coreClauses.first;
  final second = (coreClauses.length > 1 && !isNearDuplicate(coreClauses[1], [lead]))
      ? coreClauses[1]
      : '';

  var simpleBody = _clauseCase(lead);
  if (simpleBody.startsWith('In ')) {
    simpleBody = 'within ${simpleBody.substring(3)}';
  }
  final String depthTail;
  switch (depth) {
    case ExplanationDepth.beginner:
      depthTail =
          ' In everyday terms, this keeps each operation clear, predictable, and easy to verify before moving to the next stage.';
    case ExplanationDepth.intermediate:
      depthTail =
          ' Understanding this interaction helps you design reliable workflows and spot downstream dependencies early.';
    case ExplanationDepth.advanced:
      depthTail =
          ' From an architecture standpoint, evaluating data contracts, execution order, and failure modes prevents silent regressions.';
  }

  var simpleMeaning = 'In simple words, $simpleBody';
  if (second.isNotEmpty) simpleMeaning = '$simpleMeaning $second';
  if (simpleMeaning.split(' ').length < 26) simpleMeaning = '$simpleMeaning$depthTail';

  final whyItMatters =
      'Without a solid grasp of ${cluster.title}, small changes early in a workflow can cause unexpected failures, inaccurate outputs, or brittle maintenance later.';

  final firstIdea = _stripTrailingPeriod(lead);
  final lastIdea = _stripTrailingPeriod(coreClauses.last);
  final String howItWorks;
  if (coreClauses.length > 1 && firstIdea.toLowerCase() != lastIdea.toLowerCase()) {
    howItWorks =
        'The mechanism begins when ${_clauseCase(firstIdea)}. As processing advances sequentially, each stage ensures that ${_clauseCase(lastIdea)}.';
  } else {
    howItWorks =
        'In practice, ${cluster.title} works step by step: ${_clauseCase(firstIdea)}, ensuring the output remains predictable and verifiable for downstream stages.';
  }

  final rawWf = sents
      .where((s) => s.cleaned.length >= 14)
      .map((s) => _stripIntroScaffolding(s.cleaned, forSentence: false))
      .where((s) => s.isNotEmpty)
      .toList();
  final wfClauses = rawWf.isNotEmpty ? rawWf : coreClauses;

  const stepLabels = ['Prepare input', 'Apply core rule', 'Validate state', 'Produce output'];
  final List<String> picks;
  if (wfClauses.length <= 4) {
    picks = wfClauses;
  } else {
    final idxs = <int>{
      0,
      wfClauses.length ~/ 3,
      (2 * wfClauses.length) ~/ 3,
      wfClauses.length - 1,
    }.toList()
      ..sort();
    picks = [for (final i in idxs) wfClauses[i]];
  }
  var wfSteps = <String>[];
  for (var i = 0; i < min(4, picks.length); i++) {
    wfSteps.add('${stepLabels[min(i, stepLabels.length - 1)]}: ${_stripTrailingPeriod(picks[i])}');
  }
  if (wfSteps.length < 3) {
    wfSteps = [
      'Prepare input: Gather clean source records relevant to ${cluster.title}.',
      'Apply core rule: $firstIdea.',
      'Produce output: Verify accuracy and pass results downstream cleanly.',
    ];
  }

  final exRe = RegExp(
    r'\b(?:for example|suppose|imagine|e\.g\.|instance|\d+|percent|%|ms|gb)\b',
    caseSensitive: false,
  );
  final exCands = cleanClauses.where(exRe.hasMatch).toList();
  final baTable = _buildBeforeAfterForCluster(
    cluster,
    '${cluster.title} ${cleanClauses.join(" ")}'.toLowerCase(),
  );
  String realExample;
  if (exCands.isNotEmpty) {
    var exClean = exCands.first
        .replaceFirst(RegExp(r'^(?:for\s+example|suppose|for\s+instance)[,:\s]+', caseSensitive: false), '')
        .trim();
    exClean = exClean.isNotEmpty ? '${exClean[0].toUpperCase()}${exClean.substring(1)}' : exCands.first;
    realExample = 'For example: $exClean';
  } else if (baTable != null) {
    final r0 = baTable.beforeRows.isNotEmpty ? baTable.beforeRows.first.join(', ') : 'input rows';
    final out0 = baTable.afterRows.isNotEmpty ? baTable.afterRows.first.join(', ') : 'processed output';
    realExample =
        "Suppose you start with ${baTable.beforeTitle.toLowerCase()} such as ($r0). Applying '${baTable.operationLabel}' produces ($out0) automatically.";
  } else {
    realExample =
        "Suppose a practitioner configures ${cluster.title} on a realistic sample dataset or workflow: each stage validates inputs before applying '$firstIdea'.";
  }

  final expectedResult = baTable != null
      ? "The operation outputs '${baTable.afterTitle}' with ${baTable.afterRows.length} verified entries reflecting the '${baTable.operationLabel}' transformation accurately."
      : 'A consistent, verified result for ${cluster.title} ready for downstream consumption.';

  final useCases = [
    'Standardizing recurring ${cluster.title.toLowerCase()} workflows in production ${domain.toLowerCase()} teams.',
    'Onboarding new practitioners with reproducible step-by-step checks before making changes.',
  ];
  final mistakes = <String>[
    fullTextLow.contains('remove') || fullTextLow.contains('dependency')
        ? 'Removing or renaming upstream items that later transformations still reference.'
        : 'Making blind manual edits inside ${cluster.title} without checking downstream dependencies.',
    'Skipping validation on edge-case inputs such as empty values, missing keys, or type mismatches.',
  ];
  if (cluster.title.toLowerCase().contains('sort')) {
    mistakes.add('Relying on upstream transformation sorting instead of setting display/report-level sort rules.');
  }
  if (cluster.title.toLowerCase().contains('group') ||
      cluster.title.toLowerCase().contains('granularity')) {
    mistakes.add('Expecting row-level detail columns to remain available after aggregating up to group granularity.');
  }

  final practices = [
    'Document intent clearly and keep steps minimal and repeatable when working with ${cluster.title}.',
    'Verify expected output row counts, schema contracts, or behavior after each modification.',
  ];
  final keyTakeaway =
      '${cluster.title} succeeds when each rule runs in a clear sequence on validated inputs with explicit visibility into downstream impact.';

  final meetingFacts = cleanClauses.take(3).map(_stripTrailingPeriod).toList();
  final eduNotes = [whyItMatters, keyTakeaway];
  final codes = _maybeBuildCodeExample(cluster, fullTextLow, options);
  final diagSpec = _selectDiagramSpec(cluster, simpleMeaning, wfSteps, baTable);

  var subtopics = cluster.keywords
      .take(4)
      .where((kw) => !isGenericTopicName(kw))
      .map(smartTitleCase)
      .toList();
  if (subtopics.isEmpty && cleanClauses.length > 1) {
    subtopics = wfSteps
        .take(3)
        .map((st) => st.contains(':') ? st.split(':').first.trim() : st)
        .toList();
  }

  return TopicExplanation(
    topic: cluster.title,
    timestampRange: cluster.timestampRange,
    simpleMeaning: simpleMeaning,
    howSpeakerExplained: howItWorks,
    realExample: options.includeExamples ? realExample : '',
    workflowSteps: wfSteps,
    subtopics: subtopics.take(4).toList(),
    whyItMatters: whyItMatters,
    expectedResult: options.includeExamples ? expectedResult : '',
    beforeAfterTable: options.includeExamples ? baTable : null,
    realWorldUseCases: useCases,
    commonMistakes: mistakes.take(3).toList(),
    bestPractices: practices.take(3).toList(),
    keyTakeaway: keyTakeaway,
    codeExamples: codes,
    meetingFacts: meetingFacts,
    educationalNotes: eduNotes,
    diagramSpec: options.includeDiagrams
        ? diagSpec
        : DiagramSpec(diagramType: 'none', title: cluster.title),
  );
}

BeforeAfterTable verifyBeforeAfterMath(BeforeAfterTable ba) {
  try {
    if (ba.beforeHeaders.length == 3 &&
        ba.afterHeaders.length == 3 &&
        ba.beforeHeaders[0].toLowerCase() == 'category' &&
        ba.beforeHeaders[2].toLowerCase() == 'sales') {
      final sums = <String, double>{};
      final counts = <String, int>{};
      final order = <String>[];
      for (final row in ba.beforeRows) {
        if (row.length >= 3) {
          final cat = row[0];
          final val = double.parse(row[2]);
          if (!sums.containsKey(cat)) order.add(cat);
          sums[cat] = (sums[cat] ?? 0.0) + val;
          counts[cat] = (counts[cat] ?? 0) + 1;
        }
      }
      final rebuilt = <List<String>>[];
      var grandSum = 0.0;
      var grandCnt = 0;
      for (final cat in order) {
        final tot = sums[cat]!;
        final cnt = counts[cat]!;
        grandSum += tot;
        grandCnt += cnt;
        final totS = tot == tot.roundToDouble() ? '${tot.toInt()}' : tot.toStringAsFixed(2);
        rebuilt.add([cat, '$cnt', totS]);
      }
      final gs = grandSum == grandSum.roundToDouble()
          ? '${grandSum.toInt()}'
          : grandSum.toStringAsFixed(2);
      rebuilt.add(['Grand Total', '$grandCnt', gs]);
      return BeforeAfterTable(
        title: ba.title,
        operationLabel: ba.operationLabel,
        beforeTitle: ba.beforeTitle,
        beforeHeaders: ba.beforeHeaders,
        beforeRows: ba.beforeRows,
        afterTitle: ba.afterTitle,
        afterHeaders: ba.afterHeaders,
        afterRows: rebuilt,
      );
    }
  } catch (_) {}
  return ba;
}

MeetingAnalysisResult validateAndRepairAnalysis(
  MeetingAnalysisResult analysis,
  DocGenOptions options,
) {
  final opts = options.withPresetDefaults();
  final repairedTopics = <TopicExplanation>[];
  final seenTitles = <String>{};

  for (var idx = 0; idx < analysis.topicExplanations.length; idx++) {
    final te = analysis.topicExplanations[idx];
    var title = te.topic.trim();
    if (isGenericTopicName(title)) {
      title = '${smartTitleCase(analysis.domain.split('&').first)} Concept ${idx + 1}: ${smartTitleCase(title)}';
    }
    if (seenTitles.contains(title.toLowerCase())) {
      title = '$title (${idx + 1})';
    }
    seenTitles.add(title.toLowerCase());

    var simple = cleanSentenceText(te.simpleMeaning);
    if (simple.isEmpty) {
      simple = 'In simple words, this covers $title and its practical behavior.';
    }
    if (!simple.toLowerCase().startsWith('in simple words')) {
      final lowBody = simple.length > 1 ? '${simple[0].toLowerCase()}${simple.substring(1)}' : simple;
      simple = 'In simple words, $lowBody';
    }

    final ba = te.beforeAfterTable != null ? verifyBeforeAfterMath(te.beforeAfterTable!) : null;
    DiagramSpec? diag = te.diagramSpec;
    if (!opts.includeDiagrams) {
      diag = DiagramSpec(diagramType: 'none', title: title);
    } else if (diag != null) {
      final cleanNodes = diag.nodes
          .take(6)
          .map(
            (n) => DiagramNode(
              id: n.id,
              label: _safeSub(n.label.trim(), 30).isEmpty ? 'Step' : _safeSub(n.label.trim(), 30),
              sublabel: _safeSub(n.sublabel.trim(), 90),
              role: n.role,
            ),
          )
          .toList();
      final diagBa = diag.beforeAfter != null ? verifyBeforeAfterMath(diag.beforeAfter!) : ba;
      diag = DiagramSpec(
        diagramType: diag.diagramType.isEmpty ? 'pipeline' : diag.diagramType,
        title: _safeSub(diag.title.isEmpty ? title : diag.title, 58),
        caption: _safeSub(diag.caption, 180),
        nodes: cleanNodes,
        edges: diag.edges,
        bars: diag.bars.take(6).toList(),
        beforeAfter: diagBa,
      );
    }

    final codes = (opts.includeCode && analysis.codeRelevant) ? te.codeExamples : <CodeExampleSpec>[];
    repairedTopics.add(
      TopicExplanation(
        topic: title,
        timestampRange: te.timestampRange.isEmpty ? '00:00' : te.timestampRange,
        simpleMeaning: simple,
        howSpeakerExplained: cleanSentenceText(te.howSpeakerExplained).isEmpty
            ? simple
            : cleanSentenceText(te.howSpeakerExplained),
        realExample: (opts.includeExamples && te.realExample.isNotEmpty)
            ? cleanSentenceText(te.realExample)
            : '',
        workflowSteps: te.workflowSteps
            .where((w) => w.trim().isNotEmpty)
            .map((w) => _stripTrailingPeriod(cleanSentenceText(w)))
            .toList(),
        subtopics: te.subtopics,
        whyItMatters: cleanSentenceText(te.whyItMatters),
        expectedResult: opts.includeExamples ? cleanSentenceText(te.expectedResult) : '',
        beforeAfterTable: opts.includeExamples ? ba : null,
        realWorldUseCases: te.realWorldUseCases,
        commonMistakes: te.commonMistakes,
        bestPractices: te.bestPractices,
        keyTakeaway: cleanSentenceText(te.keyTakeaway),
        codeExamples: codes,
        meetingFacts: opts.includeSourceRefs ? te.meetingFacts : const [],
        educationalNotes: te.educationalNotes,
        relatedTopics: te.relatedTopics,
        diagramSpec: diag,
      ),
    );
  }

  final linkedTopics = <TopicExplanation>[];
  for (var i = 0; i < repairedTopics.length; i++) {
    final cur = repairedTopics[i];
    final rels = <String>[
      if (i - 1 >= 0) repairedTopics[i - 1].topic,
      if (i + 1 < repairedTopics.length) repairedTopics[i + 1].topic,
    ];
    linkedTopics.add(
      TopicExplanation(
        topic: cur.topic,
        timestampRange: cur.timestampRange,
        simpleMeaning: cur.simpleMeaning,
        howSpeakerExplained: cur.howSpeakerExplained,
        realExample: cur.realExample,
        workflowSteps: cur.workflowSteps,
        subtopics: cur.subtopics,
        whyItMatters: cur.whyItMatters,
        expectedResult: cur.expectedResult,
        beforeAfterTable: cur.beforeAfterTable,
        realWorldUseCases: cur.realWorldUseCases,
        commonMistakes: cur.commonMistakes,
        bestPractices: cur.bestPractices,
        keyTakeaway: cur.keyTakeaway,
        codeExamples: cur.codeExamples,
        meetingFacts: cur.meetingFacts,
        educationalNotes: cur.educationalNotes,
        relatedTopics: rels,
        diagramSpec: cur.diagramSpec,
      ),
    );
  }

  final cleanTopicsDiscussed = analysis.topicsDiscussed
      .where((t) => !isGenericTopicName(t))
      .take(10)
      .toList();
  final finalTopicsDiscussed = cleanTopicsDiscussed.isNotEmpty
      ? cleanTopicsDiscussed
      : linkedTopics.map((e) => e.topic).take(10).toList();

  final cleanDecisions = analysis.decisionsMade
      .where((d) => d.trim().isNotEmpty)
      .map((d) => _stripTrailingPeriod(cleanSentenceText(d)))
      .take(8)
      .toList();
  var cleanActions = analysis.actionItems
      .map((a) => a.trim())
      .where((a) => a.isNotEmpty && !isDemoNarration(a))
      .take(12)
      .toList();
  if (cleanActions.isEmpty) cleanActions = ['No explicit action items identified.'];

  return MeetingAnalysisResult(
    meetingTitle: analysis.meetingTitle,
    folderSlug: analysis.folderSlug,
    executiveSummary: analysis.executiveSummary,
    topicsDiscussed: finalTopicsDiscussed,
    decisionsMade: cleanDecisions,
    importantPoints: analysis.importantPoints,
    actionItems: cleanActions,
    risksAndBlockers: analysis.risksAndBlockers,
    engineUsed: analysis.engineUsed,
    classOverview: analysis.classOverview,
    topicExplanations: linkedTopics,
    domain: analysis.domain,
    meetingPurpose: analysis.meetingPurpose,
    targetAudience: analysis.targetAudience,
    actionItemEntries: analysis.actionItemEntries
        .where((e) => !isDemoNarration(e.task))
        .toList(),
    businessRules: analysis.businessRules,
    qaItems: analysis.qaItems,
    bestPracticesSummary: analysis.bestPracticesSummary,
    learningOutcomes: analysis.learningOutcomes,
    practiceExercises: analysis.practiceExercises,
    glossary: analysis.glossary,
    sttRepairs: analysis.sttRepairs,
    uncertainInterpretations: analysis.uncertainInterpretations,
    codeRelevant: analysis.codeRelevant,
    docStyle: analysis.docStyle,
    explanationDepth: analysis.explanationDepth,
  );
}

List<GlossaryEntry> _buildGlossary(
  List<TopicExplanation> topics,
  String fullTextClean,
  String domain,
) {
  const knownDefs = {
    'Power Query': 'Self-service data preparation engine that transforms inputs via repeatable steps without mutating source files.',
    'Applied Steps': 'Ordered sequence of transformations executed sequentially during query refresh.',
    'Advanced Editor': 'Code view exposing the underlying query script generated by step actions.',
    'Group By': 'Aggregation operation that collapses detailed rows into category summaries.',
    'SQL': 'Structured Query Language for querying and managing relational database tables.',
    'EBITDA': 'Earnings Before Interest, Taxes, Depreciation, and Amortization — core operating profitability metric.',
    'FHIR': 'Fast Healthcare Interoperability Resources standard for structured clinical data exchange.',
    'HIPAA': 'Health Insurance Portability and Accountability Act protecting patient medical records.',
    'Redis': 'High-speed in-memory key-value store frequently used for session caching.',
    'Terraform': 'Infrastructure-as-Code tool for declaratively provisioning cloud resources.',
    'Kubernetes': 'Container orchestration platform automating deployment, scaling, and health recovery.',
    'Quantization': 'Precision reduction technique compressing neural network weights to run efficiently on local hardware.',
  };

  final entries = <GlossaryEntry>[];
  final seen = <String>{};
  for (final e in knownDefs.entries) {
    if (RegExp('\\b${RegExp.escape(e.key)}\\b', caseSensitive: false)
            .hasMatch(fullTextClean) &&
        !seen.contains(e.key.toLowerCase())) {
      seen.add(e.key.toLowerCase());
      entries.add(GlossaryEntry(term: e.key, definition: e.value, context: domain));
    }
  }
  for (final te in topics) {
    final tClean = te.topic.trim();
    if (!seen.contains(tClean.toLowerCase())) {
      seen.add(tClean.toLowerCase());
      final defn = te.simpleMeaning.replaceFirst('In simple words, ', '').trim();
      entries.add(
        GlossaryEntry(
          term: tClean,
          definition: _safeSub(defn, 220),
          context: 'Section @ ${te.timestampRange}',
        ),
      );
    }
  }
  return entries.take(12).toList();
}

MeetingAnalysisResult runOffline5StagePipeline(
  List<TranscriptSegment> segments, {
  bool videoMode = false,
  String titleHint = '',
  DocGenOptions? docOptions,
  void Function(String)? onStageProgress,
}) {
  final options = (docOptions ?? const DocGenOptions()).withPresetDefaults();

  void report(String msg) {
    if (onStageProgress != null) {
      try {
        onStageProgress(msg);
      } catch (_) {}
    }
  }

  report('Analyzing meeting notes...');
  final nonEmpty = segments.where((s) => s.text.trim().isNotEmpty).toList();
  if (nonEmpty.isEmpty) {
    final cleanHint = titleHint.trim().isNotEmpty
        ? smartTitleCase(titleHint)
        : 'Empty Audio Session';
    return MeetingAnalysisResult(
      meetingTitle: cleanHint,
      folderSlug: sanitizeSlug(cleanHint),
      executiveSummary: 'No speech was detected during this session.',
      topicsDiscussed: const ['No speech detected'],
      decisionsMade: const ['None recorded'],
      importantPoints: const ['No transcript text captured.'],
      actionItems: const ['No explicit action items identified.'],
      risksAndBlockers: const [],
      engineUsed: 'Offline ML (5-Stage Educational Pipeline)',
      docStyle: options.style,
      explanationDepth: options.depth,
    );
  }

  final rawFullLower = nonEmpty.map((s) => s.text.toLowerCase()).join(' ');
  final domain = detectDomain(rawFullLower);

  report('Cleaning transcript...');
  var cleanedSents = <CleanedSentence>[];
  final repairSet = <String>{};
  final uncertainSet = <String>{};
  var prevCleanedLow = '';
  var idx = 0;
  for (final seg in nonEmpty) {
    final repRes = repairSttText(seg.text, rawFullLower);
    repairSet.addAll(repRes.repairs);
    uncertainSet.addAll(repRes.uncertain);
    for (final part in repRes.repaired.split(
      RegExp(
        r'(?<=[.!?])\s+|;\s+|,\s+(?:and|while|but)\s+(?=(?:(?:Dr\.?|Prof\.?|Mr\.?|Ms\.?|Nurse)\s+)?(?:[A-Z][a-zA-Z]+|Person\s+\d+|I|We|They)\s+(?:will|shall|needs?\s+to|has\s+to|have\s+to|must|should|agreed\s+to|decided\s+to)\b)',
      ),
    )) {
      final cleaned = cleanSentenceText(part);
      if (cleaned.length < 12) continue;
      final low = cleaned.toLowerCase();
      if (low == prevCleanedLow) continue;
      prevCleanedLow = low;
      final toks = tokenize(cleaned);
      if (toks.length < 2) continue;
      cleanedSents.add(
        CleanedSentence(
          index: idx++,
          raw: part.trim(),
          cleaned: cleaned,
          speaker: videoMode
              ? ''
              : (seg.speakerLabel.isEmpty ? 'Person 1' : seg.speakerLabel),
          clockStr: seg.clockLabel,
          tokens: toks,
          isMeta: _metaChatterRegex.hasMatch(cleaned),
          isQuestion: _qaRegex.hasMatch(part.trim()),
        ),
      );
    }
  }

  if (cleanedSents.isEmpty) {
    final raw0 = nonEmpty.first.text;
    final clean0 = cleanSentenceText(raw0);
    final toks0 = tokenize(raw0);
    cleanedSents = [
      CleanedSentence(
        index: 0,
        raw: raw0,
        cleaned: clean0.isEmpty ? raw0 : clean0,
        speaker: videoMode
            ? ''
            : (nonEmpty.first.speakerLabel.isEmpty
                ? 'Person 1'
                : nonEmpty.first.speakerLabel),
        clockStr: nonEmpty.first.clockLabel,
        tokens: toks0.isEmpty ? const ['overview'] : toks0,
        isMeta: false,
        isQuestion: false,
      ),
    ];
  }

  report('Identifying topics...');
  final clusters = _clusterSentencesIntoTopics(cleanedSents, maxTopics: 8);
  final topicTitles = clusters.map((c) => c.title).toList();
  final title = titleHint.trim().isNotEmpty
      ? _safeSub(titleHint.trim(), 80)
      : (topicTitles.isNotEmpty
          ? _safeSub('${topicTitles.first} & Core Concepts', 80)
          : 'Educational Study Guide');

  final cleanedFullText = cleanedSents.map((s) => s.cleaned).join(' ');
  final codeRelevant = _codeCueRegex.hasMatch(cleanedFullText.toLowerCase());

  report('Generating explanations...');
  final topicExplanations = clusters
      .map(
        (c) => _synthesizeTopicExplanation(
          c,
          domain: domain,
          fullTextLow: cleanedFullText.toLowerCase(),
          depth: options.depth,
          options: options,
        ),
      )
      .toList();

  final sub = cleanedSents.where((s) => !s.isMeta).toList();
  final active = sub.isNotEmpty ? sub : cleanedSents;
  final decisions = <String>[];
  final risks = <String>[];
  final rules = <String>[];
  final highlights = <String>[];
  final qaItems = <QAItem>[];

  for (var i = 0; i < active.length; i++) {
    final s = active[i];
    if (_decisionRegex.hasMatch(s.raw)) {
      final d = s.cleaned
          .replaceFirst(
            RegExp(
              r'^(?:We|Participants|The team)\s+(?:decided|agreed|approved|confirmed|finalized|resolved|aligned on)\s+(?:to\s+|that\s+)?',
              caseSensitive: false,
            ),
            '',
          )
          .trim();
      final body = d.isNotEmpty ? '${d[0].toUpperCase()}${d.substring(1)}' : s.cleaned;
      decisions.add(_stripTrailingPeriod(body));
    }
    if (_riskRegex.hasMatch(s.raw)) {
      risks.add(_stripTrailingPeriod(s.cleaned));
    }
    if (_ruleRegex.hasMatch(s.raw) && s.tokens.length >= 4) {
      rules.add(_stripTrailingPeriod(s.cleaned));
    }
    if (s.isQuestion && i + 1 < active.length) {
      qaItems.add(
        QAItem(
          question: s.cleaned,
          answer: active[i + 1].cleaned,
          topic: topicTitles.isNotEmpty ? topicTitles.first : '',
        ),
      );
    } else if (s.tokens.length >= 5 &&
        !isDemoNarration(s.raw) &&
        !_isAdminOrCommitmentOnly(s)) {
      highlights.add(_stripTrailingPeriod(_stripIntroScaffolding(s.cleaned)));
    }
  }

  final dedupDec = dedupeList(decisions).take(8).toList();
  final dedupRisk = dedupeList(risks).take(6).toList();
  final dedupRules = dedupeList(rules).take(8).toList();
  final dedupHl = dedupeList(highlights).take(8).toList();
  final extractedActions = extractGenuineActions(active, videoMode: videoMode);

  final speakers = active
      .map((s) => s.speaker)
      .where((sp) => sp.isNotEmpty && sp != 'Uncertain')
      .toSet()
      .toList()
    ..sort();
  final spkNote = (!videoMode && speakers.length > 1)
      ? ' among ${speakers.take(5).join(", ")}'
      : '';
  final topicListStr = topicTitles.take(6).join(', ');
  final p1 = videoMode
      ? 'These visual learning notes cover $topicListStr within $domain, synthesized across ${active.length} key concepts.'
      : 'This session focused on $topicListStr$spkNote within $domain, distilled across ${active.length} substantive points.';
  const p2 =
      'Each identified concept is explained from first principles in plain English, separating session observations from independent instructional explanations, visual diagrams, and practical examples.';
  final p3Bits = <String>[];
  if (dedupDec.isNotEmpty) {
    p3Bits.add('Key principles and decisions include: ${dedupDec.take(4).join("; ")}.');
  }
  if (extractedActions.entries.isNotEmpty) {
    final n = extractedActions.entries.length;
    p3Bits.add('$n concrete follow-up action${n == 1 ? '' : 's'} identified.');
  } else if (!videoMode) {
    p3Bits.add('No explicit follow-up commitments were assigned during this instructional session.');
  }
  final execSummary = [
    p1,
    p2,
    if (p3Bits.isNotEmpty) p3Bits.join(' '),
  ].join('\n\n');

  final classOverview =
      'A standalone plain-English visual guide to $topicListStr ($domain). '
      'Written at the ${options.depth.label} level with clear mental models, step-by-step mechanisms, diagrams, and concrete worked examples.';

  final bestPracticesSummary = dedupeList(
    [for (final te in topicExplanations) ...te.bestPractices],
  ).take(8).toList();
  final learningOutcomes = topicExplanations
      .take(6)
      .map((te) => 'Explain how ${te.topic} works and when to apply it safely.')
      .toList();
  final practiceExercises = options.includeExercises
      ? topicExplanations
          .take(5)
          .map(
            (te) =>
                "Walk through a custom input for '${te.topic}' and predict the expected result before running it.",
          )
          .toList()
      : <String>[];
  final glossary = options.includeGlossary
      ? _buildGlossary(topicExplanations, cleanedFullText, domain)
      : <GlossaryEntry>[];

  final analysis = MeetingAnalysisResult(
    meetingTitle: title,
    folderSlug: sanitizeSlug(title),
    executiveSummary: execSummary,
    topicsDiscussed: topicTitles,
    decisionsMade: dedupDec.isNotEmpty
        ? dedupDec
        : [
            videoMode
                ? 'Key ideas and explanations are summarized above.'
                : 'No explicit decisions were finalized during the discussion.',
          ],
    importantPoints: dedupHl.isNotEmpty
        ? dedupHl
        : const ['Key takeaways are organized in each concept guide above.'],
    actionItems: extractedActions.legacyStrings,
    risksAndBlockers: dedupRisk,
    engineUsed: 'Offline ML (5-Stage Educational Pipeline)',
    classOverview: classOverview,
    topicExplanations: topicExplanations,
    domain: domain,
    meetingPurpose: 'Build practical clarity on $topicListStr',
    targetAudience: options.depth == ExplanationDepth.beginner
        ? 'Beginners and Intermediate Practitioners'
        : 'Engineers and Domain Practitioners',
    actionItemEntries: extractedActions.entries,
    businessRules: dedupRules,
    qaItems: qaItems.take(6).toList(),
    bestPracticesSummary: bestPracticesSummary,
    learningOutcomes: learningOutcomes,
    practiceExercises: practiceExercises,
    glossary: glossary,
    sttRepairs: options.includeSourceRefs ? repairSet.take(15).toList() : const [],
    uncertainInterpretations:
        options.includeSourceRefs ? uncertainSet.take(10).toList() : const [],
    codeRelevant: codeRelevant,
    docStyle: options.style,
    explanationDepth: options.depth,
  );

  report('Validating content...');
  return validateAndRepairAnalysis(analysis, options);
}
