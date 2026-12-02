import 'dart:math';

import '../models/meeting_models.dart';

class _IndexedSentence {
  _IndexedSentence({
    required this.index,
    required this.raw,
    required this.cleaned,
    required this.speaker,
    required this.tokens,
  });

  final int index;
  final String raw;
  final String cleaned;
  final String speaker;
  final List<String> tokens;
}

/// Pure-Dart offline ML/NLP engine that analyzes the entire meeting using
/// TF-IDF, TextRank, Maximal Marginal Relevance (MMR) across meeting sections,
/// filler-word stripping, and spoken-to-structured synthesis.
class NlpSummarizerService {
  static const Set<String> _stopWords = {
    'a', 'about', 'above', 'after', 'again', 'against', 'all', 'also', 'am',
    'an', 'and', 'any', 'are', 'as', 'at', 'be', 'because', 'been', 'before',
    'being', 'below', 'between', 'both', 'but', 'by', 'can', 'could', 'did',
    'do', 'does', 'doing', 'down', 'during', 'each', 'else', 'even', 'every',
    'few', 'for', 'from', 'further', 'get', 'got', 'had', 'has', 'have',
    'having', 'he', 'her', 'here', 'hers', 'herself', 'him', 'himself', 'his',
    'how', 'i', 'if', 'in', 'into', 'is', 'it', 'its', 'itself', 'just',
    'know', 'like', 'll', 'may', 'me', 'might', 'more', 'most', 'must', 'my',
    'myself', 'need', 'no', 'nor', 'not', 'now', 'of', 'off', 'okay', 'on',
    'once', 'one', 'only', 'or', 'other', 'our', 'ours', 'ourselves', 'out',
    'over', 'own', 'really', 'right', 're', 's', 'same', 'say', 'see', 'she',
    'should', 'so', 'some', 'such', 't', 'than', 'that', 'the', 'their',
    'theirs', 'them', 'themselves', 'then', 'there', 'these', 'they', 'thing',
    'things', 'think', 'this', 'those', 'through', 'to', 'too', 'uh', 'um',
    'under', 'until', 'up', 'us', 've', 'very', 'want', 'was', 'we', 'well',
    'were', 'what', 'when', 'where', 'which', 'while', 'who', 'whom', 'why',
    'will', 'with', 'would', 'yeah', 'yes', 'you', 'your', 'yours',
    'yourself', 'going', 'gonna', 'let', 'make', 'sure', 'actually', 'basically',
  };

  static final RegExp _fillerPrefixRegex = RegExp(
    r'^(?:(?:um+|uh+|er+|ah+|oh+|okay|ok|alright|so|well|yeah|yes|right|hey|hi|hello|basically|actually|honestly|literally|anyway|anyways|you know|i mean|kind of|sort of|let us see|let me see)\b[\s,.:;-]*)+',
    caseSensitive: false,
  );

  static final RegExp _inlineFillerRegex = RegExp(
    r'\b(?:um+|uh+|er+|ah+|you know|i mean|sort of|kind of|basically|actually)\b[\s,]*',
    caseSensitive: false,
  );

  static final RegExp _actionRegex = RegExp(
    r"\b(will|need to|needs to|have to|has to|must|should|action item|todo|to-do|follow up|follow-up|schedule|send|share|prepare|review|update|fix|deploy|create|check|finalize|assign|assigned to|deadline|due|by monday|by tuesday|by wednesday|by thursday|by friday|by tomorrow|next week|end of day|eod|remember to|make sure to|don't forget to|responsible for)\b",
    caseSensitive: false,
  );

  static final RegExp _decisionRegex = RegExp(
    r"\b(decided|agreed|approved|confirmed|finalized|resolved|settled on|agreed to|we'll go with|going with|chosen|selected|signed off|greenlit|concluded|aligned on)\b",
    caseSensitive: false,
  );

  static final RegExp _riskRegex = RegExp(
    r"\b(risk|blocker|blocked|issue|problem|concern|delay|delayed|warning|critical|urgent|bottleneck|failing|failed|broken|dependency|budget|outage|security|challenge|obstacle)\b",
    caseSensitive: false,
  );

  static final RegExp _highlightRegex = RegExp(
    r"\b(important|key|priority|critical|crucial|highlight|remember|note that|takeaway|main point|essentially|most importantly|goal|milestone|target|outcome|result)\b",
    caseSensitive: false,
  );

