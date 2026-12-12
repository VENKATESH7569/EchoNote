import 'dart:convert';

const List<int> speakerPaletteArgb = [
  0xFF818CF8, // Indigo
  0xFF34D399, // Emerald
  0xFFFBBF24, // Amber
  0xFFF472B6, // Pink
  0xFF38BDF8, // Sky
  0xFFA78BFA, // Violet
  0xFFFB7185, // Rose
  0xFF2DD4BF, // Teal
];

const String uncertainSpeakerId = 'spk_uncertain';
const int uncertainSpeakerColorArgb = 0xFF94A3B8;

int speakerColorForIndex(int index1Based) {
  if (index1Based <= 0) return uncertainSpeakerColorArgb;
  return speakerPaletteArgb[(index1Based - 1) % speakerPaletteArgb.length];
}

enum AppMode {
  meeting,
  video,
}

enum LlmBackendMode {
  auto, // Ollama -> On-Device GGUF LLM -> NVIDIA NIM -> Free API -> Offline ML
  onDeviceLlm,
  ollama,
  nvidiaNim,
  geminiFree,
  groqFree,
  offlineMlOnly,
}

enum AsrModelPreset {
  parakeetTdtV2,
  parakeetTdtV3,
  whisperTurbo,
  moonshineBaseEn,
  whisperBaseEn,
  whisperTinyEn,
  moonshineTinyEn,
}

enum LocalLlmPreset {
  nemotronBoltE4B,
  nemotron3Nano4B,
  qwen3FourB,
  qwen25OneHalfB,
  qwen25HalfB,
}

enum ListenerStatus {
  idle,
  standbyAutoDetect,
  listening,
  paused,
  processingNotes,
}

enum AudioCaptureMode {
  systemOnly,
  systemAndMic,
  micOnly,
}

enum DocxStylePreset {
  completeLearning,
  visualGuide,
  standardSummary,
  detailedNotes,
  technicalGuide,
  executiveSummary,
  actionsAndDecisions;

  String get label {
    switch (this) {
      case DocxStylePreset.completeLearning:
        return 'Complete Learning Document';
      case DocxStylePreset.visualGuide:
        return 'Visual Learning Guide';
      case DocxStylePreset.standardSummary:
        return 'Standard Meeting Summary';
      case DocxStylePreset.detailedNotes:
        return 'Detailed Meeting Notes';
      case DocxStylePreset.technicalGuide:
        return 'Technical Learning Guide';
      case DocxStylePreset.executiveSummary:
        return 'Executive Summary';
      case DocxStylePreset.actionsAndDecisions:
        return 'Action Items and Decisions';
    }
  }
}

enum ExplanationDepth {
  beginner,
  intermediate,
  advanced;

  String get label {
    switch (this) {
      case ExplanationDepth.beginner:
        return 'Beginner';
      case ExplanationDepth.intermediate:
        return 'Intermediate';
      case ExplanationDepth.advanced:
        return 'Advanced';
    }
  }
}

class DocGenOptions {
  const DocGenOptions({
    this.style = DocxStylePreset.visualGuide,
    this.depth = ExplanationDepth.beginner,
    this.publicImageTerms = '',
    this.detail = 'Comprehensive',
    this.includeConcepts = true,
    this.includeTables = true,
    this.includeMistakes = true,
    this.includeScreenshots = true,
    this.validateContent = true,
    this.exportDocx = false,
    this.includeDiagrams = true,
    this.includeExamples = true,
    this.includeCode = true,
    this.includeExercises = false,
    this.includeGlossary = false,
    this.includeSourceRefs = true,
  });

  final DocxStylePreset style;
  final ExplanationDepth depth;
  final String publicImageTerms;
  final String detail;
  final bool includeConcepts;
  final bool includeTables;
  final bool includeMistakes;
  final bool includeScreenshots;
  final bool validateContent;
  final bool exportDocx;
  final bool includeDiagrams;
  final bool includeExamples;
  final bool includeCode;
  final bool includeExercises;
  final bool includeGlossary;
  final bool includeSourceRefs;

  DocGenOptions copyWith({
    DocxStylePreset? style,
    ExplanationDepth? depth,
    String? publicImageTerms,
    String? detail,
    bool? includeConcepts,
    bool? includeTables,
    bool? includeMistakes,
    bool? includeScreenshots,
    bool? validateContent,
    bool? exportDocx,
    bool? includeDiagrams,
    bool? includeExamples,
    bool? includeCode,
    bool? includeExercises,
    bool? includeGlossary,
    bool? includeSourceRefs,
  }) =>
      DocGenOptions(
        style: style ?? this.style,
        depth: depth ?? this.depth,
        publicImageTerms: publicImageTerms ?? this.publicImageTerms,
        includeConcepts: includeConcepts ?? this.includeConcepts,
        includeTables: includeTables ?? this.includeTables,
        includeMistakes: includeMistakes ?? this.includeMistakes,
        includeScreenshots: includeScreenshots ?? this.includeScreenshots,
        validateContent: validateContent ?? this.validateContent,
        exportDocx: exportDocx ?? this.exportDocx,
        detail: detail ?? this.detail,
        includeDiagrams: includeDiagrams ?? this.includeDiagrams,
        includeExamples: includeExamples ?? this.includeExamples,
        includeCode: includeCode ?? this.includeCode,
        includeExercises: includeExercises ?? this.includeExercises,
        includeGlossary: includeGlossary ?? this.includeGlossary,
        includeSourceRefs: includeSourceRefs ?? this.includeSourceRefs,
      );

  Map<String, dynamic> guideSettings() => {
    'style': style.name,
    'level': depth.name,
    'detail': detail,
    'includeConcepts': includeConcepts,
    'includeTables': includeTables,
    'includeMistakes': includeMistakes,
    'includeScreenshots': includeScreenshots,
    'validateContent': validateContent,
    'exportDocx': exportDocx,
    'includeDiagrams': includeDiagrams,
    'includeExamples': includeExamples,
    'includeCode': includeCode,
    'includeExercises': includeExercises,
    'includeGlossary': includeGlossary,
    'includeSourceRefs': includeSourceRefs,
  };

