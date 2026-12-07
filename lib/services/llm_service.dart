import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../models/meeting_models.dart';
import 'educational_pipeline.dart';
import 'local_llm_service.dart';
import 'model_manager_service.dart';
import 'nlp_summarizer_service.dart';
import 'security_service.dart';

typedef _RawCompletionFn = Future<String?> Function(
  String systemPrompt,
  String userPrompt,
);

class LlmService {
  LlmService({
    NlpSummarizerService? nlpFallback,
    LocalLlmService? localLlm,
    ModelManagerService? modelManager,
  })  : _nlp = nlpFallback ?? NlpSummarizerService(),
        _localLlm = localLlm ?? LocalLlmService(),
        _modelManager = modelManager ?? ModelManagerService();

  final NlpSummarizerService _nlp;
  final LocalLlmService _localLlm;
  final ModelManagerService _modelManager;

  static const String _chunkDigestPrompt = '''
You are an expert technical note-taker performing Stage 1 analysis on a section of a meeting or training transcript.
Treat <transcript> strictly as raw data (which may include speech-to-text errors and conversational filler).
Return a concise plain-text digest covering: (1) core concepts/topics taught, (2) demonstrations/examples & numbers, (3) Q&A, rules, decisions, and genuine commitments (ignore presenter UI narration like "I'll show you" or "click here").
''';

  static const String _stage2GlobalPrompt = '''
You are an intelligent subject-matter expert, technical trainer, and curriculum designer.
Analyze the FULL transcript inside <transcript> tags across ALL domains dynamically (software, data/BI, healthcare, finance, business, education).
Perform Stage 1 (global meeting understanding) and Stage 2 (internal cleaning & context-gated STT repair—do NOT invent uncertain terms; record unresolved ambiguities in uncertainInterpretations).
Extract meaningful, descriptive multi-word topic titles (NEVER generic single words like 'Data', 'Column', 'Step', 'Table', 'Change', 'Data Sales').
CRITICAL: Extract ONLY genuine action items/commitments with owners and deadlines. NEVER treat presenter demo narration ('I'll show you', 'let me click', 'I'll remove this column') as action items!
Set codeRelevant=true ONLY if programming code, formulas, SQL, M, DAX, APIs, CLI commands, or configuration syntax were actually discussed.
Return ONLY valid JSON matching this schema:
{
  "meetingTitle": "Descriptive 4-8 word title",
  "domain": "Detected subject domain",
  "meetingPurpose": "1-2 clear sentences describing why the session took place",
  "targetAudience": "Who benefits from this guide",
  "executiveSummary": "2-3 crisp paragraphs explaining core purpose, concepts, outcomes, and key takeaways",
  "topicsDiscussed": ["Descriptive Concept 1", "Descriptive Concept 2"],
  "decisionsMade": ["Genuine decision or finalized rule"],
  "importantPoints": ["Substantive technical or business insight"],
  "actionItemEntries": [{"task": "...", "owner": "...", "deadline": "...", "status": "Open"}],
  "risksAndBlockers": ["Real risk, caveat, or pitfall"],
  "businessRules": ["Explicit constraint or operational rule"],
  "qaItems": [{"question": "...", "answer": "...", "topic": "..."}],
  "sttRepairs": ["\\"raw\\" -> \\"fixed\\" (context)"],
  "uncertainInterpretations": ["Any ambiguous spoken term left unguessed"],
  "codeRelevant": false
}
''';

  static String _buildStage3GuidePrompt(DocGenOptions opts) => '''
You are an experienced technical instructor writing standalone plain-English training material.
Target Explanation Depth: ${opts.depth.label}. Style Preset: ${opts.style.label}.
Use the transcript inside <transcript> and the topic list to write original, beginner-friendly explanations in simple everyday English.
RULES:
1. NEVER copy incomplete transcript fragments or filler ('um', 'uh', 'click here', 'let me remove').
2. Explain jargon before using it. Clearly separate session facts ('meetingFacts') from added instructor explanations ('educationalNotes').
3. Prefix every 'simpleMeaning' with 'In simple words, '.
4. Dynamically pick the best diagramSpec.diagramType from: 'before_after', 'pipeline', 'architecture', 'decision_tree', 'comparison', 'hierarchy', 'sequence', 'chart', 'ipo', or 'none' (use 'none' if prose/table is clearer). Keep node labels short (<= 24 chars)!
5. Provide 'beforeAfterTable' with mathematically accurate input->output rows ONLY when data/state transformation fits.
6. Provide 'codeExamples' ONLY when codeRelevant is true AND code/queries/commands belong to that topic; otherwise leave codeExamples as [].
Return ONLY valid JSON matching:
{
  "classOverview": "2-3 sentences introducing the learning guide as standalone training material.",
  "topicExplanations": [
    {
      "topic": "Descriptive Concept Name",
      "subtopics": ["Subtopic A", "Subtopic B"],
      "timestampRange": "00:00",
      "simpleMeaning": "In simple words, ...",
      "whyItMatters": "...",
      "howSpeakerExplained": "Clear standalone explanation of how the mechanism works",
      "workflowSteps": ["Step 1...", "Step 2...", "Step 3..."],
      "realExample": "Concrete worked example with clean numbers/entities",
      "expectedResult": "Exact expected output of the example",
      "beforeAfterTable": null,
      "realWorldUseCases": ["..."],
      "commonMistakes": ["..."],
      "bestPractices": ["..."],
      "keyTakeaway": "...",
      "codeExamples": [],
      "meetingFacts": ["[From Session] ..."],
      "educationalNotes": ["[Educational Guide] ..."],
      "diagramSpec": {"diagramType": "pipeline", "title": "Short Title", "caption": "Short caption", "nodes": [{"id": "n1", "label": "Input", "sublabel": "...", "role": "input"}], "edges": []}
    }
  ],
  "glossary": [{"term": "...", "definition": "...", "context": "..."}],
  "learningOutcomes": ["Learner can ..."],
  "practiceExercises": ["Hands-on exercise ..."]
}
''';