  static final RegExp _deadlineRegex = RegExp(
    r'\b(?:by|before|until|on|due)\s+(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|today|next week|end of day|eod|end of week|eow|next month|\d{1,2}[/-]\d{1,2})\b',
    caseSensitive: false,
  );

  MeetingAnalysisResult analyze(List<TranscriptSegment> segments) {
    final sentences = _extractIndexedSentences(segments);

    if (sentences.isEmpty) {
      return MeetingAnalysisResult(
        meetingTitle: 'Empty Audio Session',
        folderSlug: 'Empty_Audio_Session',
        executiveSummary: 'No speech was detected during this session.',
        topicsDiscussed: const ['No speech detected'],
        decisionsMade: const ['None recorded'],
        importantPoints: const ['No transcript text captured.'],
        actionItems: const ['No action items detected.'],
        risksAndBlockers: const [],
        engineUsed: 'Offline ML (TF-IDF + TextRank + MMR)',
      );
    }

    final tokenized = sentences.map((s) => s.tokens).toList();
    final topicKeywords = _extractTopTopics(tokenized, count: 6);
    final title = _generateTitle(topicKeywords, sentences);
    final slug = sanitizeSlug(title);

    // Compute TextRank centrality across ALL sentences of the meeting
    final ranks = _computeTextRank(tokenized);

    // Ensure full-meeting coverage by picking diverse high-centrality points
    // via Maximal Marginal Relevance (MMR) across early, middle, and late phases
    final selectedMmr = _selectDiverseSentences(
      sentences,
      ranks,
      maxCount: min(9, max(3, (sentences.length * 0.35).ceil())),
    );

    final decisions = <String>[];
    final actions = <String>[];
    final risks = <String>[];
    final highlights = <String>[];

    for (final s in sentences) {
      if (_decisionRegex.hasMatch(s.raw)) {
        decisions.add(_rewriteAsDecision(s));
      }
      if (_actionRegex.hasMatch(s.raw) && s.tokens.length >= 2) {
        actions.add(_rewriteAsActionItem(s));
      }
      if (_riskRegex.hasMatch(s.raw)) {
        risks.add(_rewriteAsTakeaway(s));
      }
      if (_highlightRegex.hasMatch(s.raw)) {
        highlights.add(_rewriteAsTakeaway(s));
      }
    }

    // Supplement important points with diverse MMR-selected points across the whole meeting
    for (final s in selectedMmr) {
      if (highlights.length >= 8) break;
      final formatted = _rewriteAsTakeaway(s);
      if (!_isNearDuplicate(formatted, highlights) &&
          !_isNearDuplicate(formatted, actions)) {
        highlights.add(formatted);
      }
    }

    final dedupedDecisions = _dedupeNearDuplicates(decisions).take(8).toList();
    final dedupedActions = _dedupeNearDuplicates(actions).take(12).toList();
    final dedupedRisks = _dedupeNearDuplicates(risks).take(6).toList();
    final dedupedHighlights =
        _dedupeNearDuplicates(highlights).take(8).toList();

    final executiveSummary = _synthesizeNarrativeSummary(
      sentences: sentences,
      selectedMmr: selectedMmr,
      topics: topicKeywords,
      decisions: dedupedDecisions,
      actions: dedupedActions,
      risks: dedupedRisks,
    );

    return MeetingAnalysisResult(
      meetingTitle: title,
      folderSlug: slug,
      executiveSummary: executiveSummary,
      topicsDiscussed: topicKeywords.isNotEmpty
          ? topicKeywords.map(_titleCase).toList()
          : ['General Discussion'],
      decisionsMade: dedupedDecisions.isEmpty
          ? ['No explicit decisions were finalized during the discussion.']
          : dedupedDecisions,
      importantPoints: dedupedHighlights.isEmpty
          ? ['No major takeaways were identified.']
          : dedupedHighlights,
      actionItems: dedupedActions.isEmpty
          ? ['Review meeting notes to confirm whether any follow-up tasks are required.']
          : dedupedActions,
      risksAndBlockers: dedupedRisks,
      engineUsed: 'Offline ML (TF-IDF + TextRank + MMR)',
    );
  }

