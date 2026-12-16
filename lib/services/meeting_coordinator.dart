import 'dart:math' show max;
import 'dart:collection';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/meeting_models.dart';
import 'asr_service.dart';
import 'audio_platform_service.dart';
import 'llm_service.dart';
import 'meeting_storage_service.dart';
import 'model_manager_service.dart';
import 'security_service.dart';

class _DocumentAttempt {
  Directory? folder;
  MeetingAnalysisResult? analysis;
  MeetingRecord? saved;
}

class MeetingCoordinator extends ChangeNotifier {
  MeetingCoordinator({
    AudioPlatformService? platform,
    ModelManagerService? modelManager,
    AsrService? asr,
    LlmService? llm,
    MeetingStorageService? storage,
    SecurityService? security,
    this.autoDownloadMissingModels = true,
    this.forceAutoDownloadInTests = false,
  })  : _platform = platform ?? AudioPlatformService(),
        _modelManager = modelManager ?? ModelManagerService(),
        _asr = asr ?? AsrService(),
        _llm = llm ?? LlmService(),
        _storage = storage ?? MeetingStorageService(),
        _security = security ?? SecurityService();

  static const String _prefsKey = 'echonote_settings_v1';

  final bool autoDownloadMissingModels;
  final bool forceAutoDownloadInTests;

  final AudioPlatformService _platform;
  final ModelManagerService _modelManager;
  final AsrService _asr;
  final LlmService _llm;
  final MeetingStorageService _storage;
  final SecurityService _security;

  EchoNoteSettings _settings = EchoNoteSettings();
  PlatformCapabilities _capabilities = const PlatformCapabilities(
    platform: 'unknown',
    supportsSystemLoopback: false,
    supportsTray: false,
    supportsBackgroundService: true,
  );

  ListenerStatus _status = ListenerStatus.idle;
  ListenerStatus _statusBeforePause = ListenerStatus.listening;
  double _currentRms = 0.0;
  DateTime? _sessionStart;
  DateTime? _activeSegmentStart;
  Duration _accumulatedElapsed = Duration.zero;
  Directory? _draftFolder;
  IOSink? _wavSink;
  int _wavBytesWritten = 0;

  final List<TranscriptSegment> _liveSegments = [];
  List<MeetingRecord> _meetings = [];
  List<String> _ollamaModels = [];
  Map<AsrModelPreset, bool> _presetReadyMap = {};
  Map<LocalLlmPreset, bool> _llmPresetReadyMap = {};

  bool _isDownloadingModel = false;
  double _modelDownloadProgress = 0.0;
  String _modelStatusMessage = '';
  bool _isDownloadingLlm = false;
  double _llmDownloadProgress = 0.0;
  String _llmStatusMessage = '';
  String _statusBanner = '';
  String _meetingsRootPath = '';
  String _modelsRootPath = '';
  int _modelsStorageBytes = 0;

  StreamSubscription<NativeAudioChunk>? _audioSub;
  StreamSubscription<String>? _eventSub;
  Timer? _durationTimer;
  bool _drainingCapture = false;
  Future<void> _chunkQueue = Future.value();

