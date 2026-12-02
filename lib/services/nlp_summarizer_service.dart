import 'dart:math';

import '../models/meeting_models.dart';

class _IndexedSentence {
  _IndexedSentence({
    required this.index,
    required this.raw,
    required this.cleaned,
    required this.speaker,
    required this.tokens,
    required this.isMetaChatter,
  });

  final int index;
  final String raw;
  final String cleaned;
  final String speaker;
  final List<String> tokens;
  final bool isMetaChatter;
}

/// Pure-Dart offline ML/NLP engine that analyzes the entire meeting using
/// TF-IDF, TextRank, Maximal Marginal Relevance (MMR) across meeting phases,
/// meta-chatter filtering, pronoun-context resolution, and third-person synthesis.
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
    'today', 'yesterday', 'tomorrow', 'everyone', 'thanks', 'thank',
  };

  static final RegExp _fillerPrefixRegex = RegExp(
    r'^(?:(?:um+|uh+|er+|ah+|oh+|okay|ok|alright|so|well|yeah|yes|right|also|hey|hi|hello|basically|actually|honestly|literally|anyway|anyways|got it|you know|i mean|kind of|sort of|let us see|let me see)\b[\s,.:;-]*)+',
    caseSensitive: false,
  );

  static final RegExp _inlineFillerRegex = RegExp(
    r'\b(?:um+|uh+|er+|ah+|you know|i mean|sort of|kind of|basically|actually)\b[\s,]*',
    caseSensitive: false,
  );

  static final RegExp _metaChatterRegex = RegExp(
    r"^(?:good morning|good afternoon|good evening|thanks for joining|let['’]s kick off|moving to the|next item:|quick check on|before we wrap up|let['’]s reconvene|huge win\.|exactly\.|got it\b)",
    caseSensitive: false,
  );

  static final RegExp _actionRegex = RegExp(
    r"\b(i will|i['’]ll|i need to|i have to|we need to|we have to|we must|action item|todo|to-do|follow up|follow-up|make sure to|don['’]t forget to|do not forget to|assigned to|deadline|by monday|by tuesday|by wednesday|by thursday|by friday|by tomorrow|before the weekend|next week|end of day|eod)\b",
    caseSensitive: false,
  );

  static final RegExp _decisionRegex = RegExp(
    r"\b(decided|agreed|approved|confirmed|finalized|resolved|settled on|we'll go with|going with|chosen|selected|signed off|greenlit|concluded|aligned on)\b",
    caseSensitive: false,
  );

  static final RegExp _riskRegex = RegExp(
    r"\b(risk|blocker|blocked|high-severity|severity|bottleneck|exhaustion|drain|outage|jumped from|flagged|failing|failed|broken|delay|delayed|vulnerability|plain sharedpreferences|critical)\b",
    caseSensitive: false,
  );

  static final RegExp _highlightRegex = RegExp(
    r"\b(important|key|priority|crucial|highlight|takeaway|main point|milestone|outcome|drops by|cut our|saved|milliseconds|percent|dollars)\b",
    caseSensitive: false,
  );

  static final RegExp _deadlineRegex = RegExp(
    r'\b(?:by|before|until|on|due)\s+(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|today|the weekend|next week|end of day|eod|end of week|eow|next month|\d{1,2}[/-]\d{1,2})(?:\s+(?:morning|afternoon|evening))?\b',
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

    final substantive = sentences.where((s) => !s.isMetaChatter).toList();
    final activeSentences = substantive.isNotEmpty ? substantive : sentences;

    final tokenized = activeSentences.map((s) => s.tokens).toList();
    final topicKeywords = _extractTopTopics(tokenized, count: 6);
    final title = _generateTitle(topicKeywords, activeSentences);
    final slug = sanitizeSlug(title);

    // Compute TextRank centrality across ALL substantive sentences
    final ranks = _computeTextRank(tokenized);

    // MMR diversity selection across the full timeline
    final selectedMmr = _selectDiverseSentences(
      activeSentences,
      ranks,
      maxCount: min(10, max(4, (activeSentences.length * 0.4).ceil())),
    );

    final decisions = <String>[];
    final actions = <String>[];
    final risks = <String>[];
    final highlights = <String>[];

    for (var i = 0; i < activeSentences.length; i++) {
      final s = activeSentences[i];
      final prev = i > 0 ? activeSentences[i - 1] : null;
      final contextual = _resolveLeadingPronoun(s.cleaned, prev?.cleaned);

      final isDecision = _decisionRegex.hasMatch(s.raw);
      final isAction =
          _actionRegex.hasMatch(s.raw) && s.tokens.length >= 3 && !isDecision;
      final isRisk = _riskRegex.hasMatch(s.raw);
      final isHighlight = _highlightRegex.hasMatch(s.raw);

      if (isDecision) {
        decisions.add(_rewriteAsDecision(s.cleaned));
      }
      if (isAction) {
        actions.add(_rewriteAsActionItem(s));
      }
      if (isRisk) {
        risks.add(_stripTrailingPeriod(contextual));
      }
      if (isHighlight && !isAction && !isDecision) {
        highlights.add(_rewriteAsTakeaway(contextual));
      }
    }

    // Supplement important points with top diverse MMR points across all phases
    for (final s in selectedMmr) {
      if (highlights.length >= 8) break;
      final isAction = _actionRegex.hasMatch(s.raw);
      final isDecision = _decisionRegex.hasMatch(s.raw);
      if (isAction || isDecision) continue;
      final formatted = _rewriteAsTakeaway(s.cleaned);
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
      sentences: activeSentences,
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

        final isMeta = _metaChatterRegex.hasMatch(cleaned) ||
            RegExp(
              r'^(?:moving to|next item|quick check|before we wrap|thanks for joining|good morning)',
              caseSensitive: false,
            ).hasMatch(cleaned);

        result.add(
          _IndexedSentence(
            index: idx++,
            raw: rawPart,
            cleaned: cleaned,
            speaker: seg.speakerLabel,
            tokens: tokens,
            isMetaChatter: isMeta,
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

  String _resolveLeadingPronoun(String current, String? previous) {
    if (previous == null || previous.isEmpty) return current;
    final match = RegExp(
      r"^(?:That is|That’s|That's|This is|It is)\s+(.+)$",
      caseSensitive: false,
    ).firstMatch(current.trim());
    if (match == null) return current;

    final prevCore = _stripTrailingPeriod(previous);
    final tail = _stripTrailingPeriod(match.group(1) ?? '');
    if (prevCore.length > 110) return current;
    return '$prevCore — $tail.';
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
        'This session focused on ${topicLabels.join(", ")} across ${sentences.length} substantive points. ',
      );
    } else {
      buf.write(
        'This session covered ${sentences.length} substantive discussion points. ',
      );
    }

    // Sample across 4 chronological quarters of the full meeting so no phase is skipped
    final total = max(1, sentences.length);
    final quarterSize = max(1, (total / 4).ceil());
    final phasePoints = <_IndexedSentence>[];
    for (var q = 0; q < 4; q++) {
      final lo = q * quarterSize;
      final hi = (q + 1) * quarterSize;
      final candidate = selectedMmr
          .where((s) =>
              s.index >= lo &&
              s.index < hi &&
              !_actionRegex.hasMatch(s.raw))
          .take(1)
          .toList();
      if (candidate.isNotEmpty) {
        phasePoints.add(candidate.first);
      }
    }

    if (phasePoints.isEmpty) {
      phasePoints.addAll(selectedMmr.take(4));
    }

    if (phasePoints.isNotEmpty) {
      final bodies = phasePoints
          .map((s) => _toThirdPersonPhrase(s.cleaned))
          .where((p) => p.isNotEmpty)
          .toList();
      if (bodies.isNotEmpty) {
        buf.write('Across the meeting, key developments included: ');
        buf.write(bodies.join(' '));
        buf.write(' ');
      }
    }

    if (decisions.isNotEmpty) {
      buf.write(
        'Participants aligned on ${decisions.length} ${decisions.length == 1 ? "decision" : "decisions"}',
      );
      if (actions.isNotEmpty) {
        buf.write(
          ' and assigned ${actions.length} follow-up ${actions.length == 1 ? "task" : "tasks"}',
        );
      }
      buf.write('. ');
    } else if (actions.isNotEmpty) {
      buf.write(
        'The team identified ${actions.length} follow-up ${actions.length == 1 ? "task" : "tasks"}. ',
      );
    }

    if (risks.isNotEmpty) {
      buf.write('Key risks highlighted: ${risks.first}.');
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
      RegExp(r"^(?:I will|I'll|I need to|I have to)\s+", caseSensitive: false),
      'A team member will ',
    );
    s = s.replaceFirst(
      RegExp(
        r'^(?:Important takeaway|Key point|Note that)\s*:\s*',
        caseSensitive: false,
      ),
      'A key finding was that ',
    );
    if (s.isNotEmpty) {
      s = s[0].toUpperCase() + s.substring(1);
    }
    return s;
  }

  String _rewriteAsDecision(String cleaned) {
    var text = cleaned.trim();
    text = text
        .replaceFirst(
          RegExp(
            r'^(?:Agreed|Decided)[,\s]+(?:that\s+)?(?:we\s+(?:must|will|should)\s+)?',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(
          RegExp(
            r'^We\s+(?:decided|agreed|approved|confirmed|finalized|resolved|aligned on)\s+(?:to\s+)?',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    if (text.isEmpty) text = cleaned;
    return text[0].toUpperCase() + text.substring(1);
  }

  String _rewriteAsActionItem(_IndexedSentence s) {
    var text = s.cleaned;
    String? owner;
    if (RegExp(r"^(?:I|I will|I'll|I need to|I have to|I should)\b",
            caseSensitive: false)
        .hasMatch(text)) {
      if (s.speaker == 'You (Mic)') {
        owner = 'You';
      } else if (s.speaker == 'Meeting Audio') {
        owner = 'Meeting Participant';
      }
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
            r"^(?:I['’]ll|We['’]ll)\s+",
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(
          RegExp(
            r"^(?:Let['’]s|Let us|Make sure to|Remember to|Don['’]t forget to|Do not forget to)\s+",
            caseSensitive: false,
          ),
          '',
        )
        .trim();

    if (text.isEmpty) text = s.cleaned;
    text = text[0].toUpperCase() + text.substring(1);
    text = _stripTrailingPeriod(text);

    final meta = <String>[];
    if (owner != null) meta.add('Owner: $owner');
    if (deadline != null &&
        !text.toLowerCase().contains(deadline.toLowerCase())) {
      meta.add(deadline);
    }
    return meta.isEmpty ? text : '$text (${meta.join(", ")})';
  }

  String _rewriteAsTakeaway(String cleaned) {
    var text = cleaned.trim();
    text = text.replaceFirst(
      RegExp(
        r'^(?:Important takeaway|Key takeaway|Main point|Highlight)\s*:\s*',
        caseSensitive: false,
      ),
      '',
    );
    text = _toThirdPersonPhrase(text);
    return _stripTrailingPeriod(text);
  }

  String _stripTrailingPeriod(String s) {
    final trimmed = s.trim();
    return trimmed.endsWith('.')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  List<_IndexedSentence> _selectDiverseSentences(
    List<_IndexedSentence> sentences,
    List<double> ranks, {
    required int maxCount,
  }) {
    if (sentences.isEmpty) return const [];
    final maxRank = ranks.reduce(max);
    final normRanks =
        ranks.map((r) => maxRank > 0 ? r / maxRank : 0.0).toList();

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
        final mmr = 0.65 * normRanks[candIdx] - 0.35 * maxSim;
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
          tf[bigram] = (tf[bigram] ?? 0) + 1.3;
          if (seen.add(bigram)) df[bigram] = (df[bigram] ?? 0) + 1;
        }
      }
    }

    final n = max(1, docs.length);
    final scores = <String, double>{};
    for (final entry in tf.entries) {
      final idf = log((n + 1) / ((df[entry.key] ?? 1) + 0.5)) + 1.0;
      // Reward terms appearing across multiple sentences
      final spreadBonus = 1.0 + min(0.5, (df[entry.key] ?? 1) * 0.1);
      scores[entry.key] = entry.value * idf * spreadBonus;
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

  static const Set<String> _upperAcronyms = {
    'api', 'qa', 'ai', 'ml', 'dl', 'ui', 'ux', 'sql', 'sdk', 'ci', 'cd', 'sla',
  };

  static String _titleCase(String input) {
    return input
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .map((w) {
          final lower = w.toLowerCase();
          if (_upperAcronyms.contains(lower)) return lower.toUpperCase();
          if (lower == 'oauth') return 'OAuth';
          return w[0].toUpperCase() + lower.substring(1);
        })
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
      if (ratio >= 0.68) return true;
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