  List<_IndexedSentence> _extractIndexedSentences(
    List<TranscriptSegment> segments,
  ) {
    final result = <_IndexedSentence>[];
    var idx = 0;

    for (final seg in segments) {
      final text = seg.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isEmpty) continue;

      final parts = _splitTextIntoClauses(text);
      for (final rawPart in parts) {
        final cleaned = _cleanSpokenText(rawPart);
        if (cleaned.length < 12) continue;
        final tokens = _tokenize(cleaned);
        if (tokens.length < 2) continue;

        result.add(
          _IndexedSentence(
            index: idx++,
            raw: rawPart,
            cleaned: cleaned,
            speaker: seg.speakerLabel,
            tokens: tokens,
          ),
        );
      }
    }
    return result;
  }

  List<String> _splitTextIntoClauses(String text) {
    final raw = text.split(RegExp(r'(?<=[.!?])\s+'));
    final out = <String>[];
    for (final part in raw) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.length > 220 && !trimmed.contains('.')) {
        final words = trimmed.split(' ');
        for (var i = 0; i < words.length; i += 22) {
          final chunk = words.sublist(i, min(i + 22, words.length)).join(' ');
          if (chunk.trim().isNotEmpty) out.add(chunk.trim());
        }
      } else {
        out.add(trimmed);
      }
    }
    return out;
  }

  String _cleanSpokenText(String input) {
    var s = input.trim();
    s = s.replaceAll(_fillerPrefixRegex, '');
    s = s.replaceAll(_inlineFillerRegex, '');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.isEmpty) return '';
    s = s[0].toUpperCase() + s.substring(1);
    if (!RegExp(r'[.!?]$').hasMatch(s)) {
      s = '$s.';
    }
    return s;
  }

  String _synthesizeNarrativeSummary({
    required List<_IndexedSentence> sentences,
    required List<_IndexedSentence> selectedMmr,
    required List<String> topics,
    required List<String> decisions,
    required List<String> actions,
    required List<String> risks,
  }) {
    final buf = StringBuffer();
    final topicLabels = topics.take(4).map(_titleCase).toList();
    if (topicLabels.isNotEmpty) {
      buf.write(
        'This meeting covered ${topicLabels.join(", ")} across ${sentences.length} discussion points. ',
      );
    } else {
      buf.write(
        'This meeting covered ${sentences.length} discussion points across the session. ',
      );
    }

    // Divide meeting into 3 phases (opening, middle, closing) so summary covers the ENTIRE meeting
    final n = sentences.length;
    final third = max(1, (n / 3).ceil());
    final early = selectedMmr.where((s) => s.index < third).take(2).toList();
    final mid = selectedMmr
        .where((s) => s.index >= third && s.index < third * 2)
        .take(2)
        .toList();
    final late =
        selectedMmr.where((s) => s.index >= third * 2).take(2).toList();

    final phasePoints = <_IndexedSentence>[...early, ...mid, ...late];
    if (phasePoints.isEmpty) {
      phasePoints.addAll(selectedMmr.take(4));
    }

    if (phasePoints.isNotEmpty) {
      final bodies = phasePoints
          .map((s) => _toThirdPersonPhrase(s.cleaned))
          .where((p) => p.isNotEmpty)
          .toList();
      if (bodies.isNotEmpty) {
        buf.write('Key discussion points included the following: ');
        buf.write(bodies.join(' '));
        buf.write(' ');
      }
    }

    if (decisions.isNotEmpty) {
      buf.write(
        'The group aligned on ${decisions.length} ${decisions.length == 1 ? "decision" : "decisions"}',
      );
      if (actions.isNotEmpty) {
        buf.write(
          ' and identified ${actions.length} follow-up ${actions.length == 1 ? "task" : "tasks"}',
        );
      }
      buf.write('. ');
    } else if (actions.isNotEmpty) {
      buf.write(
        'The session concluded with ${actions.length} action ${actions.length == 1 ? "item" : "items"} for follow-up. ',
      );
    }

    if (risks.isNotEmpty) {
      buf.write(
        'Notable concerns or blockers raised: ${risks.first}',
      );
    }

    return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  String _toThirdPersonPhrase(String cleaned) {
    var s = cleaned.trim();
    s = s.replaceFirst(
      RegExp(r'^(?:Today we are|We are|We were)\s+', caseSensitive: false),
      'Participants discussed ',
    );
    s = s.replaceFirst(
      RegExp(r'^I think\s+', caseSensitive: false),
      'It was noted that ',
    );
    s = s.replaceFirst(
      RegExp(r'^(?:Important takeaway|Key point|Note that)\s*:\s*', caseSensitive: false),
      'A central point raised was that ',
    );
    if (s.isNotEmpty) {
      s = s[0].toUpperCase() + s.substring(1);
    }
    return s;
  }

  String _rewriteAsDecision(_IndexedSentence s) {
    var text = s.cleaned;
    text = text.replaceFirst(
      RegExp(r'^We (decided|agreed|approved|confirmed|finalized)\s+', caseSensitive: false),
      r'Team ',
    );
    // Cleanly capitalize and normalize
    text = text.replaceFirst(
      RegExp(r'^Team\s+', caseSensitive: false),
      'Agreed: ',
    );
    text = text.replaceFirst(
      RegExp(r'^(?:We decided|We agreed|We approved|We confirmed|We finalized)\s+(?:to\s+)?', caseSensitive: false),
      'Decision: ',
    );
    return text[0].toUpperCase() + text.substring(1);
  }

  String _rewriteAsActionItem(_IndexedSentence s) {
    var text = s.cleaned;
    String? owner;
    if (RegExp(r'^(?:I|I will|I need to|I have to|I should)\b', caseSensitive: false)
        .hasMatch(text)) {
      owner = s.speaker == 'You (Mic)' ? 'You' : s.speaker;
    }

    final deadlineMatch = _deadlineRegex.firstMatch(text);
    final deadline = deadlineMatch?.group(0);

    text = text
        .replaceFirst(
          RegExp(
            r'^(?:Action item|Todo|To-do)\s*:\s*',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(
          RegExp(
            r'^(?:I|We|You|They)\s+(?:will|need to|have to|must|should)\s+',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(
          RegExp(
            r"^(?:Let's|Let us|Make sure to|Remember to|Don't forget to)\s+",
            caseSensitive: false,
          ),
          '',
        )
        .trim();

    if (text.isEmpty) text = s.cleaned;
    text = text[0].toUpperCase() + text.substring(1);
    if (text.endsWith('.')) {
      text = text.substring(0, text.length - 1);
    }

    final meta = <String>[];
    if (owner != null) meta.add('Owner: $owner');
    if (deadline != null && !text.toLowerCase().contains(deadline.toLowerCase())) {
      meta.add(deadline);
    }
    return meta.isEmpty ? text : '$text (${meta.join(", ")})';
  }

  String _rewriteAsTakeaway(_IndexedSentence s) {
    var text = s.cleaned;
    text = text.replaceFirst(
      RegExp(
        r'^(?:Important takeaway|Key takeaway|Main point|Highlight)\s*:\s*',
        caseSensitive: false,
      ),
      '',
    );
    text = _toThirdPersonPhrase(text);
    if (text.endsWith('.')) {
      text = text.substring(0, text.length - 1);
    }
    return text;
  }

  List<_IndexedSentence> _selectDiverseSentences(
    List<_IndexedSentence> sentences,
    List<double> ranks, {
    required int maxCount,
  }) {
    if (sentences.isEmpty) return const [];
    final maxRank = ranks.reduce(max);
    final normRanks = ranks
        .map((r) => maxRank > 0 ? r / maxRank : 0.0)
        .toList();

    final selected = <_IndexedSentence>[];
    final remaining = List<int>.generate(sentences.length, (i) => i);

    while (selected.length < maxCount && remaining.isNotEmpty) {
      int bestIdx = remaining.first;
      double bestScore = -1e9;

      for (final candIdx in remaining) {
        final candVec = _toTfMap(sentences[candIdx].tokens);
        double maxSim = 0.0;
        for (final chosen in selected) {
          final sim = _cosineSimilarity(candVec, _toTfMap(chosen.tokens));
          if (sim > maxSim) maxSim = sim;
        }
        // MMR: balance centrality with diversity across the meeting
        final mmr = 0.68 * normRanks[candIdx] - 0.32 * maxSim;
        if (mmr > bestScore) {
          bestScore = mmr;
          bestIdx = candIdx;
        }
      }
      selected.add(sentences[bestIdx]);
      remaining.remove(bestIdx);
    }

    selected.sort((a, b) => a.index.compareTo(b.index));
    return selected;
  }

  Map<String, double> _toTfMap(List<String> tokens) {
    final map = <String, double>{};
    for (final t in tokens) {
      map[t] = (map[t] ?? 0) + 1.0;
    }
    return map;
  }

  List<String> _tokenize(String sentence) {
    return sentence
        .toLowerCase()
        .replaceAll(RegExp(r"[^a-z0-9'\s-]"), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 3 && !_stopWords.contains(w))
        .toList();
  }

  List<String> _extractTopTopics(List<List<String>> docs, {int count = 6}) {
    final tf = <String, double>{};
    final df = <String, int>{};

    for (final tokens in docs) {
      final seen = <String>{};
      for (var i = 0; i < tokens.length; i++) {
        final w = tokens[i];
        tf[w] = (tf[w] ?? 0) + 1.0;
        if (seen.add(w)) df[w] = (df[w] ?? 0) + 1;

        if (i + 1 < tokens.length) {
          final bigram = '$w ${tokens[i + 1]}';
          tf[bigram] = (tf[bigram] ?? 0) + 1.4;
          if (seen.add(bigram)) df[bigram] = (df[bigram] ?? 0) + 1;
        }
      }
    }

    final n = max(1, docs.length);
    final scores = <String, double>{};
    for (final entry in tf.entries) {
      final idf = log((n + 1) / ((df[entry.key] ?? 1) + 0.5)) + 1.0;
      scores[entry.key] = entry.value * idf;
    }

    final sorted = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final picked = <String>[];
    for (final item in sorted) {
      if (picked.length >= count) break;
      final alreadyCovered = picked.any(
        (p) => p.contains(item.key) || item.key.contains(p),
      );
      if (!alreadyCovered) {
        picked.add(item.key);
      }
    }
    return picked;
  }

  List<double> _computeTextRank(List<List<String>> docs) {
    final n = docs.length;
    if (n == 0) return [];
    if (n == 1) return [1.0];

    final vectors = docs.map(_toTfMap).toList();
    final sim = List.generate(n, (_) => List<double>.filled(n, 0.0));
    final rowSums = List<double>.filled(n, 0.0);

    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        final s = _cosineSimilarity(vectors[i], vectors[j]);
        sim[i][j] = s;
        sim[j][i] = s;
        rowSums[i] += s;
        rowSums[j] += s;
      }
    }

    const damping = 0.85;
    var scores = List<double>.filled(n, 1.0 / n);
    for (var iter = 0; iter < 25; iter++) {
      final next = List<double>.filled(n, (1.0 - damping) / n);
      for (var i = 0; i < n; i++) {
        double sum = 0.0;
        for (var j = 0; j < n; j++) {
          if (i != j && rowSums[j] > 1e-9) {
            sum += (sim[j][i] / rowSums[j]) * scores[j];
          }
        }
        next[i] += damping * sum;
      }
      scores = next;
    }

    for (var i = 0; i < n; i++) {
      if (docs[i].length >= 4) {
        scores[i] *= (1.0 + min(0.25, docs[i].length * 0.015));
      }
    }
    return scores;
  }

  double _cosineSimilarity(Map<String, double> a, Map<String, double> b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    double dot = 0.0;
    double normA = 0.0;
    double normB = 0.0;
    for (final e in a.entries) {
      normA += e.value * e.value;
      final bv = b[e.key];
      if (bv != null) dot += e.value * bv;
    }
    for (final v in b.values) {
      normB += v * v;
    }
    if (normA == 0 || normB == 0) return 0.0;
    return dot / (sqrt(normA) * sqrt(normB));
  }

  String _generateTitle(
    List<String> topics,
    List<_IndexedSentence> sentences,
  ) {
    if (topics.isNotEmpty) {
      final top = topics.take(3).map(_titleCase).toList();
      return '${top.join(" & ")} Meeting';
    }
    if (sentences.isNotEmpty) {
      final words =
          sentences.first.cleaned.split(RegExp(r'\s+')).take(5).join(' ');
      return _titleCase(words);
    }
    return 'Meeting Notes';
  }

  static String sanitizeSlug(String title) {
    final cleaned = title
        .replaceAll(RegExp(r'[^a-zA-Z0-9\s_-]'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '_');
    if (cleaned.isEmpty) return 'Meeting_Notes';
    return cleaned.length > 52 ? cleaned.substring(0, 52) : cleaned;
  }

  static String _titleCase(String input) {
    return input
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
        .join(' ');
  }

  bool _isNearDuplicate(String candidate, List<String> existing) {
    final candTokens = _tokenize(candidate).toSet();
    if (candTokens.isEmpty) return false;
    for (final item in existing) {
      final itemTokens = _tokenize(item).toSet();
      if (itemTokens.isEmpty) continue;
      final overlap = candTokens.intersection(itemTokens).length;
      final ratio = overlap / min(candTokens.length, itemTokens.length);
      if (ratio >= 0.72) return true;
    }
    return false;
  }

  List<String> _dedupeNearDuplicates(List<String> items) {
    final out = <String>[];
    for (final item in items) {
      if (!_isNearDuplicate(item, out)) {
        out.add(item);
      }
    }
    return out;
  }
}