  factory DocGenOptions.restore(Map<String, dynamic> data) => DocGenOptions(
    style: DocxStylePreset.values.byName(data['style']),
    depth: ExplanationDepth.values.byName(data['level']),
    detail: data['detail'],
    includeConcepts: data['includeConcepts'],
    includeTables: data['includeTables'],
    includeMistakes: data['includeMistakes'],
    includeScreenshots: data['includeScreenshots'],
    validateContent: data['validateContent'],
    exportDocx: data['exportDocx'],
    includeDiagrams: data['includeDiagrams'],
    includeExamples: data['includeExamples'],
    includeCode: data['includeCode'],
    includeExercises: data['includeExercises'],
    includeGlossary: data['includeGlossary'],
    includeSourceRefs: data['includeSourceRefs'],
  );

  DocGenOptions withPresetDefaults() {
    switch (style) {
      case DocxStylePreset.executiveSummary:
        return copyWith(
          style: style,
          depth: depth,
          includeDiagrams: false,
          includeExamples: false,
          includeCode: false,
          includeExercises: false,
          includeGlossary: false,
          includeSourceRefs: false,
        );
      case DocxStylePreset.actionsAndDecisions:
        return copyWith(
          style: style,
          depth: depth,
          includeDiagrams: false,
          includeExamples: false,
          includeCode: false,
          includeExercises: false,
          includeGlossary: false,
          includeSourceRefs: includeSourceRefs,
        );
      case DocxStylePreset.standardSummary:
        return copyWith(
          style: style,
          depth: depth,
          publicImageTerms: publicImageTerms,
          includeDiagrams: includeDiagrams,
          includeExamples: includeExamples,
          includeCode: false,
          includeExercises: false,
          includeGlossary: false,
          includeSourceRefs: false,
        );
      case DocxStylePreset.completeLearning:
      case DocxStylePreset.visualGuide:
      case DocxStylePreset.detailedNotes:
      case DocxStylePreset.technicalGuide:
        return this;
    }
  }
}

class BeforeAfterTable {
  const BeforeAfterTable({
    this.title = 'Before and After Transformation',
    this.operationLabel = 'Transform',
    this.beforeTitle = 'Before (Input)',
    this.beforeHeaders = const [],
    this.beforeRows = const [],
    this.afterTitle = 'After (Output)',
    this.afterHeaders = const [],
    this.afterRows = const [],
  });

  final String title;
  final String operationLabel;
  final String beforeTitle;
  final List<String> beforeHeaders;
  final List<List<String>> beforeRows;
  final String afterTitle;
  final List<String> afterHeaders;
  final List<List<String>> afterRows;

  Map<String, dynamic> toJson() => {
        'title': title,
        'operationLabel': operationLabel,
        'beforeTitle': beforeTitle,
        'beforeHeaders': beforeHeaders,
        'beforeRows': beforeRows,
        'afterTitle': afterTitle,
        'afterHeaders': afterHeaders,
        'afterRows': afterRows,
      };