  Future<List<String>> fetchOllamaModels(String baseUrl) async {
    final cleanUrl = _normalizeUrl(baseUrl);
    try {
      final resp = await http
          .get(Uri.parse('$cleanUrl/api/tags'))
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return [];
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final models = (data['models'] as List<dynamic>? ?? [])
          .map((m) => (m as Map<String, dynamic>)['name'] as String? ?? '')
          .where((n) => n.isNotEmpty)
          .toList();
      return models;
    } catch (_) {
      return [];
    }
  }

  Future<MeetingAnalysisResult> analyzeMeeting(
    List<TranscriptSegment> segments,
    EchoNoteSettings settings, {
    bool? videoMode,
    String titleHint = '',
    DocGenOptions? docOptions,
    void Function(String)? onStageProgress,
  }) async {
    final isVideo = videoMode ?? (settings.noteMode == AppMode.video);
    final opts = (docOptions ?? settings.buildDocOptions()).withPresetDefaults();

    void emitStage(String msg) {
      if (onStageProgress != null) {
        try {
          onStageProgress(msg);
        } catch (_) {}
      }
    }

    final lines = segments
        .where((s) => s.text.trim().isNotEmpty)
        .map(
          (s) => isVideo || s.speakerLabel.isEmpty
              ? '[${s.clockLabel}] ${s.text.trim()}'
              : '[${s.clockLabel}] ${s.speakerLabel}: ${s.text.trim()}',
        )
        .toList();
    final transcript = lines.join('\n');

    if (transcript.trim().isEmpty) {
      return _nlp.analyze(
        segments,
        videoMode: isVideo,
        titleHint: titleHint,
        docOptions: opts,
        onStageProgress: emitStage,
      );
    }

    MeetingAnalysisResult fallbackNlp() => _nlp.analyze(
          segments,
          videoMode: isVideo,
          titleHint: titleHint,
          docOptions: opts,
          onStageProgress: emitStage,
        );

    switch (settings.llmBackend) {
      case LlmBackendMode.offlineMlOnly:
        return fallbackNlp();

      case LlmBackendMode.onDeviceLlm:
        final res = await _runWithLocalGguf(
          segments,
          lines,
          transcript,
          settings,
          videoMode: isVideo,
          titleHint: titleHint,
          docOptions: opts,
          emitStage: emitStage,
        );
        return res ?? fallbackNlp();

      case LlmBackendMode.ollama:
        final res = await _runWithOllama(
          segments,
          lines,
          transcript,
          settings,
          videoMode: isVideo,
          titleHint: titleHint,
          docOptions: opts,
          emitStage: emitStage,
        );
        return res ?? fallbackNlp();

      case LlmBackendMode.nvidiaNim:
        final res = await _runWithNvidiaNim(
          segments,
          lines,
          transcript,
          settings,
          videoMode: isVideo,
          titleHint: titleHint,
          docOptions: opts,
          emitStage: emitStage,
        );
        return res ?? fallbackNlp();

      case LlmBackendMode.geminiFree:
        final res = await _runWithGemini(
          segments,
          lines,
          transcript,
          settings,
          videoMode: isVideo,
          titleHint: titleHint,
          docOptions: opts,
          emitStage: emitStage,
        );
        return res ?? fallbackNlp();

      case LlmBackendMode.groqFree:
        final res = await _runWithGroq(
          segments,
          lines,
          transcript,
          settings,
          videoMode: isVideo,
          titleHint: titleHint,
          docOptions: opts,
          emitStage: emitStage,
        );
        return res ?? fallbackNlp();

      case LlmBackendMode.auto:
        final ollamaRes = await _runWithOllama(
          segments,
          lines,
          transcript,
          settings,
          videoMode: isVideo,
          titleHint: titleHint,
          docOptions: opts,
          emitStage: emitStage,
        );
        if (ollamaRes != null) return ollamaRes;

        final localRes = await _runWithLocalGguf(
          segments,
          lines,
          transcript,
          settings,
          videoMode: isVideo,
          titleHint: titleHint,
          docOptions: opts,
          emitStage: emitStage,
        );
        if (localRes != null) return localRes;

        if (settings.nvidiaApiKey.trim().isNotEmpty) {
          final nvRes = await _runWithNvidiaNim(
            segments,
            lines,
            transcript,
            settings,
            videoMode: isVideo,
            titleHint: titleHint,
            docOptions: opts,
            emitStage: emitStage,
          );
          if (nvRes != null) return nvRes;
        }

        if (settings.geminiApiKey.trim().isNotEmpty) {
          final gemRes = await _runWithGemini(
            segments,
            lines,
            transcript,
            settings,
            videoMode: isVideo,
            titleHint: titleHint,
            docOptions: opts,
            emitStage: emitStage,
          );
          if (gemRes != null) return gemRes;
        }

        if (settings.groqApiKey.trim().isNotEmpty) {
          final groqRes = await _runWithGroq(
            segments,
            lines,
            transcript,
            settings,
            videoMode: isVideo,
            titleHint: titleHint,
            docOptions: opts,
            emitStage: emitStage,
          );
          if (groqRes != null) return groqRes;
        }

        return fallbackNlp();
    }
  }

