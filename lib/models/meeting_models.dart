import 'dart:convert';

enum LlmBackendMode {
  auto, // Ollama -> On-Device GGUF LLM -> Optional Free API -> Offline ML
  onDeviceLlm,
  ollama,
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
  qwen25HalfB,
  qwen25OneHalfB,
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

class TranscriptSegment {
  TranscriptSegment({
    required this.timestamp,
    required this.source,
    required this.text,
  });

  final DateTime timestamp;
  final String source; // 'mic' | 'system' | 'file'
  final String text;

  String get speakerLabel {
    switch (source) {
      case 'system':
        return 'Meeting Audio';
      case 'mic':
        return 'You (Mic)';
      case 'file':
        return 'Audio File';
      default:
        return 'Speaker';
    }
  }

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'source': source,
        'text': text,
      };

  factory TranscriptSegment.fromJson(Map<String, dynamic> json) {
    return TranscriptSegment(
      timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ??
          DateTime.now(),
      source: json['source'] as String? ?? 'mic',
      text: json['text'] as String? ?? '',
    );
  }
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
    this.audioWavPath,
    this.segments = const [],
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
  final String? audioWavPath;
  final List<TranscriptSegment> segments;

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
        'audioWavPath': audioWavPath,
        'segments': segments.map((s) => s.toJson()).toList(),
      };

  factory MeetingRecord.fromJson(Map<String, dynamic> json) {
    final segList = (json['segments'] as List<dynamic>? ?? [])
        .map((e) => TranscriptSegment.fromJson(e as Map<String, dynamic>))
        .toList();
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
      audioWavPath: json['audioWavPath'] as String?,
      segments: segList,
    );
  }
}

class EchoNoteSettings {
  EchoNoteSettings({
    this.captureMic = true,
    this.captureSystemAudio = true,
    this.autoDetectMeetings = false,
    this.saveAudioBackup = false,
    this.hideToTrayOnClose = true,
    this.customMeetingsRoot = '',
    this.asrPreset = AsrModelPreset.parakeetTdtV2,
    this.useGroqSttBoost = false,
    this.localLlmPreset = LocalLlmPreset.qwen25HalfB,
    this.llmBackend = LlmBackendMode.auto,
    this.ollamaUrl = 'http://localhost:11434',
    this.ollamaModel = 'llama3.2:latest',
    this.geminiApiKey = '',
    this.geminiModel = 'gemini-2.5-flash',
    this.groqApiKey = '',
    this.groqModel = 'llama-3.3-70b-versatile',
  });

  final bool captureMic;
  final bool captureSystemAudio;
  final bool autoDetectMeetings;
  final bool saveAudioBackup;
  final bool hideToTrayOnClose;
  final String customMeetingsRoot;
  final AsrModelPreset asrPreset;
  final bool useGroqSttBoost;
  final LocalLlmPreset localLlmPreset;
  final LlmBackendMode llmBackend;
  final String ollamaUrl;
  final String ollamaModel;
  final String geminiApiKey;
  final String geminiModel;
  final String groqApiKey;
  final String groqModel;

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
    bool? captureMic,
    bool? captureSystemAudio,
    bool? autoDetectMeetings,
    bool? saveAudioBackup,
    bool? hideToTrayOnClose,
    String? customMeetingsRoot,
    AsrModelPreset? asrPreset,
    bool? useGroqSttBoost,
    LocalLlmPreset? localLlmPreset,
    LlmBackendMode? llmBackend,
    String? ollamaUrl,
    String? ollamaModel,
    String? geminiApiKey,
    String? geminiModel,
    String? groqApiKey,
    String? groqModel,
  }) {
    return EchoNoteSettings(
      captureMic: captureMic ?? this.captureMic,
      captureSystemAudio: captureSystemAudio ?? this.captureSystemAudio,
      autoDetectMeetings: autoDetectMeetings ?? this.autoDetectMeetings,
      saveAudioBackup: saveAudioBackup ?? this.saveAudioBackup,
      hideToTrayOnClose: hideToTrayOnClose ?? this.hideToTrayOnClose,
      customMeetingsRoot: customMeetingsRoot ?? this.customMeetingsRoot,
      asrPreset: asrPreset ?? this.asrPreset,
      useGroqSttBoost: useGroqSttBoost ?? this.useGroqSttBoost,
      localLlmPreset: localLlmPreset ?? this.localLlmPreset,
      llmBackend: llmBackend ?? this.llmBackend,
      ollamaUrl: ollamaUrl ?? this.ollamaUrl,
      ollamaModel: ollamaModel ?? this.ollamaModel,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
      geminiModel: geminiModel ?? this.geminiModel,
      groqApiKey: groqApiKey ?? this.groqApiKey,
      groqModel: groqModel ?? this.groqModel,
    );
  }

  Map<String, dynamic> toJson() => {
        'captureMic': captureMic,
        'captureSystemAudio': captureSystemAudio,
        'autoDetectMeetings': autoDetectMeetings,
        'saveAudioBackup': saveAudioBackup,
        'hideToTrayOnClose': hideToTrayOnClose,
        'customMeetingsRoot': customMeetingsRoot,
        'asrPreset': asrPreset.name,
        'useGroqSttBoost': useGroqSttBoost,
        'localLlmPreset': localLlmPreset.name,
        'llmBackend': llmBackend.name,
        'ollamaUrl': ollamaUrl,
        'ollamaModel': ollamaModel,
        'geminiApiKey': geminiApiKey,
        'geminiModel': geminiModel,
        'groqApiKey': groqApiKey,
        'groqModel': groqModel,
      };

  String toJsonString() => jsonEncode(toJson());

  factory EchoNoteSettings.fromJsonString(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return EchoNoteSettings(
      captureMic: json['captureMic'] as bool? ?? true,
      captureSystemAudio: json['captureSystemAudio'] as bool? ?? true,
      autoDetectMeetings: json['autoDetectMeetings'] as bool? ?? false,
      saveAudioBackup: json['saveAudioBackup'] as bool? ?? false,
      hideToTrayOnClose: json['hideToTrayOnClose'] as bool? ?? true,
      customMeetingsRoot: json['customMeetingsRoot'] as String? ?? '',
      asrPreset: AsrModelPreset.values.firstWhere(
        (e) => e.name == json['asrPreset'],
        orElse: () => AsrModelPreset.parakeetTdtV2,
      ),
      useGroqSttBoost: json['useGroqSttBoost'] as bool? ?? false,
      localLlmPreset: LocalLlmPreset.values.firstWhere(
        (e) => e.name == json['localLlmPreset'],
        orElse: () => LocalLlmPreset.qwen25HalfB,
      ),
      llmBackend: LlmBackendMode.values.firstWhere(
        (e) => e.name == json['llmBackend'],
        orElse: () => LlmBackendMode.auto,
      ),
      ollamaUrl: json['ollamaUrl'] as String? ?? 'http://localhost:11434',
      ollamaModel: json['ollamaModel'] as String? ?? 'llama3.2:latest',
      geminiApiKey: json['geminiApiKey'] as String? ?? '',
      geminiModel: json['geminiModel'] as String? ?? 'gemini-2.5-flash',
      groqApiKey: json['groqApiKey'] as String? ?? '',
      groqModel: json['groqModel'] as String? ?? 'llama-3.3-70b-versatile',
    );
  }
}