  // Auto-detect state
  int _autoSpeechFrames = 0;
  DateTime? _lastSpeechTime;
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  EchoNoteSettings get settings => _settings;
  PlatformCapabilities get capabilities => _capabilities;
  ListenerStatus get status => _status;
  double get currentRms => _currentRms;
  DateTime? get sessionStart => _sessionStart;
  late final List<TranscriptSegment> liveSegments = UnmodifiableListView(_liveSegments);
  List<MeetingRecord> get meetings => List.unmodifiable(_meetings);
  List<String> get ollamaModels => List.unmodifiable(_ollamaModels);
  Map<AsrModelPreset, bool> get presetReadyMap => Map.unmodifiable(_presetReadyMap);
  Map<LocalLlmPreset, bool> get llmPresetReadyMap =>
      Map.unmodifiable(_llmPresetReadyMap);
  bool get isDownloadingModel => _isDownloadingModel;
  double get modelDownloadProgress => _modelDownloadProgress;
  String get modelStatusMessage => _modelStatusMessage;
  bool get isDownloadingLlm => _isDownloadingLlm;
  double get llmDownloadProgress => _llmDownloadProgress;
  String get llmStatusMessage => _llmStatusMessage;
  bool get isLocalLlmReady =>
      _llmPresetReadyMap.values.any((installed) => installed);
  String get statusBanner => _statusBanner;
  String get meetingsRootPath => _meetingsRootPath;
  String get modelsRootPath => _modelsRootPath;
  String get modelsStorageLabel {
    if (_modelsStorageBytes <= 0) return '0 MB';
    final mb = _modelsStorageBytes / (1024 * 1024);
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(2)} GB';
    }
    return '${mb.toStringAsFixed(0)} MB';
  }
  bool get isAsrLoaded => _asr.isReady;
  Map<String, SpeakerProfile> get liveSpeakerProfiles => _asr.detectedSpeakers;

  MeetingRecord? _pendingSpeakerReview;
  MeetingRecord? consumePendingSpeakerReview() {
    final rec = _pendingSpeakerReview;
    _pendingSpeakerReview = null;
    return rec;
  }

  Duration get elapsedDuration {
    if (_sessionStart == null) return Duration.zero;
    if (_status == ListenerStatus.paused || _activeSegmentStart == null) {
      return _accumulatedElapsed;
    }
    return _accumulatedElapsed +
        DateTime.now().difference(_activeSegmentStart!);
  }

  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefsKey);
    var migratedLegacySecrets = false;
    if (saved != null && saved.isNotEmpty) {
      try {
        _settings = EchoNoteSettings.fromJsonString(saved);
        if (_settings.nvidiaApiKey.isNotEmpty ||
            _settings.geminiApiKey.isNotEmpty ||
            _settings.groqApiKey.isNotEmpty) {
          await _security.saveSecrets({
            'nvidiaApiKey': _settings.nvidiaApiKey,
            'geminiApiKey': _settings.geminiApiKey,
            'groqApiKey': _settings.groqApiKey,
          });
          migratedLegacySecrets = true;
        }
      } catch (_) {}
    }

    final vault = await _security.loadSecrets();
    if (vault.isNotEmpty) {
      _settings = _settings.copyWith(
        nvidiaApiKey: vault['nvidiaApiKey'] ?? _settings.nvidiaApiKey,
        geminiApiKey: vault['geminiApiKey'] ?? _settings.geminiApiKey,
        groqApiKey: vault['groqApiKey'] ?? _settings.groqApiKey,
      );
    }
    if (migratedLegacySecrets) {
      await prefs.setString(
        _prefsKey,
        _settings
            .copyWith(nvidiaApiKey: '', geminiApiKey: '', groqApiKey: '')
            .toJsonString(),
      );
    }

    _capabilities = await _platform.getCapabilities();
    if (!_capabilities.supportsSystemLoopback &&
        (Platform.isIOS || _capabilities.platform == 'ios') &&
        !_settings.captureMic) {
      _settings = _settings.withAudioCaptureMode(AudioCaptureMode.micOnly);
    }
    await _platform.setHideOnClose(_settings.hideToTrayOnClose);

    _modelManager.customModelsRoot = _settings.customModelsRoot;
    final rootDir = await _storage.resolveMeetingsRoot(
      customRoot: _settings.customMeetingsRoot,
    );
    _meetingsRootPath = rootDir.path;

    _eventSub = _platform.controlEvents.listen(_handleNativeControlEvent);

    await refreshModelsStatus();
    await loadSavedAsrModelIfAvailable();
    await refreshOllamaModels();
    await refreshMeetings();
    notifyListeners();

    final inTest = Platform.environment.containsKey('FLUTTER_TEST');
    if (autoDownloadMissingModels && (!inTest || forceAutoDownloadInTests)) {
      unawaited(_autoDownloadMissingModelsInternal());
    }
  }

  Future<void> _autoDownloadMissingModelsInternal() async {
    final asrReady = _presetReadyMap[_settings.asrPreset] ?? false;
    final resolved = await _modelManager.resolveModelPaths(_settings.asrPreset);
    final spkMissing = _settings.enableSpeakerDiarization &&
        (resolved == null ||
            !resolved.speakerModelPath.toLowerCase().contains('titanet_large'));
    if (!asrReady || spkMissing) {
      await downloadSelectedModel(silentErrors: true);
    }

    final llmReady = _llmPresetReadyMap[_settings.localLlmPreset] ?? false;
    if (!llmReady) {
      await downloadSelectedLlmModel(silentErrors: true);
    }
  }

  Future<void> updateSettings(EchoNoteSettings updated) async {
    final rootChanged = updated.customMeetingsRoot != _settings.customMeetingsRoot;
    final modelsRootChanged = updated.customModelsRoot != _settings.customModelsRoot;
    final presetChanged = updated.asrPreset != _settings.asrPreset;
    final keysChanged = updated.nvidiaApiKey != _settings.nvidiaApiKey ||
        updated.geminiApiKey != _settings.geminiApiKey || updated.groqApiKey != _settings.groqApiKey;
    final trayChanged = updated.hideToTrayOnClose != _settings.hideToTrayOnClose;
    _settings = updated;
    notifyListeners();
    _modelManager.customModelsRoot = _settings.customModelsRoot;

    if (keysChanged) {
      await _security.saveSecrets({
        'nvidiaApiKey': updated.nvidiaApiKey,
        'geminiApiKey': updated.geminiApiKey,
        'groqApiKey': updated.groqApiKey,
      });
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      _settings
          .copyWith(nvidiaApiKey: '', geminiApiKey: '', groqApiKey: '')
          .toJsonString(),
    );
    if (trayChanged) await _platform.setHideOnClose(_settings.hideToTrayOnClose);

    if (rootChanged) {
      final rootDir = await _storage.resolveMeetingsRoot(
        customRoot: _settings.customMeetingsRoot,
      );
      _meetingsRootPath = rootDir.path;
      await refreshMeetings();
    }
    if (modelsRootChanged) {
      await refreshModelsStatus();
      await loadSavedAsrModelIfAvailable();
    } else if (presetChanged) {
      await loadSavedAsrModelIfAvailable();
    }
    notifyListeners();
  }

  Future<void> wipeSavedApiKeys() async {
    await _security.wipeSecrets();
    await updateSettings(
      _settings.copyWith(
        nvidiaApiKey: '',
        geminiApiKey: '',
        groqApiKey: '',
      ),
    );
    _statusBanner = 'All saved API keys wiped from encrypted vault.';
    notifyListeners();
  }

  Future<void> setNoteMode(AppMode mode) async {
    if (_status == ListenerStatus.listening ||
        _status == ListenerStatus.paused ||
        _status == ListenerStatus.standbyAutoDetect ||
        _status == ListenerStatus.processingNotes) {
      return;
    }
    var updated = _settings.copyWith(noteMode: mode);
    if (mode == AppMode.video &&
        updated.audioCaptureMode == AudioCaptureMode.systemAndMic &&
        _capabilities.supportsSystemLoopback) {
      updated = updated.withAudioCaptureMode(AudioCaptureMode.systemOnly);
    }
    await updateSettings(updated);
  }

  Future<void> setAudioCaptureMode(AudioCaptureMode mode) async {
    if ((Platform.isIOS || _capabilities.platform == 'ios') &&
        !_capabilities.supportsSystemLoopback &&
        mode == AudioCaptureMode.systemOnly) {
      _statusBanner =
          'iOS blocks recording other apps directly; switched to Microphone Only (or import video/audio files).';
      await updateSettings(_settings.withAudioCaptureMode(AudioCaptureMode.micOnly));
      return;
    }
    await updateSettings(_settings.withAudioCaptureMode(mode));
  }

  Future<void> refreshModelsStatus() async {
    final map = <AsrModelPreset, bool>{};
    for (final preset in AsrModelPreset.values) {
      map[preset] = await _modelManager.isPresetReady(preset);
    }
    _presetReadyMap = map;

    final llmMap = <LocalLlmPreset, bool>{};
    for (final preset in LocalLlmPreset.values) {
      llmMap[preset] = await _modelManager.isLlmPresetReady(preset);
    }
    _llmPresetReadyMap = llmMap;
    try {
      final mRoot = await _modelManager.getModelsRoot();
      _modelsRootPath = mRoot.path;
      _modelsStorageBytes = await _modelManager.getModelsStorageBytes();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> loadSavedAsrModelIfAvailable() async {
    final initialResolved = await _modelManager.resolveModelPaths(_settings.asrPreset);
    if (initialResolved == null) {
      _modelStatusMessage =
          'Offline speech model not downloaded yet. Tap "Download Free Speech Model" in AI & Models.';
      notifyListeners();
      return;
    }
    var resolved = initialResolved;
    try {
      _modelStatusMessage = 'Loading offline speech & speaker ID models...';
      notifyListeners();
      if (_settings.enableSpeakerDiarization &&
          !resolved.speakerModelPath.toLowerCase().contains('titanet_large')) {
        try {
          await _modelManager.ensureSpeakerModel(
            onProgress: (p, msg) {
              _modelStatusMessage = msg;
              notifyListeners();
            },
          );
          resolved =
              await _modelManager.resolveModelPaths(_settings.asrPreset) ?? resolved;
        } catch (_) {}
      }
      await _asr.loadModels(resolved);
      final spec = ModelManagerService.presets[_settings.asrPreset]!;
      final spkTag = _asr.hasNeuralSpeakerModel
          ? ' + TitaNet Speaker ID'
          : ' + Acoustic Speaker ID';
      _modelStatusMessage = '${spec.displayName}$spkTag ready offline';
    } catch (e) {
      _modelStatusMessage = 'Speech model load error: $e';
    }
    notifyListeners();
  }

  Future<void> downloadSelectedModel({bool silentErrors = false}) async {
    if (_isDownloadingModel) return;
    _isDownloadingModel = true;
    _modelDownloadProgress = 0.0;
    _modelStatusMessage = 'Starting free model download...';
    notifyListeners();

    try {
      await _modelManager.downloadPreset(
        _settings.asrPreset,
        onProgress: (p, msg) {
          _modelDownloadProgress = p;
          _modelStatusMessage = msg;
          notifyListeners();
        },
      );
      await refreshModelsStatus();
      await loadSavedAsrModelIfAvailable();
    } catch (e) {
      await refreshModelsStatus();
      _modelStatusMessage = silentErrors
          ? 'Auto-download paused (${formatFriendlyDownloadError(e)})'
          : 'Download failed: ${formatFriendlyDownloadError(e)}';
    } finally {
      _isDownloadingModel = false;
      notifyListeners();
    }
  }

  Future<void> downloadSelectedLlmModel({bool silentErrors = false}) async {
    if (_isDownloadingLlm) return;
    _isDownloadingLlm = true;
    _llmDownloadProgress = 0.0;
    _llmStatusMessage = 'Starting free local LLM download...';
    notifyListeners();

    try {
      await _modelManager.downloadLlmPreset(
        _settings.localLlmPreset,
        onProgress: (p, msg) {
          _llmDownloadProgress = p;
          _llmStatusMessage = msg;
          notifyListeners();
        },
      );
      await refreshModelsStatus();
    } catch (e) {
      await refreshModelsStatus();
      _llmStatusMessage = silentErrors
          ? 'Summarizer auto-download paused (${formatFriendlyDownloadError(e)})'
          : 'LLM download failed: ${formatFriendlyDownloadError(e)}';
    } finally {
      _isDownloadingLlm = false;
      notifyListeners();
    }
  }

  Future<void> uninstallSelectedAsrModel() async {
    if (_isDownloadingModel) return;
    await _modelManager.deleteAsrPreset(_settings.asrPreset);
    _asr.dispose();
    await refreshModelsStatus();
    await loadSavedAsrModelIfAvailable();
    _statusBanner = 'Removed selected speech model to free device storage.';
    notifyListeners();
  }

  Future<void> uninstallSelectedLlmModel() async {
    if (_isDownloadingLlm) return;
    await _modelManager.deleteLlmPreset(_settings.localLlmPreset);
    await _llm.dispose();
    await refreshModelsStatus();
    _statusBanner = 'Removed selected local LLM to free device storage.';
    notifyListeners();
  }

  Future<String> clearModelCacheAndStorage({bool removeAll = false}) async {
    if (_isDownloadingModel || _isDownloadingLlm) {
      return 'Wait for the active model download to finish first.';
    }
    int freed;
    if (removeAll) {
      _asr.dispose();
      await _llm.dispose();
      freed = await _modelManager.clearAllModels();
      await refreshModelsStatus();
      await loadSavedAsrModelIfAvailable();
    } else {
      freed = await _modelManager.cleanupStaleTempFiles();
      await refreshModelsStatus();
    }
    final mb = (freed / (1024 * 1024)).toStringAsFixed(1);
    final msg = removeAll
        ? 'Cleared all downloaded models ($mb MB freed from device storage).'
        : 'Cleaned temporary model archives ($mb MB freed).';
    _statusBanner = msg;
    notifyListeners();
    return msg;
  }

  static String formatFriendlyDownloadError(Object error) {
    var msg = SecurityService.redactSensitiveText(error.toString());
    // Strip signed query parameters (e.g. GitHub/Azure SAS tokens) from URIs in UI errors.
    msg = msg.replaceAll(RegExp(r'\?[^\s,)]+'), '');
    final lower = msg.toLowerCase();
    if (lower.contains('no space left') ||
        lower.contains('disk full') ||
        lower.contains('errno = 28') ||
        lower.contains('errno = 112')) {
      return 'Not enough free device storage to install this model. '
          'Clear unused models below, pick a custom Models Folder, or select Moonshine v2 Base (106 MB) / Tiny (29 MB).';
    }
    if (lower.contains('connection closed') ||
        lower.contains('socketexception') ||
        lower.contains('timed out')) {
      return 'Network interrupted during download ($msg). Partial data was preserved—tap Download again to resume.';
    }
    return msg;
  }

  Future<void> refreshOllamaModels() async {
    _ollamaModels = await _llm.fetchOllamaModels(_settings.ollamaUrl);
    if (_ollamaModels.isNotEmpty &&
        !_ollamaModels.contains(_settings.ollamaModel)) {
      await updateSettings(_settings.copyWith(ollamaModel: _ollamaModels.first));
    }
    notifyListeners();
  }

  Future<void> refreshMeetings() async {
    final all = await _storage.loadAllMeetings(
      customRoot: _settings.customMeetingsRoot,
    );
    final hidden = _settings.hiddenMeetingFolders.toSet();
    _meetings = all.where((r) => !hidden.contains(r.folderName)).toList();
    notifyListeners();
  }

  Future<int> flushUiMeetings() async {
    final hidden = Set<String>.from(_settings.hiddenMeetingFolders);
    var count = 0;
    for (final rec in _meetings) {
      if (hidden.add(rec.folderName)) count++;
    }
    await updateSettings(_settings.copyWith(hiddenMeetingFolders: hidden.toList()));
    await refreshMeetings();
    return count;
  }

  Future<void> startListening({bool standbyAutoDetect = false}) async {
    if (_starting || _status != ListenerStatus.idle || _retrySave != null) return;
    _starting = true;
    _retryStandby = null;
    try {
      await _startCapture(standbyAutoDetect);
    } catch (error) {
      _statusBanner = 'Could not start audio capture. $error';
      _status = ListenerStatus.idle;
      await _audioSub?.cancel();
      _audioSub = null;
      await _platform.stopCapture();
    } finally {
      _starting = false;
      if (_status == ListenerStatus.idle) _retryStandby = standbyAutoDetect;
      notifyListeners();
    }
  }

  Future<void> _startCapture(bool standbyAutoDetect) async {
    if (_status != ListenerStatus.idle) {
      return;
    }

    if (!_settings.captureMic && !_settings.captureSystemAudio) {
      _statusBanner =
          'Select an audio source first (System Audio Only, System + Mic, or Mic Only).';
      notifyListeners();
      return;
    }

    final granted = await _platform.ensurePermissions(
      captureMic: _settings.captureMic,
    );
    if (!granted) {
      _statusBanner = 'Microphone permission is required when Microphone capture is enabled.';
      notifyListeners();
      return;
    }

    if (!_asr.isReady) {
      await loadSavedAsrModelIfAvailable();
      if (!_asr.isReady) {
        _statusBanner =
            'Audio capture started! Download the free speech model in "AI & Models" for live offline transcription.';
      }
    } else {
      _statusBanner = '';
    }

    _asr.resetDiarization();
    _liveSegments.clear();
    _pendingSpeakerReview = null;
    _autoSpeechFrames = 0;
    _lastSpeechTime = null;

    if (standbyAutoDetect) {
      _status = ListenerStatus.standbyAutoDetect;
      _sessionStart = null;
      _draftFolder = null;
    }

    await _audioSub?.cancel();
    _audioSub = _platform.audioChunks.listen(_onAudioChunk);

    final ok = await _platform.startCapture(
      captureMic: _settings.captureMic,
      captureSystem: _settings.captureSystemAudio,
    );
    if (!ok) {
      _status = ListenerStatus.idle;
      _statusBanner = 'Unable to start native audio capture.';
      await _audioSub?.cancel();
      _audioSub = null;
    } else {
      if (!standbyAutoDetect) await _beginActiveSession();
      _durationTimer?.cancel();
      _durationTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => notifyListeners(),
      );
    }
    notifyListeners();
  }

  Future<void> _beginActiveSession() async {
    final now = DateTime.now();
    _sessionStart = now;
    _activeSegmentStart = now;
    _accumulatedElapsed = Duration.zero;
    _status = ListenerStatus.listening;
    _draftFolder = await _storage.createDraftFolder(
      now,
      customRoot: _settings.customMeetingsRoot,
    );

    if (_settings.saveAudioBackup && _draftFolder != null) {
      final wavFile = File(
        '${_draftFolder!.path}${Platform.pathSeparator}meeting_audio.wav',
      );
      _wavSink = wavFile.openWrite();
      _wavBytesWritten = 0;
      _wavSink!.add(_buildWavHeader(0)); // placeholder header
    }
    notifyListeners();
  }

  void _onAudioChunk(NativeAudioChunk chunk) {
    // Enforce strict source isolation so disabled mic/system never leaks into
    // RMS level detection, WAV backup, or speech transcription.
    if (chunk.source == 'mic' && !_settings.captureMic) return;
    if (chunk.source == 'system' && !_settings.captureSystemAudio) return;
    if (_status == ListenerStatus.paused ||
        _status == ListenerStatus.idle ||
        _status == ListenerStatus.processingNotes) {
      return;
    }

    _currentRms = chunk.rms;
    notifyListeners();

    _chunkQueue = _chunkQueue.then((_) async {
      if (_status == ListenerStatus.standbyAutoDetect) {
        if (chunk.rms >= 0.018) {
          _autoSpeechFrames++;
          if (_autoSpeechFrames >= 8) {
            // ~1.6s of sustained meeting audio detected in background
            await _beginActiveSession();
            _lastSpeechTime = DateTime.now();
            _statusBanner = 'Meeting audio detected — recording notes automatically.';
          }
        } else {
          _autoSpeechFrames = (_autoSpeechFrames - 1).clamp(0, 8);
        }
      }

      if (_status != ListenerStatus.listening && !_drainingCapture) return;

      if (_wavSink != null && chunk.pcm16.isNotEmpty) {
        _wavSink!.add(chunk.pcm16);
        _wavBytesWritten += chunk.pcm16.length;
      }

      if (chunk.rms >= 0.014) {
        _lastSpeechTime = DateTime.now();
      }

      if (_asr.isReady && chunk.pcm16.isNotEmpty) {
        final isVideo = _settings.noteMode == AppMode.video;
        final diarize = !isVideo && _settings.enableSpeakerDiarization;
        final recognized = await _asr.processAudioChunk(
          source: chunk.source,
          pcm16Bytes: chunk.pcm16,
          groqApiKey: _settings.groqApiKey,
          useGroqBoost: _settings.useGroqSttBoost,
          enableDiarization: diarize,
        );
        if (recognized.isNotEmpty) {
          _lastSpeechTime = DateTime.now();
          final elapsedSec = elapsedDuration.inMilliseconds / 1000.0;
          final firstNew = _liveSegments.length;
          for (final seg in recognized) {
            _liveSegments.add(
              TranscriptSegment(
                timestamp: DateTime.now(),
                source: isVideo ? 'video' : seg.source,
                text: seg.text,
                speakerId: seg.speakerId,
                speakerLabel: seg.speakerLabel,
                confidence: seg.confidence,
                offsetSeconds: elapsedSec,
              ),
            );
          }
          if (_draftFolder != null) {
            await _storage.writeIncrementalNotes(
              _draftFolder!,
              startedAt: _sessionStart ?? DateTime.now(),
              segments: _liveSegments.sublist(firstNew), append: true,
              noteMode: _settings.noteMode.name,
            );
          }
          notifyListeners();
        }
      }

      // Auto-finalize if running in auto-detect mode and meeting has gone silent for 90s
      if (_status == ListenerStatus.listening && _settings.autoDetectMeetings &&
          _lastSpeechTime != null &&
          DateTime.now().difference(_lastSpeechTime!).inSeconds >= 90 &&
          _liveSegments.isNotEmpty) {
        unawaited(stopAndGenerateNotes(restartStandbyAfter: true));
      }
    }).catchError((Object error) {
      _statusBanner = 'An audio chunk could not be processed. Capture is continuing. $error';
      notifyListeners();
    });
  }

  Future<void> togglePause() async {
    if (_status == ListenerStatus.listening ||
        _status == ListenerStatus.standbyAutoDetect) {
      _statusBeforePause = _status;
      if (_activeSegmentStart != null) {
        _accumulatedElapsed +=
            DateTime.now().difference(_activeSegmentStart!);
        _activeSegmentStart = null;
      }
      _currentRms = 0.0;
      await _platform.pauseCapture();
      _status = ListenerStatus.paused;
      _statusBanner = 'Meeting listener paused. Press Resume when ready.';
    } else if (_status == ListenerStatus.paused) {
      await _platform.resumeCapture();
      _status = _statusBeforePause;
      if (_status == ListenerStatus.listening) {
        _activeSegmentStart = DateTime.now();
      }
      _statusBanner = 'Resumed listening to meeting.';
    }
    notifyListeners();
  }

  Future<void> _documentQueue = Future.value();
  String backgroundMessage = '';
  int documentPercent = -1;
  bool _documentCancelled = false;

  void cancelDocumentGeneration() {
    if (documentPercent >= 0 && documentPercent < 100) {
      _documentCancelled = true;
      backgroundMessage = 'Cancelling document generation…';
      notifyListeners();
    }
  }

  void _documentProgress(String message) {
    if (_documentCancelled) throw GuideCancelled();
    final match = RegExp(r'(?:section|topics?) (\d+)/(\d+)', caseSensitive: false).firstMatch(message);
    if (match != null) {
      final done = int.parse(match[1]!) - 1, total = int.parse(match[2]!);
      final teaching = message.startsWith('Generating');
      if (total > 0) documentPercent = max(documentPercent, (teaching ? 35 : 5) + (teaching ? 52 : 25) * done ~/ total);
    } else if (message.contains('Identifying topics')) {
      documentPercent = max(documentPercent, 30);
    } else if (message.toLowerCase().contains('diagram')) {
      documentPercent = max(documentPercent, 90);
    } else if (message.contains('PDF')) {
      documentPercent = max(documentPercent, 95);
    }
    backgroundMessage = SecurityService.redactSensitiveText(message);
    notifyListeners();
  }

  final _failedDocuments = Queue<Future<MeetingRecord> Function()>();
  bool _starting = false;
  bool _retrying = false;
  bool? _retryStandby;
  Future<MeetingRecord?> Function()? _retrySave;
  Future<MeetingRecord> Function()? _retryImport;

  String? get retryLabel {
    if (_starting || _retrying || _status != ListenerStatus.idle) return null;
    if (_retrySave != null) return 'Retry saving recording';
    if (_retryStandby != null) return 'Retry audio capture';
    if (_retryImport != null) return 'Retry import';
    if (_failedDocuments.isNotEmpty && (documentPercent < 0 || documentPercent == 100)) {
      return 'Retry failed notes';
    }
    return null;
  }

  Future<void> retryFailed() async {
    if (retryLabel == null) return;
    _retrying = true;
    notifyListeners();
    try {
      if (_retrySave != null) {
        await _retrySave!();
      } else if (_retryStandby != null) {
        await startListening(standbyAutoDetect: _retryStandby!);
      } else if (_retryImport != null) {
        await _retryImport!();
      } else {
        await _failedDocuments.removeFirst()();
      }
    } catch (error) {
      _statusBanner = 'Retry interrupted. $error';
    } finally {
      _retrying = false;
      notifyListeners();
    }
  }

  Future<MeetingRecord> _generateDocuments(
    Future<MeetingRecord> Function(_DocumentAttempt) work, {
    _DocumentAttempt? previous,
  }) {
    final attempt = previous ?? _DocumentAttempt();
    final result = _documentQueue.then((_) async {
      _documentCancelled = false;
      documentPercent = 0;
      _documentProgress('Generating meeting documents…');
      try {
        final record = await work(attempt);
        documentPercent = 100;
        _documentProgress('Saved "${record.title}" in Meetings.');
        return record;
      } catch (error) {
        if (error is! GuideCancelled && !_documentCancelled) {
          _failedDocuments.add(() => _generateDocuments(work, previous: attempt));
        }
        _documentCancelled = false;
        documentPercent = -1;
        _documentProgress('Document generation interrupted. $error');
        rethrow;
      }
    });
    _documentQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<MeetingRecord?> stopAndGenerateNotes({
    bool restartStandbyAfter = false,
  }) async {
    if (_status == ListenerStatus.idle ||
        _status == ListenerStatus.processingNotes) {
      return null;
    }

    _drainingCapture = _status == ListenerStatus.listening;
    final wasStandbyOnly = _status == ListenerStatus.standbyAutoDetect;
    _status = ListenerStatus.processingNotes;
    _durationTimer?.cancel();
    _durationTimer = null;
    notifyListeners();

    Future<MeetingRecord?> finalize() async {
      _status = ListenerStatus.processingNotes;
      _retrySave = null;
      try {
        return await _finishRecording(wasStandbyOnly, restartStandbyAfter);
      } catch (error) {
        if (_status == ListenerStatus.processingNotes) {
          _drainingCapture = false;
          _status = ListenerStatus.idle;
          _retrySave = finalize;
          _statusBanner = 'Could not finish recording. $error';
          notifyListeners();
        }
        rethrow;
      }
    }
    return finalize();
  }

  Future<MeetingRecord?> _finishRecording(bool wasStandbyOnly, bool restartStandbyAfter) async {
    await _platform.stopCapture();
    await _audioSub?.cancel();
    _audioSub = null;
    await _chunkQueue;
    _drainingCapture = false;

    if (wasStandbyOnly || _sessionStart == null) {
      _status = ListenerStatus.idle;
      _currentRms = 0.0;
      notifyListeners();
      return null;
    }

    final isVideo = _settings.noteMode == AppMode.video;
    final diarize = !isVideo && _settings.enableSpeakerDiarization;
    if (_asr.isReady) {
      final remaining = await _asr.flushAll(
        groqApiKey: _settings.groqApiKey,
        useGroqBoost: _settings.useGroqSttBoost,
        enableDiarization: diarize,
      );
      final finalElapsed = elapsedDuration.inMilliseconds / 1000.0;
      for (final seg in remaining) {
        _liveSegments.add(
          TranscriptSegment(
            timestamp: DateTime.now(),
            source: isVideo ? 'video' : seg.source,
            text: seg.text,
            speakerId: seg.speakerId,
            speakerLabel: seg.speakerLabel,
            confidence: seg.confidence,
            offsetSeconds: finalElapsed,
          ),
        );
      }
    }

    String? wavPath;
    if (_wavSink != null) {
      await _wavSink!.flush();
      await _wavSink!.close();
      _wavSink = null;
      if (_draftFolder != null) {
        final f = File(
          '${_draftFolder!.path}${Platform.pathSeparator}meeting_audio.wav',
        );
        if (await f.exists()) {
          final raf = await f.open(mode: FileMode.writeOnlyAppend);
          await raf.setPosition(0);
          await raf.writeFrom(_buildWavHeader(_wavBytesWritten));
          await raf.close();
          wavPath = f.path;
        }
      }
    }

    final startedAt = _sessionStart ?? DateTime.now();
    final endedAt = DateTime.now();
    final segmentsCopy = List<TranscriptSegment>.from(_liveSegments);
    final speakers = (isVideo || !diarize)
        ? <String, SpeakerProfile>{}
        : _asr.diarizer.reclusterSegments(segmentsCopy);
    if (!isVideo && diarize) {
      _liveSegments
        ..clear()
        ..addAll(segmentsCopy);
    }

    final settings = _settings;
    final opts = settings.buildDocOptions();
    Future<MeetingRecord?> save() async {
      _status = ListenerStatus.processingNotes;
      late final Directory draft;
      late final String markdown;
      try {
        draft = _draftFolder ??= await _storage.createDraftFolder(
          startedAt, customRoot: settings.customMeetingsRoot,
        );
        await _storage.writeIncrementalNotes(
          draft, startedAt: startedAt, segments: segmentsCopy,
          noteMode: settings.noteMode.name,
        );
        markdown = await File(
          '${draft.path}${Platform.pathSeparator}${MeetingStorageService.fileFullNotes}',
        ).readAsString();
      } catch (error) {
        _status = ListenerStatus.idle;
        _retrySave = save;
        _statusBanner = 'Could not save the transcript. $error';
        notifyListeners();
        rethrow;
      }
      _retrySave = null;
      _draftFolder = null;
      _sessionStart = null;
      _activeSegmentStart = null;
      _accumulatedElapsed = Duration.zero;
      _currentRms = 0;
      _status = ListenerStatus.idle;
      _statusBanner = 'Transcript saved. Ready for another meeting.';
      notifyListeners();
      final documents = _generateDocuments((attempt) async {
        final analysis = attempt.analysis ??= await _llm.analyzeMeeting(
          segmentsCopy, settings, videoMode: isVideo, sourceMarkdown: markdown,
          requireReview: segmentsCopy.isNotEmpty && settings.llmBackend == LlmBackendMode.onDeviceLlm,
          docOptions: opts, onStageProgress: _documentProgress,
        );
        final record = attempt.saved ??= await _storage.saveFinalMeeting(
          resumeFolder: attempt.folder,
          onTarget: (folder) => attempt.folder = folder,
          outputs: settings.outputs,
          draftFolder: draft, startedAt: startedAt, endedAt: endedAt,
          segments: segmentsCopy, analysis: analysis, speakers: speakers,
          audioWavPath: wavPath, customRoot: settings.customMeetingsRoot,
          noteMode: settings.noteMode.name, docOptions: opts, onStageProgress: _documentProgress,
        );
        if (_status == ListenerStatus.idle && !isVideo && record.speakers.isNotEmpty) {
          _pendingSpeakerReview = record;
        }
        await refreshMeetings();
        return record;
      });
      if (restartStandbyAfter && settings.autoDetectMeetings) {
        unawaited(startListening(standbyAutoDetect: true));
      }
      return documents;
    }

    return save();
  }

  /// Imports an existing .wav recording (with voice speaker ID or speaker-free Video Mode).
  Future<MeetingRecord> importWavRecording(
    String wavPath, {
    DocGenOptions? docOptions,
  }) async {
    _retryImport = null;
    Future<MeetingRecord> retry() => importWavRecording(wavPath, docOptions: docOptions);
    if (!_asr.isReady) {
      await loadSavedAsrModelIfAvailable();
    }
    if (!_asr.isReady) {
      _retryImport = retry;
      notifyListeners();
      throw StateError(
        'Please download the free speech model in "AI & Models" first.',
      );
    }

    final isVideo = _settings.noteMode == AppMode.video;
    final diarize = !isVideo && _settings.enableSpeakerDiarization;
    _status = ListenerStatus.processingNotes;
    _statusBanner = isVideo
        ? 'Transcribing audio in Video Note-Taker mode...'
        : 'Transcribing & identifying speakers offline...';
    notifyListeners();

    late final Future<MeetingRecord> documents;
    try {
      final recognized = await _asr.transcribeWavFile(
        wavPath,
        groqApiKey: _settings.groqApiKey,
        useGroqBoost: _settings.useGroqSttBoost,
        enableDiarization: diarize,
        onProgress: (p) {
          _statusBanner =
              'Transcribing audio file (${(p * 100).toStringAsFixed(0)}%)...';
          notifyListeners();
        },
      );
      final now = DateTime.now();
      final segments = recognized
          .map(
            (r) => TranscriptSegment(
              timestamp: now.add(Duration(milliseconds: (r.offsetSeconds * 1000).round())),
              source: isVideo ? 'video' : 'file',
              text: r.text,
              speakerId: r.speakerId,
              speakerLabel: r.speakerLabel,
              confidence: r.confidence,
              offsetSeconds: r.offsetSeconds,
            ),
          )
          .toList();
      final maxOffsetSec = recognized.isEmpty
          ? 1
          : recognized
              .map((r) => r.offsetSeconds.ceil())
              .reduce((a, b) => a > b ? a : b)
              .clamp(1, 86400);

      final speakers = isVideo
          ? <String, SpeakerProfile>{}
          : _asr.diarizer.reclusterSegments(segments);
      final settings = _settings;
      final opts = docOptions ?? settings.buildDocOptions();
      documents = _generateDocuments((attempt) async {
        final analysis = attempt.analysis ??= await _llm.analyzeMeeting(
          segments,
          settings,
          videoMode: isVideo,
          docOptions: opts,
          onStageProgress: _documentProgress,
        );
        final record = attempt.saved ??= await _storage.saveFinalMeeting(
          resumeFolder: attempt.folder,
          onTarget: (folder) => attempt.folder = folder,
          outputs: settings.outputs,
          draftFolder: null,
          startedAt: now,
          endedAt: now.add(Duration(seconds: maxOffsetSec)),
          segments: segments,
          analysis: analysis,
          speakers: speakers,
          customRoot: settings.customMeetingsRoot,
          noteMode: settings.noteMode.name,
          docOptions: opts,
          onStageProgress: _documentProgress,
        );
        if (_status == ListenerStatus.idle && !isVideo && record.speakers.isNotEmpty) {
          _pendingSpeakerReview = record;
        }
        await refreshMeetings();
        return record;
      });
    } catch (_) {
      _retryImport = retry;
      rethrow;
    } finally {
      _status = ListenerStatus.idle;
      _statusBanner = 'Ready for another meeting.';
      notifyListeners();
    }
    return documents;
  }

  /// Processes a pasted or manual transcript directly into the 4-file folder.
  Future<MeetingRecord> createFromTranscriptText(
    String rawText, {
    DocGenOptions? docOptions,
  }) async {
    final settings = _settings;
    return _generateDocuments((attempt) async {
      final now = DateTime.now();
      final lines = rawText
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      final segments = lines
          .map((l) => TranscriptSegment(timestamp: now, source: 'file', text: l))
          .toList();

      final opts = docOptions ?? settings.buildDocOptions();


      final analysis = attempt.analysis ??= await _llm.analyzeMeeting(
        segments,
        settings,
        docOptions: opts,
        onStageProgress: _documentProgress,
      );
      final record = attempt.saved ??= await _storage.saveFinalMeeting(
        resumeFolder: attempt.folder,
        onTarget: (folder) => attempt.folder = folder,
        outputs: settings.outputs,
        draftFolder: null,
        startedAt: now,
        endedAt: DateTime.now(),
        segments: segments,
        analysis: analysis,
        customRoot: settings.customMeetingsRoot,
        docOptions: opts,
        onStageProgress: _documentProgress,
      );
      await refreshMeetings();
      return record;
    });
  }

  /// Converts an uploaded Full Notes / Markdown file into a full folder with
  /// `explanation.pdf` and visual workflow diagrams.
  Future<MeetingRecord> createFromNotesMarkdown(
    String filePath, {
    String? rawOverride,
    bool guideRequested = false,
    DocGenOptions? docOptions,
  }) async {
    final settings = guideRequested && !_settings.outputs.contains('explanation')
        ? _settings.copyWith(outputs: [..._settings.outputs, 'explanation'])
        : _settings;
    return _generateDocuments((attempt) async {
      final now = DateTime.now();
      final raw = rawOverride ?? await File(filePath).readAsString();
      final parsed = MeetingStorageService.parseNotesMarkdownSegments(
        raw,
        startedAt: now,
      );
      if (parsed.segments.isEmpty) {
        throw StateError('Uploaded Markdown file contains no readable notes.');
      }

      final isVideo = parsed.noteMode == 'video';
      final opts = docOptions ?? settings.buildDocOptions();


      final finalAnalysis = attempt.analysis ??= await _llm.analyzeMeeting(
        parsed.segments,
        settings,
        videoMode: isVideo,
        titleHint: parsed.titleHint,
        sourceMarkdown: raw,
        requireReview: docOptions != null,
        docOptions: opts,
        onStageProgress: _documentProgress,
      );
      final maxOffsetSec = parsed.segments.fold<int>(
        60,
        (prev, s) => s.offsetSeconds != null && s.offsetSeconds! > prev
            ? s.offsetSeconds!.round()
            : prev,
      );

      final record = attempt.saved ??= await _storage.saveFinalMeeting(
        resumeFolder: attempt.folder,
        onTarget: (folder) => attempt.folder = folder,
        outputs: settings.outputs,
        draftFolder: null,
        startedAt: now,
        endedAt: now.add(Duration(seconds: maxOffsetSec)),
        segments: parsed.segments,
        analysis: finalAnalysis,
        speakers: isVideo ? const {} : parsed.speakers,
        customRoot: settings.customMeetingsRoot,
        noteMode: parsed.noteMode,
        docOptions: opts,
        onStageProgress: _documentProgress,
      );
      await refreshMeetings();
      return record;
    });
  }

  Future<MeetingRecord> applySpeakerUpdates(
    MeetingRecord record,
    Map<String, String> renameMap, {
    Map<String, String>? segmentOverrides,
    bool reanalyze = false,
  }) async {
    MeetingAnalysisResult? newAnalysis;
    if (reanalyze) {
      // Pre-update labels before re-running LLM/NLP analysis
      final updatedSegs = List<TranscriptSegment>.from(record.segments);
      if (segmentOverrides != null) {
        for (final s in updatedSegs) {
          final nv = segmentOverrides[s.segmentId];
          if (nv != null && nv.isNotEmpty) s.speakerId = nv;
        }
      }
      newAnalysis = await _llm.analyzeMeeting(
        updatedSegs,
        _settings,
        videoMode: record.noteMode == 'video',
      );
    }
    final updated = await _storage.applySpeakerUpdates(
      record: record,
      renameMap: renameMap,
      segmentOverrides: segmentOverrides,
      updatedAnalysis: newAnalysis,
    );
    await refreshMeetings();
    return updated;
  }

  Future<MeetingRecord> reassignSegmentSpeaker(
    MeetingRecord record,
    String segmentId,
    String targetSpeakerId,
  ) async {
    var tid = targetSpeakerId;
    if (tid == '__new__') {
      final nums = record.speakers.keys
          .where((k) => k.startsWith('spk_') && k != uncertainSpeakerId)
          .map((k) => int.tryParse(k.split('_').last) ?? 0)
          .toList();
      final nextNum = nums.isEmpty ? 1 : (nums.reduce((a, b) => a > b ? a : b) + 1);
      tid = 'spk_$nextNum';
    }
    return applySpeakerUpdates(
      record,
      const {},
      segmentOverrides: {segmentId: tid},
      reanalyze: true,
    );
  }

  Future<MeetingRecord> resummarizeMeeting(
    MeetingRecord existing, {
    DocGenOptions? docOptions,
  }) async {
    final opts = docOptions ?? _settings.buildDocOptions();
    void setStageBanner(String msg) {
      _statusBanner = SecurityService.redactSensitiveText(msg);
      notifyListeners();
    }

    final analysis = await _llm.analyzeMeeting(
      existing.segments,
      _settings,
      videoMode: existing.noteMode == 'video',
      docOptions: opts,
      onStageProgress: setStageBanner,
    );
    final updated = await _storage.updateSummaryFiles(
      existing: existing,
      analysis: analysis,
      docOptions: opts,
      onStageProgress: setStageBanner,
    );
    await refreshMeetings();
    return updated;
  }

  Future<void> deleteMeeting(MeetingRecord record) async {
    await _storage.deleteMeeting(record);
    await refreshMeetings();
  }

  Future<void> moveToBackground() => _platform.moveToBackground();

  Future<void> openMeetingFolder(String path) => _platform.openFolder(path);

  void _handleNativeControlEvent(String evt) {
    if (evt == 'tray_start') {
      startListening(standbyAutoDetect: _settings.autoDetectMeetings);
    } else if (evt == 'tray_stop' || evt == 'stopped') {
      if (_status == ListenerStatus.listening ||
          _status == ListenerStatus.paused ||
          _status == ListenerStatus.standbyAutoDetect) {
        stopAndGenerateNotes();
      }
    } else if (evt == 'tray_toggle_pause') {
      togglePause();
    } else if (evt == 'paused') {
      if (_status == ListenerStatus.listening ||
          _status == ListenerStatus.standbyAutoDetect) {
        _statusBeforePause = _status;
        if (_activeSegmentStart != null) {
          _accumulatedElapsed +=
              DateTime.now().difference(_activeSegmentStart!);
          _activeSegmentStart = null;
        }
        _currentRms = 0.0;
        _status = ListenerStatus.paused;
        notifyListeners();
      }
    } else if (evt == 'resumed') {
      if (_status == ListenerStatus.paused) {
        _status = _statusBeforePause;
        if (_status == ListenerStatus.listening) {
          _activeSegmentStart = DateTime.now();
        }
        notifyListeners();
      }
    } else if (evt.isNotEmpty && evt != 'started') {
      _statusBanner = evt;
      notifyListeners();
    }
  }

  Uint8List _buildWavHeader(int dataLength) {
    final bd = ByteData(44);
    void writeStr(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        bd.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    writeStr(0, 'RIFF');
    bd.setUint32(4, 36 + dataLength, Endian.little);
    writeStr(8, 'WAVE');
    writeStr(12, 'fmt ');
    bd.setUint32(16, 16, Endian.little);
    bd.setUint16(20, 1, Endian.little); // PCM
    bd.setUint16(22, 1, Endian.little); // mono
    bd.setUint32(24, 16000, Endian.little);
    bd.setUint32(28, 32000, Endian.little); // byteRate
    bd.setUint16(32, 2, Endian.little); // blockAlign
    bd.setUint16(34, 16, Endian.little); // bitsPerSample
    writeStr(36, 'data');
    bd.setUint32(40, dataLength, Endian.little);
    return bd.buffer.asUint8List();
  }

  @override
  void dispose() {
    _disposed = true;
    _durationTimer?.cancel();
    _audioSub?.cancel();
    _eventSub?.cancel();
    _wavSink?.close();
    _asr.dispose();
    _llm.dispose();
    super.dispose();
  }
}