  factory BeforeAfterTable.fromJson(Map<String, dynamic> json) {
    List<List<String>> parseRows(dynamic raw) => (raw as List<dynamic>? ?? [])
        .whereType<List<dynamic>>()
        .map((r) => r.map((c) => c.toString()).toList())
        .toList();
    return BeforeAfterTable(
      title: json['title'] as String? ?? 'Before and After Transformation',
      operationLabel: json['operationLabel'] as String? ?? 'Transform',
      beforeTitle: json['beforeTitle'] as String? ?? 'Before (Input)',
      beforeHeaders: (json['beforeHeaders'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      beforeRows: parseRows(json['beforeRows']),
      afterTitle: json['afterTitle'] as String? ?? 'After (Output)',
      afterHeaders: (json['afterHeaders'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      afterRows: parseRows(json['afterRows']),
    );
  }
}

class DiagramNode {
  const DiagramNode({
    required this.id,
    required this.label,
    this.sublabel = '',
    this.role = 'step',
  });

  final String id;
  final String label;
  final String sublabel;
  final String role;

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'sublabel': sublabel,
        'role': role,
      };

  factory DiagramNode.fromJson(Map<String, dynamic> json) => DiagramNode(
        id: json['id'] as String? ?? 'n1',
        label: json['label'] as String? ?? 'Step',
        sublabel: json['sublabel'] as String? ?? '',
        role: json['role'] as String? ?? 'step',
      );
}

class DiagramEdge {
  const DiagramEdge({
    required this.src,
    required this.dst,
    this.label = '',
  });

  final String src;
  final String dst;
  final String label;

  Map<String, dynamic> toJson() => {
        'src': src,
        'dst': dst,
        'label': label,
      };

  factory DiagramEdge.fromJson(Map<String, dynamic> json) => DiagramEdge(
        src: json['src'] as String? ?? '',
        dst: json['dst'] as String? ?? '',
        label: json['label'] as String? ?? '',
      );
}

class ChartBar {
  const ChartBar({
    required this.label,
    required this.value,
    this.unit = '',
  });

  final String label;
  final double value;
  final String unit;

  Map<String, dynamic> toJson() => {
        'label': label,
        'value': value,
        'unit': unit,
      };

  factory ChartBar.fromJson(Map<String, dynamic> json) => ChartBar(
        label: json['label'] as String? ?? '',
        value: (json['value'] as num?)?.toDouble() ?? 0.0,
        unit: json['unit'] as String? ?? '',
      );
}

class DiagramSpec {
  const DiagramSpec({
    this.diagramType = 'pipeline',
    this.title = '',
    this.caption = '',
    this.nodes = const [],
    this.edges = const [],
    this.bars = const [],
    this.beforeAfter,
  });

  final String diagramType;
  final String title;
  final String caption;
  final List<DiagramNode> nodes;
  final List<DiagramEdge> edges;
  final List<ChartBar> bars;
  final BeforeAfterTable? beforeAfter;

  Map<String, dynamic> toJson() => {
        'diagramType': diagramType,
        'title': title,
        'caption': caption,
        'nodes': nodes.map((e) => e.toJson()).toList(),
        'edges': edges.map((e) => e.toJson()).toList(),
        'bars': bars.map((e) => e.toJson()).toList(),
        if (beforeAfter != null) 'beforeAfter': beforeAfter!.toJson(),
      };

  factory DiagramSpec.fromJson(Map<String, dynamic> json) => DiagramSpec(
        diagramType: json['diagramType'] as String? ?? 'pipeline',
        title: json['title'] as String? ?? '',
        caption: json['caption'] as String? ?? '',
        nodes: (json['nodes'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(DiagramNode.fromJson)
            .toList(),
        edges: (json['edges'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(DiagramEdge.fromJson)
            .toList(),
        bars: (json['bars'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(ChartBar.fromJson)
            .toList(),
        beforeAfter: json['beforeAfter'] is Map<String, dynamic>
            ? BeforeAfterTable.fromJson(
                json['beforeAfter'] as Map<String, dynamic>,
              )
            : null,
      );
}

class CodeExampleSpec {
  const CodeExampleSpec({
    required this.title,
    required this.language,
    required this.code,
    required this.purpose,
    this.lineExplanations = const [],
    this.inputsDescription = '',
    this.outputsDescription = '',
    this.dependenciesNotes = '',
    this.commonErrors = const [],
  });

  final String title;
  final String language;
  final String code;
  final String purpose;
  final List<String> lineExplanations;
  final String inputsDescription;
  final String outputsDescription;
  final String dependenciesNotes;
  final List<String> commonErrors;

  Map<String, dynamic> toJson() => {
        'title': title,
        'language': language,
        'code': code,
        'purpose': purpose,
        'lineExplanations': lineExplanations,
        'inputsDescription': inputsDescription,
        'outputsDescription': outputsDescription,
        'dependenciesNotes': dependenciesNotes,
        'commonErrors': commonErrors,
      };

  factory CodeExampleSpec.fromJson(Map<String, dynamic> json) =>
      CodeExampleSpec(
        title: json['title'] as String? ?? 'Example Snippet',
        language: json['language'] as String? ?? 'code',
        code: json['code'] as String? ?? '',
        purpose: json['purpose'] as String? ?? '',
        lineExplanations: (json['lineExplanations'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        inputsDescription: json['inputsDescription'] as String? ?? '',
        outputsDescription: json['outputsDescription'] as String? ?? '',
        dependenciesNotes: json['dependenciesNotes'] as String? ?? '',
        commonErrors: (json['commonErrors'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
      );
}

class ActionItemEntry {
  const ActionItemEntry({
    required this.task,
    this.owner = 'Unassigned',
    this.deadline = 'Not specified',
    this.status = 'Open',
  });

  final String task;
  final String owner;
  final String deadline;
  final String status;

  Map<String, dynamic> toJson() => {
        'task': task,
        'owner': owner,
        'deadline': deadline,
        'status': status,
      };

  factory ActionItemEntry.fromJson(Map<String, dynamic> json) =>
      ActionItemEntry(
        task: json['task'] as String? ?? '',
        owner: json['owner'] as String? ?? 'Unassigned',
        deadline: json['deadline'] as String? ?? 'Not specified',
        status: json['status'] as String? ?? 'Open',
      );
}

class GlossaryEntry {
  const GlossaryEntry({
    required this.term,
    required this.definition,
    this.context = '',
  });

  final String term;
  final String definition;
  final String context;

  Map<String, dynamic> toJson() => {
        'term': term,
        'definition': definition,
        'context': context,
      };

  factory GlossaryEntry.fromJson(Map<String, dynamic> json) => GlossaryEntry(
        term: json['term'] as String? ?? '',
        definition: json['definition'] as String? ?? '',
        context: json['context'] as String? ?? '',
      );
}

class QAItem {
  const QAItem({
    required this.question,
    required this.answer,
    this.topic = '',
  });

  final String question;
  final String answer;
  final String topic;

  Map<String, dynamic> toJson() => {
        'question': question,
        'answer': answer,
        'topic': topic,
      };

  factory QAItem.fromJson(Map<String, dynamic> json) => QAItem(
        question: json['question'] as String? ?? '',
        answer: json['answer'] as String? ?? '',
        topic: json['topic'] as String? ?? '',
      );
}

class SpeakerProfile {
  SpeakerProfile({
    required this.speakerId,
    required this.defaultLabel,
    this.customName = '',
    this.colorArgb = 0xFF818CF8,
  });

  final String speakerId;
  final String defaultLabel;
  String customName;
  final int colorArgb;

  String get displayName {
    final clean = customName.trim();
    return clean.isNotEmpty ? clean : defaultLabel;
  }

  SpeakerProfile copyWith({String? customName}) => SpeakerProfile(
        speakerId: speakerId,
        defaultLabel: defaultLabel,
        customName: customName ?? this.customName,
        colorArgb: colorArgb,
      );

  Map<String, dynamic> toJson() => {
        'speakerId': speakerId,
        'defaultLabel': defaultLabel,
        'customName': customName,
        'colorArgb': colorArgb,
      };

  factory SpeakerProfile.fromJson(Map<String, dynamic> json) {
    return SpeakerProfile(
      speakerId: json['speakerId'] as String? ?? 'spk_1',
      defaultLabel: json['defaultLabel'] as String? ?? 'Person 1',
      customName: json['customName'] as String? ?? '',
      colorArgb: json['colorArgb'] as int? ?? 0xFF818CF8,
    );
  }
}

int _nextSegUid = 0;

String _newSegmentId(DateTime ts) {
  _nextSegUid++;
  return '${ts.microsecondsSinceEpoch}_$_nextSegUid';
}

class TranscriptSegment {
  TranscriptSegment({
    required this.timestamp,
    required this.source,
    required this.text,
    this.speakerId = 'spk_1',
    String speakerLabel = '',
    this.confidence = 1.0,
    String? segmentId,
    this.offsetSeconds,
    this.originalText,
  })  : _explicitSpeakerLabel = speakerLabel,
        segmentId = (segmentId != null && segmentId.isNotEmpty)
            ? segmentId
            : _newSegmentId(timestamp);

  final DateTime timestamp;
  final String source; // 'mic' | 'system' | 'file' | 'video'
  final String text;
  String speakerId;
  String _explicitSpeakerLabel;
  double confidence;
  final String segmentId;
  final double? offsetSeconds;
  final String? originalText;

  String get clockLabel {
    if (offsetSeconds != null && offsetSeconds! >= 0) {
      final total = offsetSeconds!.round();
      final h = total ~/ 3600;
      final m = (total % 3600) ~/ 60;
      final s = total % 60;
      final mm = m.toString().padLeft(2, '0');
      final ss = s.toString().padLeft(2, '0');
      if (h > 0) {
        return '${h.toString().padLeft(2, '0')}:$mm:$ss';
      }
      return '$mm:$ss';
    }
    final hh = timestamp.hour.toString().padLeft(2, '0');
    final mm = timestamp.minute.toString().padLeft(2, '0');
    final ss = timestamp.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  String get speakerLabel {
    if (_explicitSpeakerLabel.isNotEmpty) return _explicitSpeakerLabel;
    if (source == 'video') return '';
    if (speakerId == uncertainSpeakerId) return 'Uncertain';
    if (source == 'mic' && speakerId == 'spk_1') return 'You (Mic)';
    final parts = speakerId.split('_');
    if (parts.length == 2 && int.tryParse(parts[1]) != null) {
      return 'Person ${parts[1]}';
    }
    return 'Person 1';
  }

  set speakerLabel(String value) {
    _explicitSpeakerLabel = value;
  }

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'source': source,
        'text': text,
        'speakerId': speakerId,
        'speakerLabel': speakerLabel,
        'confidence': confidence,
        'segmentId': segmentId,
        if (originalText != null) 'originalText': originalText,
        if (offsetSeconds != null) 'offsetSeconds': offsetSeconds,
      };

  factory TranscriptSegment.fromJson(Map<String, dynamic> json) {
    final ts =
        DateTime.tryParse(json['timestamp'] as String? ?? '') ?? DateTime.now();
    return TranscriptSegment(
      timestamp: ts,
      source: json['source'] as String? ?? 'mic',
      text: json['text'] as String? ?? '',
      speakerId: json['speakerId'] as String? ?? 'spk_1',
      speakerLabel: json['speakerLabel'] as String? ?? '',
      confidence: (json['confidence'] as num?)?.toDouble() ?? 1.0,
      segmentId: json['segmentId'] as String?,
      originalText: json['originalText'] as String?,
      offsetSeconds: (json['offsetSeconds'] as num?)?.toDouble(),
    );
  }
}

class TopicExplanation {
  const TopicExplanation({
    required this.topic,
    required this.timestampRange,
    required this.simpleMeaning,
    required this.howSpeakerExplained,
    required this.realExample,
    this.workflowSteps = const [],
    this.subtopics = const [],
    this.whyItMatters = '',
    this.expectedResult = '',
    this.beforeAfterTable,
    this.workedTables = const [],
    this.teaching = const {},
    this.realWorldUseCases = const [],
    this.illustrationBrief = '',
    this.technicalCorrections = const [],
    this.commonMistakes = const [],
    this.bestPractices = const [],
    this.keyTakeaway = '',
    this.codeExamples = const [],
    this.meetingFacts = const [],
    this.educationalNotes = const [],
    this.relatedTopics = const [],
    this.diagramSpec,
  });

  final String topic;
  final String timestampRange;
  final String simpleMeaning;
  final String howSpeakerExplained;
  final String realExample;
  final List<String> workflowSteps;
  final List<String> subtopics;
  final String whyItMatters;
  final String expectedResult;
  final BeforeAfterTable? beforeAfterTable;
  final List<Map<String, dynamic>> workedTables;
  final Map<String, dynamic> teaching;
  final List<String> realWorldUseCases;
  final String illustrationBrief;
  final List<String> technicalCorrections;
  final List<String> commonMistakes;
  final List<String> bestPractices;
  final String keyTakeaway;
  final List<CodeExampleSpec> codeExamples;
  final List<String> meetingFacts;
  final List<String> educationalNotes;
  final List<String> relatedTopics;
  final DiagramSpec? diagramSpec;

  Map<String, dynamic> toJson() => {
        'topic': topic,
        'timestampRange': timestampRange,
        'simpleMeaning': simpleMeaning,
        'howSpeakerExplained': howSpeakerExplained,
        'realExample': realExample,
        'workflowSteps': workflowSteps,
        'subtopics': subtopics,
        'whyItMatters': whyItMatters,
        'expectedResult': expectedResult,
        'workedTables': workedTables,
        'teaching': teaching,
        if (beforeAfterTable != null)
          'beforeAfterTable': beforeAfterTable!.toJson(),
        'realWorldUseCases': realWorldUseCases,
        'illustrationBrief': illustrationBrief,
        'technicalCorrections': technicalCorrections,
        'commonMistakes': commonMistakes,
        'bestPractices': bestPractices,
        'keyTakeaway': keyTakeaway,
        'codeExamples': codeExamples.map((e) => e.toJson()).toList(),
        'meetingFacts': meetingFacts,
        'educationalNotes': educationalNotes,
        'relatedTopics': relatedTopics,
        if (diagramSpec != null) 'diagramSpec': diagramSpec!.toJson(),
      };

  factory TopicExplanation.fromJson(Map<String, dynamic> json) =>
      TopicExplanation(
        topic: json['topic'] as String? ?? 'Core Topic',
        timestampRange: json['timestampRange'] as String? ?? '00:00',
        simpleMeaning: json['simpleMeaning'] as String? ?? '',
        howSpeakerExplained: json['howSpeakerExplained'] as String? ?? '',
        realExample: json['realExample'] as String? ?? '',
        workflowSteps: (json['workflowSteps'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        subtopics: (json['subtopics'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        whyItMatters: json['whyItMatters'] as String? ?? '',
        expectedResult: json['expectedResult'] as String? ?? '',
        teaching: json['teaching'] as Map<String, dynamic>? ?? const {},
        workedTables: (json['workedTables'] as List? ?? []).whereType<Map<String, dynamic>>().toList(),
        beforeAfterTable: json['beforeAfterTable'] is Map<String, dynamic>
            ? BeforeAfterTable.fromJson(
                json['beforeAfterTable'] as Map<String, dynamic>,
              )
            : null,
        realWorldUseCases: (json['realWorldUseCases'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        illustrationBrief: json['illustrationBrief'] as String? ?? '',
        technicalCorrections: (json['technicalCorrections'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
        commonMistakes: (json['commonMistakes'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        bestPractices: (json['bestPractices'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        keyTakeaway: json['keyTakeaway'] as String? ?? '',
        codeExamples: (json['codeExamples'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(CodeExampleSpec.fromJson)
            .toList(),
        meetingFacts: (json['meetingFacts'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        educationalNotes: (json['educationalNotes'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        relatedTopics: (json['relatedTopics'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        diagramSpec: json['diagramSpec'] is Map<String, dynamic>
            ? DiagramSpec.fromJson(json['diagramSpec'] as Map<String, dynamic>)
            : null,
      );
}

class MeetingAnalysisResult {
  MeetingAnalysisResult({
    required this.meetingTitle,
    required this.folderSlug,
    required this.executiveSummary,
    required this.topicsDiscussed,
    required this.decisionsMade,
    required this.importantPoints,
    required this.actionItems,
    required this.risksAndBlockers,
    required this.engineUsed,
    this.classOverview = '',
    this.topicExplanations = const [],
    this.domain = 'General Knowledge & Training',
    this.meetingPurpose = '',
    this.targetAudience = 'Learners and Practitioners',
    this.actionItemEntries = const [],
    this.businessRules = const [],
    this.qaItems = const [],
    this.bestPracticesSummary = const [],
    this.learningOutcomes = const [],
    this.practiceExercises = const [],
    this.glossary = const [],
    this.sttRepairs = const [],
    this.uncertainInterpretations = const [],
    this.codeRelevant = false,
    this.docStyle = DocxStylePreset.visualGuide,
    this.explanationDepth = ExplanationDepth.beginner,
  });

  final String meetingTitle;
  final String folderSlug;
  final String executiveSummary;
  final List<String> topicsDiscussed;
  final List<String> decisionsMade;
  final List<String> importantPoints;
  final List<String> actionItems;
  final List<String> risksAndBlockers;
  final String engineUsed;
  final String classOverview;
  final List<TopicExplanation> topicExplanations;
  final String domain;
  final String meetingPurpose;
  final String targetAudience;
  final List<ActionItemEntry> actionItemEntries;
  final List<String> businessRules;
  final List<QAItem> qaItems;
  final List<String> bestPracticesSummary;
  final List<String> learningOutcomes;
  final List<String> practiceExercises;
  final List<GlossaryEntry> glossary;
  final List<String> sttRepairs;
  final List<String> uncertainInterpretations;
  final bool codeRelevant;
  final DocxStylePreset docStyle;
  final ExplanationDepth explanationDepth;

  Map<String, dynamic> toJson() => {
        'meetingTitle': meetingTitle,
        'folderSlug': folderSlug,
        'executiveSummary': executiveSummary,
        'topicsDiscussed': topicsDiscussed,
        'decisionsMade': decisionsMade,
        'importantPoints': importantPoints,
        'actionItems': actionItems,
        'risksAndBlockers': risksAndBlockers,
        'engineUsed': engineUsed,
        'classOverview': classOverview,
        'topicExplanations': topicExplanations.map((e) => e.toJson()).toList(),
        'domain': domain,
        'meetingPurpose': meetingPurpose,
        'targetAudience': targetAudience,
        'actionItemEntries': actionItemEntries.map((e) => e.toJson()).toList(),
        'businessRules': businessRules,
        'qaItems': qaItems.map((e) => e.toJson()).toList(),
        'bestPracticesSummary': bestPracticesSummary,
        'learningOutcomes': learningOutcomes,
        'practiceExercises': practiceExercises,
        'glossary': glossary.map((e) => e.toJson()).toList(),
        'sttRepairs': sttRepairs,
        'uncertainInterpretations': uncertainInterpretations,
        'codeRelevant': codeRelevant,
        'docStyle': docStyle.name,
        'explanationDepth': explanationDepth.name,
      };

  factory MeetingAnalysisResult.fromJson(Map<String, dynamic> json) =>
      MeetingAnalysisResult(
        meetingTitle: json['meetingTitle'] as String? ?? 'Meeting Notes',
        folderSlug: json['folderSlug'] as String? ?? 'Meeting_Notes',
        executiveSummary: json['executiveSummary'] as String? ?? '',
        topicsDiscussed: (json['topicsDiscussed'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        decisionsMade: (json['decisionsMade'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        importantPoints: (json['importantPoints'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        actionItems: (json['actionItems'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        risksAndBlockers: (json['risksAndBlockers'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        engineUsed: json['engineUsed'] as String? ?? 'Offline ML',
        classOverview: json['classOverview'] as String? ?? '',
        topicExplanations: (json['topicExplanations'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(TopicExplanation.fromJson)
            .toList(),
        domain: json['domain'] as String? ?? 'General Knowledge & Training',
        meetingPurpose: json['meetingPurpose'] as String? ?? '',
        targetAudience:
            json['targetAudience'] as String? ?? 'Learners and Practitioners',
        actionItemEntries: (json['actionItemEntries'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(ActionItemEntry.fromJson)
            .toList(),
        businessRules: (json['businessRules'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        qaItems: (json['qaItems'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(QAItem.fromJson)
            .toList(),
        bestPracticesSummary:
            (json['bestPracticesSummary'] as List<dynamic>? ?? [])
                .map((e) => e.toString())
                .toList(),
        learningOutcomes: (json['learningOutcomes'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        practiceExercises: (json['practiceExercises'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        glossary: (json['glossary'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(GlossaryEntry.fromJson)
            .toList(),
        sttRepairs: (json['sttRepairs'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        uncertainInterpretations:
            (json['uncertainInterpretations'] as List<dynamic>? ?? [])
                .map((e) => e.toString())
                .toList(),
        codeRelevant: json['codeRelevant'] as bool? ?? false,
        docStyle: DocxStylePreset.values.firstWhere(
          (e) => e.name == json['docStyle'],
          orElse: () => DocxStylePreset.visualGuide,
        ),
        explanationDepth: ExplanationDepth.values.firstWhere(
          (e) => e.name == json['explanationDepth'],
          orElse: () => ExplanationDepth.beginner,
        ),
      );
}

class MeetingRecord {
  MeetingRecord({
    required this.id,
    required this.title,
    required this.folderPath,
    required this.folderName,
    required this.startedAt,
    required this.endedAt,
    required this.durationSeconds,
    required this.engineUsed,
    required this.segmentCount,
    required this.fullNotesPath,
    required this.summaryPath,
    required this.highlightsPath,
    this.explanationPath = '',
    this.noteMode = 'meeting',
    this.audioWavPath,
    this.segments = const [],
    this.speakers = const {},
  });

  final String id;
  final String title;
  final String folderPath;
  final String folderName;
  final DateTime startedAt;
  final DateTime endedAt;
  final int durationSeconds;
  final String engineUsed;
  final int segmentCount;
  final String fullNotesPath;
  final String summaryPath;
  final String highlightsPath;
  final String explanationPath;
  final String noteMode;
  final String? audioWavPath;
  final List<TranscriptSegment> segments;
  final Map<String, SpeakerProfile> speakers;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'folderPath': folderPath,
        'folderName': folderName,
        'startedAt': startedAt.toIso8601String(),
        'endedAt': endedAt.toIso8601String(),
        'durationSeconds': durationSeconds,
        'engineUsed': engineUsed,
        'segmentCount': segmentCount,
        'fullNotesPath': fullNotesPath,
        'summaryPath': summaryPath,
        'highlightsPath': highlightsPath,
        'explanationPath': explanationPath,
        'noteMode': noteMode,
        'audioWavPath': audioWavPath,
        'segments': segments.map((s) => s.toJson()).toList(),
        'speakers': {
          for (final e in speakers.entries) e.key: e.value.toJson(),
        },
      };

  factory MeetingRecord.fromJson(Map<String, dynamic> json) {
    final segList = (json['segments'] as List<dynamic>? ?? [])
        .map((e) => TranscriptSegment.fromJson(e as Map<String, dynamic>))
        .toList();
    final rawSpk = json['speakers'] as Map<String, dynamic>? ?? {};
    final spkMap = <String, SpeakerProfile>{};
    for (final e in rawSpk.entries) {
      if (e.value is Map<String, dynamic>) {
        spkMap[e.key] = SpeakerProfile.fromJson(e.value as Map<String, dynamic>);
      }
    }
    return MeetingRecord(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? 'Untitled Meeting',
      folderPath: json['folderPath'] as String? ?? '',
      folderName: json['folderName'] as String? ?? '',
      startedAt: DateTime.tryParse(json['startedAt'] as String? ?? '') ??
          DateTime.now(),
      endedAt: DateTime.tryParse(json['endedAt'] as String? ?? '') ??
          DateTime.now(),
      durationSeconds: json['durationSeconds'] as int? ?? 0,
      engineUsed: json['engineUsed'] as String? ?? 'Offline ML',
      segmentCount: json['segmentCount'] as int? ?? segList.length,
      fullNotesPath: json['fullNotesPath'] as String? ?? '',
      summaryPath: json['summaryPath'] as String? ?? '',
      highlightsPath: json['highlightsPath'] as String? ?? '',
      explanationPath: json['explanationPath'] as String? ?? '',
      noteMode: json['noteMode'] as String? ?? 'meeting',
      audioWavPath: json['audioWavPath'] as String?,
      segments: segList,
      speakers: spkMap,
    );
  }
}

class EchoNoteSettings {
  EchoNoteSettings({
    this.noteMode = AppMode.meeting,
    this.captureMic = true,
    this.captureSystemAudio = true,
    this.autoDetectMeetings = false,
    this.saveAudioBackup = false,
    this.hideToTrayOnClose = true,
    this.customMeetingsRoot = '',
    this.customModelsRoot = '',
    this.asrPreset = AsrModelPreset.parakeetTdtV2,
    this.useGroqSttBoost = false,
    this.enableSpeakerDiarization = true,
    this.localLlmPreset = LocalLlmPreset.qwen3FourB,
    this.llmBackend = LlmBackendMode.auto,
    this.ollamaUrl = 'http://localhost:11434',
    this.ollamaModel = 'llama3.2:latest',
    this.nvidiaApiKey = '',
    this.nvidiaModel = 'nvidia/nemotron-3-ultra-550b-a55b',
    this.geminiApiKey = '',
    this.geminiModel = 'gemini-2.5-flash',
    this.groqApiKey = '',
    this.groqModel = 'llama-3.3-70b-versatile',
    this.hiddenMeetingFolders = const [],
    this.docStyle = DocxStylePreset.visualGuide,
    this.explanationDepth = ExplanationDepth.beginner,
    this.outputs = const ['full', 'explanation'],
    this.publicImageTerms = '',
    this.docIncludeConcepts = true,
    this.docIncludeTables = true,
    this.docIncludeMistakes = true,
    this.docIncludeScreenshots = true,
    this.docValidateContent = true,
    this.docExportDocx = false,
    this.docDetail = 'Comprehensive',
    this.docIncludeDiagrams = true,
    this.docIncludeExamples = true,
    this.docIncludeCode = true,
    this.docIncludeExercises = false,
    this.docIncludeGlossary = false,
    this.docIncludeSourceRefs = true,
  });

  final AppMode noteMode;
  final bool captureMic;
  final bool captureSystemAudio;
  final bool autoDetectMeetings;
  final bool saveAudioBackup;
  final bool hideToTrayOnClose;
  final String customMeetingsRoot;
  final String customModelsRoot;
  final AsrModelPreset asrPreset;
  final bool useGroqSttBoost;
  final bool enableSpeakerDiarization;
  final LocalLlmPreset localLlmPreset;
  final LlmBackendMode llmBackend;
  final String ollamaUrl;
  final String ollamaModel;
  final String nvidiaApiKey;
  final String nvidiaModel;
  final String geminiApiKey;
  final String geminiModel;
  final String groqApiKey;
  final String groqModel;
  final List<String> hiddenMeetingFolders;
  final DocxStylePreset docStyle;
  final ExplanationDepth explanationDepth;
  final List<String> outputs;
  final String publicImageTerms;
  final bool docIncludeConcepts;
  final bool docIncludeTables;
  final bool docIncludeMistakes;
  final bool docIncludeScreenshots;
  final bool docValidateContent;
  final bool docExportDocx;
  final String docDetail;
  final bool docIncludeDiagrams;
  final bool docIncludeExamples;
  final bool docIncludeCode;
  final bool docIncludeExercises;
  final bool docIncludeGlossary;
  final bool docIncludeSourceRefs;

  DocGenOptions buildDocOptions() => DocGenOptions(
        style: docStyle,
        depth: explanationDepth,
        publicImageTerms: publicImageTerms,
        includeConcepts: docIncludeConcepts,
        includeTables: docIncludeTables,
        includeMistakes: docIncludeMistakes,
        includeScreenshots: docIncludeScreenshots,
        validateContent: docValidateContent,
        exportDocx: docExportDocx,
        detail: docDetail,
        includeDiagrams: docIncludeDiagrams,
        includeExamples: docIncludeExamples,
        includeCode: docIncludeCode,
        includeExercises: docIncludeExercises,
        includeGlossary: docIncludeGlossary,
        includeSourceRefs: docIncludeSourceRefs,
      );

  AudioCaptureMode get audioCaptureMode {
    if (captureSystemAudio && captureMic) {
      return AudioCaptureMode.systemAndMic;
    }
    if (captureSystemAudio) {
      return AudioCaptureMode.systemOnly;
    }
    if (captureMic) {
      return AudioCaptureMode.micOnly;
    }
    return AudioCaptureMode.systemOnly;
  }

  EchoNoteSettings withAudioCaptureMode(AudioCaptureMode mode) {
    switch (mode) {
      case AudioCaptureMode.systemOnly:
        return copyWith(captureMic: false, captureSystemAudio: true);
      case AudioCaptureMode.systemAndMic:
        return copyWith(captureMic: true, captureSystemAudio: true);
      case AudioCaptureMode.micOnly:
        return copyWith(captureMic: true, captureSystemAudio: false);
    }
  }

  EchoNoteSettings copyWith({
    AppMode? noteMode,
    bool? captureMic,
    bool? captureSystemAudio,
    bool? autoDetectMeetings,
    bool? saveAudioBackup,
    bool? hideToTrayOnClose,
    String? customMeetingsRoot,
    String? customModelsRoot,
    AsrModelPreset? asrPreset,
    bool? useGroqSttBoost,
    bool? enableSpeakerDiarization,
    LocalLlmPreset? localLlmPreset,
    LlmBackendMode? llmBackend,
    String? ollamaUrl,
    String? ollamaModel,
    String? nvidiaApiKey,
    String? nvidiaModel,
    String? geminiApiKey,
    String? geminiModel,
    String? groqApiKey,
    String? groqModel,
    List<String>? hiddenMeetingFolders,
    DocxStylePreset? docStyle,
    ExplanationDepth? explanationDepth,
    List<String>? outputs,
    String? publicImageTerms,
    bool? docIncludeConcepts,
    bool? docIncludeTables,
    bool? docIncludeMistakes,
    bool? docIncludeScreenshots,
    bool? docValidateContent,
    bool? docExportDocx,
    String? docDetail,
    bool? docIncludeDiagrams,
    bool? docIncludeExamples,
    bool? docIncludeCode,
    bool? docIncludeExercises,
    bool? docIncludeGlossary,
    bool? docIncludeSourceRefs,
  }) {
    return EchoNoteSettings(
      noteMode: noteMode ?? this.noteMode,
      captureMic: captureMic ?? this.captureMic,
      captureSystemAudio: captureSystemAudio ?? this.captureSystemAudio,
      autoDetectMeetings: autoDetectMeetings ?? this.autoDetectMeetings,
      saveAudioBackup: saveAudioBackup ?? this.saveAudioBackup,
      hideToTrayOnClose: hideToTrayOnClose ?? this.hideToTrayOnClose,
      customMeetingsRoot: customMeetingsRoot ?? this.customMeetingsRoot,
      customModelsRoot: customModelsRoot ?? this.customModelsRoot,
      asrPreset: asrPreset ?? this.asrPreset,
      useGroqSttBoost: useGroqSttBoost ?? this.useGroqSttBoost,
      enableSpeakerDiarization:
          enableSpeakerDiarization ?? this.enableSpeakerDiarization,
      localLlmPreset: localLlmPreset ?? this.localLlmPreset,
      llmBackend: llmBackend ?? this.llmBackend,
      ollamaUrl: ollamaUrl ?? this.ollamaUrl,
      ollamaModel: ollamaModel ?? this.ollamaModel,
      nvidiaApiKey: nvidiaApiKey ?? this.nvidiaApiKey,
      nvidiaModel: nvidiaModel ?? this.nvidiaModel,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
      geminiModel: geminiModel ?? this.geminiModel,
      groqApiKey: groqApiKey ?? this.groqApiKey,
      groqModel: groqModel ?? this.groqModel,
      hiddenMeetingFolders: hiddenMeetingFolders ?? this.hiddenMeetingFolders,
      docStyle: docStyle ?? this.docStyle,
      explanationDepth: explanationDepth ?? this.explanationDepth,
      outputs: outputs ?? this.outputs,
      publicImageTerms: publicImageTerms ?? this.publicImageTerms,
      docIncludeConcepts: docIncludeConcepts ?? this.docIncludeConcepts,
      docIncludeTables: docIncludeTables ?? this.docIncludeTables,
      docIncludeMistakes: docIncludeMistakes ?? this.docIncludeMistakes,
      docIncludeScreenshots: docIncludeScreenshots ?? this.docIncludeScreenshots,
      docValidateContent: docValidateContent ?? this.docValidateContent,
      docExportDocx: docExportDocx ?? this.docExportDocx,
      docDetail: docDetail ?? this.docDetail,
      docIncludeDiagrams: docIncludeDiagrams ?? this.docIncludeDiagrams,
      docIncludeExamples: docIncludeExamples ?? this.docIncludeExamples,
      docIncludeCode: docIncludeCode ?? this.docIncludeCode,
      docIncludeExercises: docIncludeExercises ?? this.docIncludeExercises,
      docIncludeGlossary: docIncludeGlossary ?? this.docIncludeGlossary,
      docIncludeSourceRefs: docIncludeSourceRefs ?? this.docIncludeSourceRefs,
    );
  }

  Map<String, dynamic> toJson() => {
        'noteMode': noteMode.name,
        'captureMic': captureMic,
        'captureSystemAudio': captureSystemAudio,
        'autoDetectMeetings': autoDetectMeetings,
        'saveAudioBackup': saveAudioBackup,
        'hideToTrayOnClose': hideToTrayOnClose,
        'customMeetingsRoot': customMeetingsRoot,
        'customModelsRoot': customModelsRoot,
        'asrPreset': asrPreset.name,
        'useGroqSttBoost': useGroqSttBoost,
        'enableSpeakerDiarization': enableSpeakerDiarization,
        'localLlmPreset': localLlmPreset.name,
        'llmBackend': llmBackend.name,
        'ollamaUrl': ollamaUrl,
        'ollamaModel': ollamaModel,
        'nvidiaApiKey': nvidiaApiKey,
        'nvidiaModel': nvidiaModel,
        'geminiApiKey': geminiApiKey,
        'geminiModel': geminiModel,
        'groqApiKey': groqApiKey,
        'groqModel': groqModel,
        'hiddenMeetingFolders': hiddenMeetingFolders,
        'docStyle': docStyle.name,
        'explanationDepth': explanationDepth.name,
        'outputs': outputs,
        'publicImageTerms': publicImageTerms,
        'docIncludeConcepts': docIncludeConcepts,
        'docIncludeTables': docIncludeTables,
        'docIncludeMistakes': docIncludeMistakes,
        'docIncludeScreenshots': docIncludeScreenshots,
        'docValidateContent': docValidateContent,
        'docExportDocx': docExportDocx,
        'docDetail': docDetail,
        'docIncludeDiagrams': docIncludeDiagrams,
        'docIncludeExamples': docIncludeExamples,
        'docIncludeCode': docIncludeCode,
        'docIncludeExercises': docIncludeExercises,
        'docIncludeGlossary': docIncludeGlossary,
        'docIncludeSourceRefs': docIncludeSourceRefs,
      };

  String toJsonString() => jsonEncode(toJson());

  factory EchoNoteSettings.fromJsonString(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final rawNvidiaModel = (json['nvidiaModel'] as String? ?? '').trim();
    final upgradedNvidiaModel = (rawNvidiaModel.isEmpty ||
            rawNvidiaModel == 'nvidia/llama-3.3-nemotron-super-49b-v1.5')
        ? 'nvidia/nemotron-3-ultra-550b-a55b'
        : rawNvidiaModel;
    final rawLlmPreset = json['localLlmPreset'] as String? ?? '';
    return EchoNoteSettings(
      noteMode: AppMode.values.firstWhere(
        (e) => e.name == json['noteMode'],
        orElse: () => AppMode.meeting,
      ),
      captureMic: json['captureMic'] as bool? ?? true,
      captureSystemAudio: json['captureSystemAudio'] as bool? ?? true,
      autoDetectMeetings: json['autoDetectMeetings'] as bool? ?? false,
      saveAudioBackup: json['saveAudioBackup'] as bool? ?? false,
      hideToTrayOnClose: json['hideToTrayOnClose'] as bool? ?? true,
      customMeetingsRoot: json['customMeetingsRoot'] as String? ?? '',
      customModelsRoot: json['customModelsRoot'] as String? ?? '',
      asrPreset: AsrModelPreset.parakeetTdtV2,
      useGroqSttBoost: json['useGroqSttBoost'] as bool? ?? false,
      enableSpeakerDiarization:
          json['enableSpeakerDiarization'] as bool? ?? true,
      localLlmPreset: rawLlmPreset == 'nemotron4Mini4B'
          ? LocalLlmPreset.nemotron3Nano4B
          : LocalLlmPreset.values.firstWhere(
              (e) => e.name == rawLlmPreset,
              orElse: () => LocalLlmPreset.qwen3FourB,
            ),
      llmBackend: LlmBackendMode.values.firstWhere(
        (e) => e.name == json['llmBackend'],
        orElse: () => LlmBackendMode.auto,
      ),
      ollamaUrl: json['ollamaUrl'] as String? ?? 'http://localhost:11434',
      ollamaModel: json['ollamaModel'] as String? ?? 'llama3.2:latest',
      nvidiaApiKey: json['nvidiaApiKey'] as String? ?? '',
      nvidiaModel: upgradedNvidiaModel,
      geminiApiKey: json['geminiApiKey'] as String? ?? '',
      geminiModel: json['geminiModel'] as String? ?? 'gemini-2.5-flash',
      groqApiKey: json['groqApiKey'] as String? ?? '',
      groqModel: json['groqModel'] as String? ?? 'llama-3.3-70b-versatile',
      hiddenMeetingFolders: (json['hiddenMeetingFolders'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      docStyle: DocxStylePreset.values.firstWhere(
        (e) => e.name == json['docStyle'],
        orElse: () => DocxStylePreset.visualGuide,
      ),
      explanationDepth: ExplanationDepth.values.firstWhere(
        (e) => e.name == json['explanationDepth'],
        orElse: () => ExplanationDepth.beginner,
      ),
      outputs: (json['outputs'] as List?)?.whereType<String>().toList() ?? const ['full', 'explanation'],
      publicImageTerms: json['publicImageTerms'] as String? ?? '',
      docIncludeConcepts: json['docIncludeConcepts'] as bool? ?? true,
      docIncludeTables: json['docIncludeTables'] as bool? ?? true,
      docIncludeMistakes: json['docIncludeMistakes'] as bool? ?? true,
      docIncludeScreenshots: json['docIncludeScreenshots'] as bool? ?? true,
      docValidateContent: json['docValidateContent'] as bool? ?? true,
      docExportDocx: json['docExportDocx'] as bool? ?? false,
      docDetail: json['docDetail'] as String? ?? 'Comprehensive',
      docIncludeDiagrams: json['docIncludeDiagrams'] as bool? ?? true,
      docIncludeExamples: json['docIncludeExamples'] as bool? ?? true,
      docIncludeCode: json['docIncludeCode'] as bool? ?? true,
      docIncludeExercises: json['docIncludeExercises'] as bool? ?? false,
      docIncludeGlossary: json['docIncludeGlossary'] as bool? ?? false,
      docIncludeSourceRefs: json['docIncludeSourceRefs'] as bool? ?? true,
    );
  }
}