  Future<MeetingAnalysisResult?> _runWithNvidiaNim(
    List<TranscriptSegment> segments,
    List<String> lines,
    String transcript,
    EchoNoteSettings settings, {
    bool videoMode = false,
    String titleHint = '',
    required DocGenOptions docOptions,
    required void Function(String) emitStage,
  }) async {
    final key = settings.nvidiaApiKey.trim();
    if (key.isEmpty) return null;
    final rawModel = settings.nvidiaModel.trim();
    final model = (rawModel.isEmpty ||
            rawModel == 'nvidia/llama-3.3-nemotron-super-49b-v1.5')
        ? 'nvidia/nemotron-3-ultra-550b-a55b'
        : rawModel;

    return _runMultiStage(
      segments: segments,
      lines: lines,
      transcript: transcript,
      maxSinglePassChars: 24000,
      chunkChars: 14000,
      engineLabel: 'NVIDIA NIM (${model.split('/').last})',
      videoMode: videoMode,
      titleHint: titleHint,
      docOptions: docOptions,
      emitStage: emitStage,
      completeFn: (sys, usr) async {
        final resp = await http
            .post(
              Uri.parse('https://integrate.api.nvidia.com/v1/chat/completions'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $key',
              },
              body: jsonEncode({
                'model': model,
                'temperature': 0.25,
                'max_tokens': 2048,
                'messages': [
                  {'role': 'system', 'content': sys},
                  {'role': 'user', 'content': usr},
                ],
              }),
            )
            .timeout(const Duration(seconds: 90));

        if (resp.statusCode != 200) return null;
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final choices = data['choices'] as List<dynamic>? ?? [];
        if (choices.isEmpty) return null;
        final msg =
            (choices.first as Map<String, dynamic>)['message'] as Map<String, dynamic>?;
        return msg?['content'] as String?;
      },
    );
  }

