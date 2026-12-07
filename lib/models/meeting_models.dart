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
  nemotron3Nano4B,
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
  });

  final String topic;
  final String timestampRange;
  final String simpleMeaning;
  final String howSpeakerExplained;
  final String realExample;
  final List<String> workflowSteps;

  Map<String, dynamic> toJson() => {
        'topic': topic,
        'timestampRange': timestampRange,
        'simpleMeaning': simpleMeaning,
        'howSpeakerExplained': howSpeakerExplained,
        'realExample': realExample,
        'workflowSteps': workflowSteps,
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
    this.localLlmPreset = LocalLlmPreset.nemotron3Nano4B,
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
              orElse: () => LocalLlmPreset.nemotron3Nano4B,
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
    );
  }
}
