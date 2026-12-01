import 'dart:math';

import '../models/meeting_models.dart';

/// Pure-Dart offline ML/NLP engine using TF-IDF, TextRank sentence graph
/// scoring, bigram topic extraction, and action/decision/risk classifiers.
/// Zero external API keys or downloads required.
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

  static final RegExp _actionRegex = RegExp(
    r"\b(will|need to|needs to|have to|has to|must|should|action item|todo|to-do|follow up|follow-up|schedule|send|share|prepare|review|update|fix|deploy|create|check|finalize|assign|assigned to|deadline|due|by monday|by tuesday|by wednesday|by thursday|by friday|by tomorrow|next week|end of day|eod)\b",
    caseSensitive: false,
  );

  static final RegExp _decisionRegex = RegExp(
    r"\b(decided|agreed|approved|confirmed|finalized|resolved|settled on|agreed to|we'll go with|going with|chosen|selected|signed off|greenlit)\b",
    caseSensitive: false,
  );

  static final RegExp _riskRegex = RegExp(
    r"\b(risk|blocker|blocked|issue|problem|concern|delay|delayed|warning|critical|urgent|bottleneck|failing|failed|broken|dependency|budget|outage|security)\b",
    caseSensitive: false,
  );

  static final RegExp _highlightRegex = RegExp(
    r"\b(important|key|priority|critical|crucial|highlight|remember|note that|takeaway|main point|essentially|most importantly|goal|milestone)\b",
    caseSensitive: false,
  );

  MeetingAnalysisResult analyze(List<TranscriptSegment> segments) {
    final combinedText = segments
        .map((s) => s.text.trim())
        .where((t) => t.isNotEmpty)
        .join(' ');

    if (combinedText.isEmpty) {
      return MeetingAnalysisResult(
        meetingTitle: 'Empty Audio Session',
        folderSlug: 'Empty_Audio_Session',
        executiveSummary: 'No speech was detected during this session.',
        topicsDiscussed: const ['No speech detected'],
        decisionsMade: const ['None recorded'],
        importantPoints: const ['No transcript text captured.'],
        actionItems: const ['No action items detected.'],
        risksAndBlockers: const [],
        engineUsed: 'Offline ML (TF-IDF + TextRank)',
      );
    }

    final sentences = _splitSentences(combinedText);
    final tokenized = sentences.map(_tokenize).toList();

    // 1. TF-IDF & Topic Extraction
    final topicKeywords = _extractTopTopics(tokenized, count: 6);
    final title = _generateTitle(topicKeywords, sentences);
    final slug = sanitizeSlug(title);

    // 2. TextRank Sentence Centrality
    final ranks = _computeTextRank(tokenized);
    final rankedIndices = List<int>.generate(sentences.length, (i) => i)
      ..sort((a, b) => ranks[b].compareTo(ranks[a]));

    // Select up to 5 top sentences in chronological order for executive summary
    final summaryCount = min(5, max(1, (sentences.length * 0.3).ceil()));
    final chosenSummaryIndices = rankedIndices.take(summaryCount).toList()..sort();
    final executiveSummary =
        chosenSummaryIndices.map((i) => sentences[i]).join(' ');

    // 3. Extract Decisions, Action Items, Risks, and Important Points
    final decisions = <String>[];
    final actions = <String>[];
    final risks = <String>[];
    final highlights = <String>[];

    for (var i = 0; i < sentences.length; i++) {
      final s = sentences[i];
      if (_decisionRegex.hasMatch(s)) {
        decisions.add(s);
      }
      if (_actionRegex.hasMatch(s) && s.split(' ').length >= 4) {
        actions.add(s);
      }
      if (_riskRegex.hasMatch(s)) {
        risks.add(s);
      }
      if (_highlightRegex.hasMatch(s)) {
        highlights.add(s);
      }
    }

    // Pad important points with highest-TextRank sentences not already included
    for (final idx in rankedIndices) {
      if (highlights.length >= 6) break;
      final s = sentences[idx];
      if (!highlights.contains(s)) {
        highlights.add(s);
      }
    }

    return MeetingAnalysisResult(
      meetingTitle: title,
      folderSlug: slug,
      executiveSummary: executiveSummary,
      topicsDiscussed: topicKeywords.isNotEmpty
          ? topicKeywords.map(_titleCase).toList()
          : ['General Discussion'],
      decisionsMade: decisions.isEmpty
          ? ['No explicit decisions detected in transcript.']
          : _dedupeKeepOrder(decisions).take(8).toList(),
      importantPoints: highlights.isEmpty
          ? ['No highlighted takeaways extracted.']
          : _dedupeKeepOrder(highlights).take(8).toList(),
      actionItems: actions.isEmpty
          ? ['Review full notes and assign follow-up tasks if needed.']
          : _dedupeKeepOrder(actions).take(12).toList(),
      risksAndBlockers: _dedupeKeepOrder(risks).take(6).toList(),
      engineUsed: 'Offline ML (TF-IDF + TextRank)',
    );
  }

  List<String> _splitSentences(String text) {
    final cleaned = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) return [];

    // Split on sentence boundaries while keeping meaningful chunks
    final raw = cleaned.split(RegExp(r'(?<=[.!?])\s+'));
    final result = <String>[];
    for (final part in raw) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.length > 240 && !trimmed.contains('.')) {
        // Long unpunctuated ASR block: split into ~25-word clauses
        final words = trimmed.split(' ');
        for (var i = 0; i < words.length; i += 24) {
          final chunk = words.sublist(i, min(i + 24, words.length)).join(' ');
          if (chunk.trim().isNotEmpty) result.add(chunk.trim());
        }
      } else {
        result.add(trimmed);
      }
    }
    return result;
  }

  List<String> _tokenize(String sentence) {
    return sentence
        .toLowerCase()
        .replaceAll(RegExp(r"[^a-z0-9'\s-]"), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 3 && !_stopWords.contains(w))
        .toList();
  }

  List<String> _extractTopTopics(List<List<String>> docs, {int count = 5}) {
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

    final vectors = docs.map((tokens) {
      final map = <String, double>{};
      for (final t in tokens) {
        map[t] = (map[t] ?? 0) + 1.0;
      }
      return map;
    }).toList();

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

    // Slight boost for sentences containing decisions, highlights, or tasks
    for (var i = 0; i < n; i++) {
      final joined = docs[i].join(' ');
      if (joined.length >= 4) {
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

  String _generateTitle(List<String> topics, List<String> sentences) {
    if (topics.isNotEmpty) {
      final top = topics.take(3).map(_titleCase).toList();
      return '${top.join(" - ")} Meeting';
    }
    if (sentences.isNotEmpty) {
      final words = sentences.first.split(RegExp(r'\s+')).take(5).join(' ');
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

  List<String> _dedupeKeepOrder(List<String> items) {
    final seen = <String>{};
    final out = <String>[];
    for (final item in items) {
      final key = item.toLowerCase();
      if (seen.add(key)) out.add(item);
    }
    return out;
  }
}