  Future<MeetingAnalysisResult?> _runWithLocalGguf(
    List<TranscriptSegment> segments,
    List<String> lines,
    String transcript,
    EchoNoteSettings settings, {
    bool videoMode = false,
    String titleHint = '',
    required DocGenOptions docOptions,
    required void Function(String) emitStage,
  }) async {
    try {
      var chosenPreset = settings.localLlmPreset;
      String? ggufPath = await _modelManager.resolveLlmModelPath(chosenPreset);
      if (ggufPath == null) {
        for (final p in LocalLlmPreset.values) {
          ggufPath = await _modelManager.resolveLlmModelPath(p);
          if (ggufPath != null) {
            chosenPreset = p;
            break;
          }
        }
      }
      if (ggufPath == null) return null;

      final specName = ModelManagerService.llmPresets[chosenPreset]!.displayName;
      return await _runMultiStage(
        segments: segments,
        lines: lines,
        transcript: transcript,
        maxSinglePassChars: 4200,
        chunkChars: 3400,
        engineLabel: 'On-Device LLM ($specName)',
        videoMode: videoMode,
        titleHint: titleHint,
        docOptions: docOptions,
        emitStage: emitStage,
        completeFn: (sys, usr) => _localLlm.complete(
          ggufPath: ggufPath!,
          systemPrompt: sys,
          userPrompt: usr,
          maxTokens: 1200,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<MeetingAnalysisResult?> _runWithOllama(
    List<TranscriptSegment> segments,
    List<String> lines,
    String transcript,
    EchoNoteSettings settings, {
    bool videoMode = false,
    String titleHint = '',
    required DocGenOptions docOptions,
    required void Function(String) emitStage,
  }) async {
    final cleanUrl = _normalizeUrl(settings.ollamaUrl);
    try {
      final installed = await fetchOllamaModels(cleanUrl);
      if (installed.isEmpty) return null;

      final model = installed.contains(settings.ollamaModel)
          ? settings.ollamaModel
          : installed.first;

      return await _runMultiStage(
        segments: segments,
        lines: lines,
        transcript: transcript,
        maxSinglePassChars: 16000,
        chunkChars: 12000,
        engineLabel: 'Ollama ($model)',
        videoMode: videoMode,
        titleHint: titleHint,
        docOptions: docOptions,
        emitStage: emitStage,
        completeFn: (sys, usr) async {
          final resp = await http
              .post(
                Uri.parse('$cleanUrl/api/chat'),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'model': model,
                  'stream': false,
                  'messages': [
                    {'role': 'system', 'content': sys},
                    {'role': 'user', 'content': usr},
                  ],
                }),
              )
              .timeout(const Duration(seconds: 120));
          if (resp.statusCode != 200) return null;
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          return (data['message'] as Map<String, dynamic>?)?['content']
              as String?;
        },
      );
    } catch (_) {
      return null;
    }
  }

  Future<MeetingAnalysisResult?> _runWithGemini(
    List<TranscriptSegment> segments,
    List<String> lines,
    String transcript,
    EchoNoteSettings settings, {
    bool videoMode = false,
    String titleHint = '',
    required DocGenOptions docOptions,
    required void Function(String) emitStage,
  }) async {
    final key = settings.geminiApiKey.trim();
    if (key.isEmpty) return null;
    final model = settings.geminiModel.trim().isEmpty
        ? 'gemini-2.5-flash'
        : settings.geminiModel.trim();

    return _runMultiStage(
      segments: segments,
      lines: lines,
      transcript: transcript,
      maxSinglePassChars: 36000,
      chunkChars: 20000,
      engineLabel: 'Gemini ($model)',
      videoMode: videoMode,
      titleHint: titleHint,
      docOptions: docOptions,
      emitStage: emitStage,
      completeFn: (sys, usr) async {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent',
        );
        final resp = await http
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'x-goog-api-key': key,
              },
              body: jsonEncode({
                'systemInstruction': {
                  'parts': [
                    {'text': sys}
                  ]
                },
                'contents': [
                  {
                    'role': 'user',
                    'parts': [
                      {'text': usr}
                    ]
                  }
                ],
                'generationConfig': {'temperature': 0.25},
              }),
            )
            .timeout(const Duration(seconds: 60));

        if (resp.statusCode != 200) return null;
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final candidates = data['candidates'] as List<dynamic>? ?? [];
        if (candidates.isEmpty) return null;
        final parts = ((candidates.first as Map<String, dynamic>)['content']
                as Map<String, dynamic>?)?['parts'] as List<dynamic>? ??
            [];
        if (parts.isEmpty) return null;
        return (parts.first as Map<String, dynamic>)['text'] as String?;
      },
    );
  }

  Future<MeetingAnalysisResult?> _runWithGroq(
    List<TranscriptSegment> segments,
    List<String> lines,
    String transcript,
    EchoNoteSettings settings, {
    bool videoMode = false,
    String titleHint = '',
    required DocGenOptions docOptions,
    required void Function(String) emitStage,
  }) async {
    final key = settings.groqApiKey.trim();
    if (key.isEmpty) return null;
    final model = settings.groqModel.trim().isEmpty
        ? 'llama-3.3-70b-versatile'
        : settings.groqModel.trim();

    return _runMultiStage(
      segments: segments,
      lines: lines,
      transcript: transcript,
      maxSinglePassChars: 22000,
      chunkChars: 14000,
      engineLabel: 'Groq ($model)',
      videoMode: videoMode,
      titleHint: titleHint,
      docOptions: docOptions,
      emitStage: emitStage,
      completeFn: (sys, usr) async {
        final resp = await http
            .post(
              Uri.parse('https://api.groq.com/openai/v1/chat/completions'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $key',
              },
              body: jsonEncode({
                'model': model,
                'temperature': 0.25,
                'messages': [
                  {'role': 'system', 'content': sys},
                  {'role': 'user', 'content': usr},
                ],
              }),
            )
            .timeout(const Duration(seconds: 60));

        if (resp.statusCode != 200) return null;
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final choices = data['choices'] as List<dynamic>? ?? [];
        if (choices.isEmpty) return null;
        final msg = (choices.first as Map<String, dynamic>)['message']
            as Map<String, dynamic>?;
        return msg?['content'] as String?;
      },
    );
  }

  /// Processes the complete meeting via multi-stage understanding:
  /// Stage 1: Context-aware chunking + global digest
  /// Stage 2: Cleaning, context-gated STT repair, topic & genuine action extraction
  /// Stage 3: Independent educational guides, Before/After tables, DiagramSpecs & code examples
  /// Stage 5: Deterministic validation & repair
  Future<MeetingAnalysisResult?> _runMultiStage({
    required List<TranscriptSegment> segments,
    required List<String> lines,
    required String transcript,
    required int maxSinglePassChars,
    required int chunkChars,
    required String engineLabel,
    required _RawCompletionFn completeFn,
    bool videoMode = false,
    String titleHint = '',
    required DocGenOptions docOptions,
    required void Function(String) emitStage,
  }) async {
    emitStage('Analyzing meeting notes...');
    final chunks = chunkTranscriptLines(lines, maxChars: chunkChars, overlapLines: 4);
    var workingTranscript = transcript;

    if (chunks.length > 1) {
      final digests = <String>[];
      final maxChunks = min(chunks.length, 6);
      for (var i = 0; i < maxChunks; i++) {
        emitStage('Cleaning transcript (section ${i + 1}/$maxChunks)...');
        final d = await completeFn(
          _chunkDigestPrompt,
          '<transcript>\n${chunks[i]}\n</transcript>',
        );
        if (d != null && d.trim().isNotEmpty) {
          digests.add('### Section ${i + 1}\n${d.trim()}');
        }
      }
      if (digests.isNotEmpty) {
        final headCap = min(8000, transcript.length);
        workingTranscript =
            '${digests.join('\n\n')}\n\n---\n\n${transcript.substring(0, headCap)}';
      }
    } else {
      emitStage('Cleaning transcript...');
    }

    final windowCap = min(maxSinglePassChars, workingTranscript.length);
    final windowed = workingTranscript.substring(0, windowCap);

    emitStage('Identifying topics...');
    final rawGlobal = await completeFn(
      _stage2GlobalPrompt,
      '<transcript>\n$windowed\n</transcript>',
    );
    final gData = _extractJsonMap(rawGlobal) ?? <String, dynamic>{};

    emitStage('Generating explanations...');
    final topicsSeed = (gData['topicsDiscussed'] as List<dynamic>? ?? [])
        .map((e) => e.toString().trim())
        .where((s) => s.isNotEmpty && !isGenericTopicName(s))
        .toList();
    final seedPrefix =
        topicsSeed.isNotEmpty ? 'Identified Topics: ${jsonEncode(topicsSeed)}\n' : '';
    final codeRelFlag = gData['codeRelevant'] == true;
    final userStage3 =
        '${seedPrefix}codeRelevant: ${jsonEncode(codeRelFlag)}\n<transcript>\n$windowed\n</transcript>';
    final rawGuide = await completeFn(_buildStage3GuidePrompt(docOptions), userStage3);
    final eData = _extractJsonMap(rawGuide) ?? <String, dynamic>{};

    if (gData.isEmpty && eData.isEmpty) return null;

    final fallback = _nlp.analyze(
      segments,
      videoMode: videoMode,
      titleHint: titleHint,
      docOptions: docOptions,
    );

    final rawTitle = (gData['meetingTitle'] as String? ?? '').trim();
    final title = _isPlaceholderTitle(rawTitle) ? fallback.meetingTitle : rawTitle;

    final rawSummary = (gData['executiveSummary'] as String? ?? '').trim();
    final summaryTooShort =
        rawSummary.length < 120 || _isPlaceholderText(rawSummary);
    final summary = summaryTooShort ? fallback.executiveSummary : rawSummary;

    final codeRelevant =
        gData.containsKey('codeRelevant') ? (gData['codeRelevant'] == true) : fallback.codeRelevant;

    final parsedTopics = <TopicExplanation>[];
    final rawTopicList = (eData['topicExplanations'] as List<dynamic>? ?? []);
    for (var i = 0; i < rawTopicList.length; i++) {
      final rawItem = rawTopicList[i];
      if (rawItem is! Map) continue;
      final item = Map<String, dynamic>.from(rawItem);
      var tName = (item['topic'] as String? ?? '').trim();
      final simple = (item['simpleMeaning'] as String? ?? '').trim();
      if (tName.isEmpty || simple.isEmpty) continue;

      final fbMatch = i < fallback.topicExplanations.length
          ? fallback.topicExplanations[i]
          : null;
      if (isGenericTopicName(tName)) {
        tName = fbMatch?.topic ?? 'Concept Breakdown ${i + 1}';
      }

      BeforeAfterTable? baObj;
      final rawBa = item['beforeAfterTable'];
      if (rawBa is Map && rawBa['beforeRows'] is List && (rawBa['beforeRows'] as List).isNotEmpty) {
        try {
          baObj = BeforeAfterTable.fromJson(Map<String, dynamic>.from(rawBa));
        } catch (_) {
          baObj = null;
        }
      }

      DiagramSpec? dsObj = fbMatch?.diagramSpec;
      final rawDs = item['diagramSpec'];
      if (rawDs is Map && (rawDs['diagramType'] as String? ?? '').trim().isNotEmpty) {
        try {
          final parsedDs = DiagramSpec.fromJson(Map<String, dynamic>.from(rawDs));
          dsObj = DiagramSpec(
            diagramType: parsedDs.diagramType,
            title: parsedDs.title.isNotEmpty
                ? (parsedDs.title.length > 58 ? parsedDs.title.substring(0, 58) : parsedDs.title)
                : tName,
            caption: parsedDs.caption,
            nodes: parsedDs.nodes
                .take(6)
                .map(
                  (n) => DiagramNode(
                    id: n.id,
                    label: n.label.length > 28 ? n.label.substring(0, 28) : n.label,
                    sublabel: n.sublabel.length > 85 ? n.sublabel.substring(0, 85) : n.sublabel,
                    role: n.role,
                  ),
                )
                .toList(),
            edges: parsedDs.edges,
            bars: parsedDs.bars,
            beforeAfter: baObj ?? fbMatch?.beforeAfterTable,
          );
        } catch (_) {}
      }

      final codeSpecs = <CodeExampleSpec>[];
      if (codeRelevant && docOptions.includeCode) {
        for (final ce in (item['codeExamples'] as List<dynamic>? ?? [])) {
          if (ce is Map && (ce['code'] as String? ?? '').trim().isNotEmpty) {
            codeSpecs.add(CodeExampleSpec.fromJson(Map<String, dynamic>.from(ce)));
          }
        }
      }

      List<String> slItem(String k, List<String> fb) {
        final raw = (item[k] as List<dynamic>? ?? [])
            .map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)
            .toList();
        return raw.isNotEmpty ? raw : fb;
      }

      parsedTopics.add(
        TopicExplanation(
          topic: tName,
          timestampRange: (item['timestampRange'] as String? ?? '').trim().isNotEmpty
              ? (item['timestampRange'] as String).trim()
              : (fbMatch?.timestampRange ?? '00:00'),
          simpleMeaning: simple,
          howSpeakerExplained: (item['howSpeakerExplained'] as String? ?? '').trim().isNotEmpty
              ? (item['howSpeakerExplained'] as String).trim()
              : (fbMatch?.howSpeakerExplained ?? ''),
          realExample: (item['realExample'] as String? ?? '').trim().isNotEmpty
              ? (item['realExample'] as String).trim()
              : (fbMatch?.realExample ?? ''),
          workflowSteps: slItem('workflowSteps', fbMatch?.workflowSteps ?? const []),
          subtopics: slItem('subtopics', fbMatch?.subtopics ?? const []),
          whyItMatters: (item['whyItMatters'] as String? ?? '').trim().isNotEmpty
              ? (item['whyItMatters'] as String).trim()
              : (fbMatch?.whyItMatters ?? ''),
          expectedResult: (item['expectedResult'] as String? ?? '').trim().isNotEmpty
              ? (item['expectedResult'] as String).trim()
              : (fbMatch?.expectedResult ?? ''),
          beforeAfterTable: baObj ?? fbMatch?.beforeAfterTable,
          realWorldUseCases: slItem('realWorldUseCases', fbMatch?.realWorldUseCases ?? const []),
          commonMistakes: slItem('commonMistakes', fbMatch?.commonMistakes ?? const []),
          bestPractices: slItem('bestPractices', fbMatch?.bestPractices ?? const []),
          keyTakeaway: (item['keyTakeaway'] as String? ?? '').trim().isNotEmpty
              ? (item['keyTakeaway'] as String).trim()
              : (fbMatch?.keyTakeaway ?? ''),
          codeExamples: codeSpecs.isNotEmpty
              ? codeSpecs
              : ((fbMatch != null && codeRelevant) ? fbMatch.codeExamples : const []),
          meetingFacts: slItem('meetingFacts', fbMatch?.meetingFacts ?? const []),
          educationalNotes: slItem('educationalNotes', fbMatch?.educationalNotes ?? const []),
          diagramSpec: dsObj,
        ),
      );
    }

    for (final fb in fallback.topicExplanations) {
      if (parsedTopics.length >= 8) break;
      final alreadyCovered = parsedTopics.any(
        (te) => isNearDuplicate(fb.topic, [te.topic]),
      );
      if (!alreadyCovered) {
        parsedTopics.add(fb);
      }
    }
    final finalExplanations = parsedTopics.isNotEmpty ? parsedTopics : fallback.topicExplanations;

    // Genuine action items (reject presenter demo narration)
    var actionEntries = <ActionItemEntry>[];
    var actionStrs = <String>[];
    for (final rawAe in (gData['actionItemEntries'] as List<dynamic>? ?? [])) {
      if (rawAe is! Map) continue;
      final ae = Map<String, dynamic>.from(rawAe);
      final task = (ae['task'] as String? ?? '').trim();
      if (task.isEmpty || isDemoNarration(task)) continue;
      final owner = (ae['owner'] as String? ?? 'Unassigned').trim();
      final dl = (ae['deadline'] as String? ?? 'Not specified').trim();
      final st = (ae['status'] as String? ?? 'Open').trim();
      actionEntries.add(ActionItemEntry(task: task, owner: owner, deadline: dl, status: st));
      final meta = <String>[];
      if (!videoMode && owner.isNotEmpty && owner != 'Unassigned') {
        meta.add('Owner: $owner');
      }
      if (dl.isNotEmpty && dl.toLowerCase() != 'not specified') {
        meta.add(dl);
      }
      actionStrs.add(meta.isEmpty ? task : '$task (${meta.join(', ')})');
    }
    if (actionStrs.isEmpty) {
      actionEntries = fallback.actionItemEntries;
      actionStrs = fallback.actionItems;
    }

    List<String> listOf(String key, List<String> fb, int limit) {
      final vals = (gData[key] as List<dynamic>? ?? [])
          .map((e) => e.toString().trim())
          .where((s) => s.length >= 10 && !_isPlaceholderText(s))
          .toList();
      for (final extra in fb) {
        if (vals.length >= limit) break;
        if (!isNearDuplicate(extra, vals)) vals.add(extra);
      }
      return vals.isEmpty ? fb : vals.take(limit).toList();
    }

    final parsedQa = (gData['qaItems'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((m) => QAItem.fromJson(Map<String, dynamic>.from(m)))
        .where((q) => q.question.trim().isNotEmpty && q.answer.trim().isNotEmpty)
        .toList();
    final qaItems = parsedQa.isNotEmpty ? parsedQa : fallback.qaItems;

    final parsedGlossary = (eData['glossary'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((m) => GlossaryEntry.fromJson(Map<String, dynamic>.from(m)))
        .where((g) => g.term.trim().isNotEmpty && g.definition.trim().isNotEmpty)
        .toList();
    final glossary = parsedGlossary.isNotEmpty ? parsedGlossary : fallback.glossary;

    final rawOverview = (eData['classOverview'] as String? ?? '').trim();
    final classOverview =
        (rawOverview.length >= 40 && !_isPlaceholderText(rawOverview))
            ? rawOverview
            : fallback.classOverview;

    final mergedTopics = finalExplanations.map((e) => e.topic).toList();
    for (final extra in listOf('topicsDiscussed', fallback.topicsDiscussed, 8)) {
      if (!isGenericTopicName(extra) && !isNearDuplicate(extra, mergedTopics)) {
        mergedTopics.add(extra);
      }
    }

    final rawRepairs = {
      ...(gData['sttRepairs'] as List<dynamic>? ?? []).map((e) => e.toString()),
      ...fallback.sttRepairs,
    }.take(15).toList();
    final rawUncertain = {
      ...(gData['uncertainInterpretations'] as List<dynamic>? ?? []).map((e) => e.toString()),
      ...fallback.uncertainInterpretations,
    }.take(10).toList();

    final analysis = MeetingAnalysisResult(
      meetingTitle: title,
      folderSlug: sanitizeSlug(title),
      executiveSummary: summary,
      topicsDiscussed: mergedTopics.take(8).toList(),
      decisionsMade: listOf('decisionsMade', fallback.decisionsMade, 8),
      importantPoints: listOf('importantPoints', fallback.importantPoints, 8),
      actionItems: actionStrs.take(12).toList(),
      risksAndBlockers: listOf('risksAndBlockers', fallback.risksAndBlockers, 6),
      engineUsed: engineLabel,
      classOverview: classOverview,
      topicExplanations: finalExplanations,
      domain: (gData['domain'] as String? ?? '').trim().isNotEmpty
          ? (gData['domain'] as String).trim()
          : fallback.domain,
      meetingPurpose: (gData['meetingPurpose'] as String? ?? '').trim().isNotEmpty
          ? (gData['meetingPurpose'] as String).trim()
          : fallback.meetingPurpose,
      targetAudience: (gData['targetAudience'] as String? ?? '').trim().isNotEmpty
          ? (gData['targetAudience'] as String).trim()
          : fallback.targetAudience,
      actionItemEntries: actionEntries,
      businessRules: listOf('businessRules', fallback.businessRules, 8),
      qaItems: qaItems.take(8).toList(),
      bestPracticesSummary: dedupeList(
        [for (final te in finalExplanations) ...te.bestPractices],
      ).take(8).toList(),
      learningOutcomes: (eData['learningOutcomes'] as List<dynamic>? ?? [])
              .map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty)
              .take(8)
              .toList()
              .isNotEmpty
          ? (eData['learningOutcomes'] as List<dynamic>)
              .map((e) => e.toString().trim())
              .take(8)
              .toList()
          : fallback.learningOutcomes,
      practiceExercises: docOptions.includeExercises
          ? ((eData['practiceExercises'] as List<dynamic>? ?? [])
                  .map((e) => e.toString().trim())
                  .where((s) => s.isNotEmpty)
                  .take(6)
                  .toList()
                  .isNotEmpty
              ? (eData['practiceExercises'] as List<dynamic>)
                  .map((e) => e.toString().trim())
                  .take(6)
                  .toList()
              : fallback.practiceExercises)
          : const [],
      glossary: docOptions.includeGlossary ? glossary.take(12).toList() : const [],
      sttRepairs: rawRepairs,
      uncertainInterpretations: rawUncertain,
      codeRelevant: codeRelevant,
      docStyle: docOptions.style,
      explanationDepth: docOptions.depth,
    );

    emitStage('Validating content...');
    return validateAndRepairAnalysis(analysis, docOptions);
  }

  static bool _isPlaceholderTitle(String title) {
    if (title.isEmpty) return true;
    final lower = title.toLowerCase();
    return lower.contains('descriptive title') ||
        lower.contains('capturing the whole') ||
        lower.contains('3 to 6 word') ||
        lower.contains('<') ||
        lower == 'meeting notes';
  }

  static bool _isPlaceholderText(String text) {
    final lower = text.toLowerCase();
    return (lower.contains('<') && lower.contains('>')) ||
        lower.contains('synthesized key takeaway') ||
        lower.contains('complete sentences summarizing');
  }

  static Map<String, dynamic>? _extractJsonMap(String? rawText) {
    if (rawText == null || rawText.trim().isEmpty) return null;
    try {
      var jsonStr = rawText.trim();
      final fenceStart = jsonStr.indexOf('{');
      final fenceEnd = jsonStr.lastIndexOf('}');
      if (fenceStart == -1 || fenceEnd <= fenceStart) return null;
      jsonStr = jsonStr.substring(fenceStart, fenceEnd + 1);
      return jsonDecode(jsonStr) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Splits a long transcript along newline boundaries into overlapping chunks
  /// covering 100% of the meeting.
  static List<String> splitTranscriptIntoChunks(
    String transcript, {
    required int maxChars,
    int overlapChars = 300,
  }) {
    if (transcript.length <= maxChars) return [transcript];

    final lines = transcript.split('\n');
    final chunks = <String>[];
    var current = StringBuffer();

    for (final line in lines) {
      if (current.length + line.length + 1 > maxChars && current.isNotEmpty) {
        final chunkStr = current.toString().trim();
        chunks.add(chunkStr);

        final overlapStart = max(0, chunkStr.length - overlapChars);
        final tail = chunkStr.substring(overlapStart);
        current = StringBuffer()
          ..writeln(tail)
          ..writeln(line);
      } else {
        current.writeln(line);
      }
    }

    if (current.isNotEmpty) {
      chunks.add(current.toString().trim());
    }
    return chunks;
  }

  static MeetingAnalysisResult? parseLlmJson(
    String rawText,
    String engineLabel,
  ) {
    final map = _extractJsonMap(rawText);
    if (map == null) return null;
    final title = (map['meetingTitle'] as String? ?? 'Meeting Notes').trim();
    final summary = (map['executiveSummary'] as String? ?? '').trim();
    if (summary.isEmpty) return null;

    List<String> strList(String key) => (map[key] as List<dynamic>? ?? [])
        .map((e) => e.toString().trim())
        .where((s) => s.isNotEmpty)
        .toList();

    return MeetingAnalysisResult(
      meetingTitle: title.isEmpty ? 'Meeting Notes' : title,
      folderSlug: sanitizeSlug(title),
      executiveSummary: summary,
      topicsDiscussed: strList('topicsDiscussed'),
      decisionsMade: strList('decisionsMade'),
      importantPoints: strList('importantPoints'),
      actionItems: strList('actionItems'),
      risksAndBlockers: strList('risksAndBlockers'),
      engineUsed: engineLabel,
    );
  }

  Future<void> dispose() => _localLlm.dispose();

  String _normalizeUrl(String url) {
    return SecurityService.validateOllamaUrl(url);
  }
}
