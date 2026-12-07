import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../models/meeting_models.dart';
import 'model_manager_service.dart';
import 'speaker_diarizer.dart';

class VadRecognizedSegment {
  VadRecognizedSegment({
    required this.source,
    required this.text,
    this.speakerId = 'spk_1',
    this.speakerLabel = 'Person 1',
    this.confidence = 1.0,
    this.offsetSeconds = 0.0,
  });

  final String source;
  final String text;
  String speakerId;
  String speakerLabel;
  double confidence;
  final double offsetSeconds;
}

class _DecodeRequest {
  _DecodeRequest({
    required this.id,
    required this.samples,
    required this.extractEmbedding,
    required this.replyPort,
  });

  final int id;
  final Float32List samples;
  final bool extractEmbedding;
  final SendPort replyPort;
}

class _DecodeResponse {
  _DecodeResponse({required this.text, this.embedding});

  final String text;
  final Float32List? embedding;
}

class _ProbeEmbeddingRequest {
  _ProbeEmbeddingRequest({required this.samples, required this.replyPort});

  final Float32List samples;
  final SendPort replyPort;
}

class _LoadWorkerArgs {
  _LoadWorkerArgs({
    required this.paths,
    required this.threads,
    required this.readyPort,
  });

  final ResolvedAsrModelPaths paths;
  final int threads;
  final SendPort readyPort;
}

/// On-device Speech-to-Text engine backed by Sherpa-ONNX (Silero VAD +
/// Whisper / Moonshine neural ASR). Runs completely offline and free.
class AsrService {
  bool _bindingsReady = false;
  sherpa.VoiceActivityDetector? _micVad;
  sherpa.VoiceActivityDetector? _sysVad;
  ResolvedAsrModelPaths? _loadedPaths;
  final SpeakerDiarizer diarizer = SpeakerDiarizer();

  Isolate? _workerIsolate;
  SendPort? _workerPort;
  int _nextReqId = 0;

  final List<double> _micWindowBuf = [];
  final List<double> _sysWindowBuf = [];

  bool get isReady => _workerPort != null && _micVad != null;
  bool get hasNeuralSpeakerModel =>
      _loadedPaths != null && _loadedPaths!.speakerModelPath.isNotEmpty;

  void resetDiarization() => diarizer.resetSession();

  Map<String, SpeakerProfile> get detectedSpeakers => diarizer.profiles;

  void _ensureBindings() {
    if (!_bindingsReady) {
      sherpa.initBindings();
      _bindingsReady = true;
    }
  }

  static sherpa.VoiceActivityDetector _createVad(
    String vadModelPath, {
    double bufferSizeInSeconds = 60.0,
  }) {
    return sherpa.VoiceActivityDetector(
      config: sherpa.VadModelConfig(
        sileroVad: sherpa.SileroVadModelConfig(
          model: vadModelPath,
          threshold: 0.35,
          minSilenceDuration: 0.65,
          minSpeechDuration: 0.22,
          windowSize: 512,
          maxSpeechDuration: 20.0,
        ),
        sampleRate: 16000,
        numThreads: 1,
        provider: 'cpu',
        debug: false,
      ),
      bufferSizeInSeconds: bufferSizeInSeconds,
    );
  }

  Future<void> loadModels(ResolvedAsrModelPaths paths) async {
    dispose();
    _ensureBindings();

    final threads = (Platform.isAndroid || Platform.isIOS) ? 2 : 4;
    _micVad = _createVad(paths.vadModelPath, bufferSizeInSeconds: 60.0);
    _sysVad = _createVad(paths.vadModelPath, bufferSizeInSeconds: 60.0);

    final readyPort = ReceivePort();
    _workerIsolate = await Isolate.spawn(
      _asrWorkerEntry,
      _LoadWorkerArgs(
        paths: paths,
        threads: threads,
        readyPort: readyPort.sendPort,
      ),
    );

    final firstMsg = await readyPort.first;
    readyPort.close();
    if (firstMsg is SendPort) {
      _workerPort = firstMsg;
      _loadedPaths = paths;
    } else {
      dispose();
      throw StateError('Failed to initialize ASR model: $firstMsg');
    }
  }

  static sherpa.OfflineModelConfig _buildOfflineModelConfig(
    ResolvedAsrModelPaths paths,
    int threads,
  ) {
    switch (paths.family) {
      case AsrModelFamily.parakeetTransducer:
        return sherpa.OfflineModelConfig(
          transducer: sherpa.OfflineTransducerModelConfig(
            encoder: paths.transducerEncoderPath,
            decoder: paths.transducerDecoderPath,
            joiner: paths.transducerJoinerPath,
          ),
          tokens: paths.tokensPath,
          modelType: 'nemo_transducer',
          numThreads: threads,
          provider: 'cpu',
          debug: false,
        );
      case AsrModelFamily.moonshine:
        return sherpa.OfflineModelConfig(
          moonshine: sherpa.OfflineMoonshineModelConfig(
            preprocessor: paths.moonshinePreprocessor,
            encoder: paths.moonshineEncoder,
            uncachedDecoder: paths.moonshineUncachedDecoder,
            cachedDecoder: paths.moonshineCachedDecoder,
            mergedDecoder: paths.moonshineMergedDecoder,
          ),
          tokens: paths.tokensPath,
          modelType: 'moonshine',
          numThreads: threads,
          provider: 'cpu',
          debug: false,
        );
      case AsrModelFamily.whisper:
        return sherpa.OfflineModelConfig(
          whisper: sherpa.OfflineWhisperModelConfig(
            encoder: paths.whisperEncoderPath,
            decoder: paths.whisperDecoderPath,
            language: paths.whisperLanguage,
            task: 'transcribe',
          ),
          tokens: paths.tokensPath,
          modelType: 'whisper',
          numThreads: threads,
          provider: 'cpu',
          debug: false,
        );
    }
  }

  static void _asrWorkerEntry(_LoadWorkerArgs args) {
    sherpa.OfflineRecognizer? recognizer;
    sherpa.SpeakerEmbeddingExtractor? spkExtractor;
    try {
      sherpa.initBindings();
      final offlineModelConfig =
          _buildOfflineModelConfig(args.paths, args.threads);

      recognizer = sherpa.OfflineRecognizer(
        sherpa.OfflineRecognizerConfig(model: offlineModelConfig),
      );
      if (args.paths.speakerModelPath.isNotEmpty &&
          File(args.paths.speakerModelPath).existsSync()) {
        spkExtractor = sherpa.SpeakerEmbeddingExtractor(
          config: sherpa.SpeakerEmbeddingExtractorConfig(
            model: args.paths.speakerModelPath,
            numThreads: args.threads,
            debug: false,
            provider: 'cpu',
          ),
        );
      }
    } catch (e) {
      args.readyPort.send(e.toString());
      return;
    }

    final inbox = ReceivePort();
    args.readyPort.send(inbox.sendPort);

    inbox.listen((message) {
      if (message == 'dispose') {
        spkExtractor?.free();
        spkExtractor = null;
        recognizer?.free();
        recognizer = null;
        inbox.close();
        return;
      }
      if (message is _DecodeRequest && recognizer != null) {
        try {
          final prepared = prepareSpeechForAsr(message.samples);
          final stream = recognizer!.createStream();
          stream.acceptWaveform(samples: prepared, sampleRate: 16000);
          recognizer!.decode(stream);
          final text = recognizer!.getResult(stream).text.trim();
          stream.free();

          Float32List? emb;
          if (message.extractEmbedding &&
              text.isNotEmpty &&
              spkExtractor != null &&
              message.samples.length >= 3200) {
            final cleanSpeech =
                SpeakerDiarizer.prepareSpeechForEmbedding(message.samples)
                    .trimmed;
            final spkStream = spkExtractor!.createStream();
            spkStream.acceptWaveform(
              samples: cleanSpeech,
              sampleRate: 16000,
            );
            spkStream.inputFinished();
            if (spkExtractor!.isReady(spkStream)) {
              emb = spkExtractor!.compute(spkStream);
            }
            spkStream.free();
          }
          message.replyPort.send(_DecodeResponse(text: text, embedding: emb));
        } catch (e) {
          message.replyPort.send(_DecodeResponse(text: ''));
        }
      }
      if (message is _ProbeEmbeddingRequest) {
        try {
          Float32List? emb;
          if (spkExtractor != null && message.samples.length >= 3200) {
            final cleanSpeech =
                SpeakerDiarizer.prepareSpeechForEmbedding(message.samples)
                    .trimmed;
            final spkStream = spkExtractor!.createStream();
            spkStream.acceptWaveform(samples: cleanSpeech, sampleRate: 16000);
            spkStream.inputFinished();
            if (spkExtractor!.isReady(spkStream)) {
              emb = spkExtractor!.compute(spkStream);
            }
            spkStream.free();
          }
          message.replyPort.send(emb);
        } catch (_) {
          message.replyPort.send(null);
        }
      }
    });
  }

  Future<Float32List?> _probeEmbeddingInWorker(Float32List samples) async {
    final port = _workerPort;
    if (port == null || !hasNeuralSpeakerModel) return null;
    final reply = ReceivePort();
    port.send(_ProbeEmbeddingRequest(samples: samples, replyPort: reply.sendPort));
    final res = await reply.first;
    reply.close();
    return res is Float32List ? res : null;
  }

  Future<({String text, Float32List? embedding})> _decodeInWorker(
    Float32List rawSamples, {
    bool extractEmbedding = true,
  }) async {
    final port = _workerPort;
    if (port == null) return (text: '', embedding: null);
    final reply = ReceivePort();
    port.send(
      _DecodeRequest(
        id: _nextReqId++,
        samples: rawSamples,
        extractEmbedding: extractEmbedding,
        replyPort: reply.sendPort,
      ),
    );
    final res = await reply.first;
    reply.close();
    if (res is _DecodeResponse) {
      return (text: _cleanAsrArtifacts(res.text), embedding: res.embedding);
    }
    return (text: '', embedding: null);
  }

  /// Accepts a 16kHz PCM16 byte chunk from either 'mic' or 'system', feeds it
  /// through Silero VAD, decodes speech segments, and assigns voice-based speaker labels.
  Future<List<VadRecognizedSegment>> processAudioChunk({
    required String source,
    required Uint8List pcm16Bytes,
    String groqApiKey = '',
    bool useGroqBoost = false,
    bool enableDiarization = true,
  }) async {
    final vad = source == 'system' ? _sysVad : _micVad;
    final buf = source == 'system' ? _sysWindowBuf : _micWindowBuf;
    if (vad == null || _workerPort == null) return const [];

    final floatSamples = pcm16BytesToFloats(pcm16Bytes);
    buf.addAll(floatSamples);

    const win = 512;
    while (buf.length >= win) {
      final slice = Float32List.fromList(buf.sublist(0, win));
      buf.removeRange(0, win);
      vad.acceptWaveform(slice);
    }

    return _drainVadSegments(
      vad,
      source,
      groqApiKey: groqApiKey,
      useGroqBoost: useGroqBoost,
      enableDiarization: enableDiarization,
    );
  }

  Future<List<VadRecognizedSegment>> flushAll({
    String groqApiKey = '',
    bool useGroqBoost = false,
    bool enableDiarization = true,
  }) async {
    final results = <VadRecognizedSegment>[];
    if (_micVad != null) {
      _micVad!.flush();
      results.addAll(
        await _drainVadSegments(
          _micVad!,
          'mic',
          groqApiKey: groqApiKey,
          useGroqBoost: useGroqBoost,
          enableDiarization: enableDiarization,
        ),
      );
    }
    if (_sysVad != null) {
      _sysVad!.flush();
      results.addAll(
        await _drainVadSegments(
          _sysVad!,
          'system',
          groqApiKey: groqApiKey,
          useGroqBoost: useGroqBoost,
          enableDiarization: enableDiarization,
        ),
      );
    }
    _micWindowBuf.clear();
    _sysWindowBuf.clear();
    return results;
  }

  Future<List<VadRecognizedSegment>> _drainVadSegments(
    sherpa.VoiceActivityDetector vad,
    String source, {
    String groqApiKey = '',
    bool useGroqBoost = false,
    bool enableDiarization = true,
  }) async {
    if (_workerPort == null) return const [];

    final out = <VadRecognizedSegment>[];
    while (!vad.isEmpty()) {
      final seg = vad.front();
      final rawSamples = Float32List.fromList(seg.samples);
      final baseOffsetSec = math.max(0.0, seg.start / 16000.0);
      vad.pop();
      if (rawSamples.length < 3200) continue;

      final turns = enableDiarization && rawSamples.length >= 57600
          ? await SpeakerDiarizer.splitOnSpeakerChanges(
              rawSamples,
              neuralEmbedder:
                  hasNeuralSpeakerModel ? _probeEmbeddingInWorker : null,
            )
          : [rawSamples];

      var consumedSamples = 0;
      for (final turnSamples in turns) {
        final turnOffsetSec = baseOffsetSec + (consumedSamples / 16000.0);
        consumedSamples += turnSamples.length;
        final decoded = await _decodeInWorker(
          turnSamples,
          extractEmbedding: enableDiarization,
        );
        var text = '';
        if (useGroqBoost && groqApiKey.trim().isNotEmpty) {
          text = await transcribeFloatSamplesViaGroq(
                prepareSpeechForAsr(turnSamples),
                apiKey: groqApiKey.trim(),
              ) ??
              '';
        }
        if (text.isEmpty) {
          text = decoded.text;
        }
        if (text.isEmpty) continue;

        if (enableDiarization) {
          final assign = diarizer.identifyFromSamplesAndEmbedding(
            turnSamples,
            neuralEmbedding: decoded.embedding,
          );
          out.add(VadRecognizedSegment(
            source: source,
            text: text,
            speakerId: assign.speakerId,
            speakerLabel: assign.speakerLabel,
            confidence: assign.confidence,
            offsetSeconds: turnOffsetSec,
          ));
        } else {
          out.add(VadRecognizedSegment(
            source: source,
            text: text,
            speakerId: '',
            speakerLabel: '',
            confidence: 1.0,
            offsetSeconds: turnOffsetSec,
          ));
        }
      }
    }
    return out;
  }

  /// Transcribes an existing WAV file (any PCM16 rate/channels) offline
  /// with optional voice speaker diarization and Groq Whisper boost.
  Future<List<VadRecognizedSegment>> transcribeWavFile(
    String wavPath, {
    void Function(double progress)? onProgress,
    String groqApiKey = '',
    bool useGroqBoost = false,
    bool enableDiarization = true,
  }) async {
    if (!isReady || _loadedPaths == null) {
      throw StateError('Speech recognition model is not loaded yet.');
    }
    _ensureBindings();
    diarizer.resetSession();

    final wave = sherpa.readWave(wavPath);
    var samples = wave.samples;
    if (wave.sampleRate != 16000 && wave.sampleRate > 0) {
      samples = _resampleLinear(samples, wave.sampleRate, 16000);
    }

    final tempVad = _createVad(
      _loadedPaths!.vadModelPath,
      bufferSizeInSeconds: 120.0,
    );

    final out = <VadRecognizedSegment>[];
    try {
      const win = 512;
      for (var i = 0; i + win <= samples.length; i += win) {
        tempVad.acceptWaveform(Float32List.sublistView(samples, i, i + win));
        if (i % (win * 80) == 0 && samples.isNotEmpty) {
          onProgress?.call((i / samples.length) * 0.5);
        }
      }
      tempVad.flush();

      final rawSegments = <({Float32List samples, double offsetSec})>[];
      while (!tempVad.isEmpty()) {
        final seg = tempVad.front();
        final copy = Float32List.fromList(seg.samples);
        final offsetSec = math.max(0.0, seg.start / 16000.0);
        tempVad.pop();
        if (copy.length >= 3200) {
          rawSegments.add((samples: copy, offsetSec: offsetSec));
        }
      }

      for (var i = 0; i < rawSegments.length; i++) {
        final item = rawSegments[i];
        final raw = item.samples;
        final turns = enableDiarization && raw.length >= 57600
            ? await SpeakerDiarizer.splitOnSpeakerChanges(
                raw,
                neuralEmbedder:
                    hasNeuralSpeakerModel ? _probeEmbeddingInWorker : null,
              )
            : [raw];
        var consumedSamples = 0;
        for (final turnSamples in turns) {
          final turnOffsetSec = item.offsetSec + (consumedSamples / 16000.0);
          consumedSamples += turnSamples.length;
          final decoded = await _decodeInWorker(
            turnSamples,
            extractEmbedding: enableDiarization,
          );
          var text = '';
          if (useGroqBoost && groqApiKey.trim().isNotEmpty) {
            text = await transcribeFloatSamplesViaGroq(
                  prepareSpeechForAsr(turnSamples),
                  apiKey: groqApiKey.trim(),
                ) ??
                '';
          }
          if (text.isEmpty) {
            text = decoded.text;
          }
          if (text.isNotEmpty) {
            if (enableDiarization) {
              final assign = diarizer.identifyFromSamplesAndEmbedding(
                turnSamples,
                neuralEmbedding: decoded.embedding,
              );
              out.add(VadRecognizedSegment(
                source: 'file',
                text: text,
                speakerId: assign.speakerId,
                speakerLabel: assign.speakerLabel,
                confidence: assign.confidence,
                offsetSeconds: turnOffsetSec,
              ));
            } else {
              out.add(VadRecognizedSegment(
                source: 'video',
                text: text,
                speakerId: '',
                speakerLabel: '',
                confidence: 1.0,
                offsetSeconds: turnOffsetSec,
              ));
            }
          }
        }
        if (rawSegments.isNotEmpty) {
          onProgress?.call(0.5 + ((i + 1) / rawSegments.length) * 0.5);
        }
      }
    } finally {
      tempVad.free();
    }
    return out;
  }

  /// Peak-normalizes quiet speech safely and adds 150ms silence padding on
  /// both ends so ASR models do not clip word boundaries.
  static Float32List prepareSpeechForAsr(Float32List raw) {
    if (raw.isEmpty) return raw;
    double peak = 0.0;
    for (var i = 0; i < raw.length; i++) {
      final a = raw[i].abs();
      if (a > peak) peak = a;
    }

    double gain = 1.0;
    if (peak >= 0.008 && peak < 0.75) {
      gain = math.min(6.0, 0.85 / peak);
    }

    const int padSamples = 2400; // 150 ms @ 16kHz
    final out = Float32List(raw.length + padSamples * 2);
    for (var i = 0; i < raw.length; i++) {
      out[padSamples + i] = (raw[i] * gain).clamp(-1.0, 1.0);
    }
    return out;
  }

  /// Optional Groq Free Whisper Large-v3-Turbo transcription for speech chunks.
  Future<String?> transcribeFloatSamplesViaGroq(
    Float32List samples, {
    required String apiKey,
    String model = 'whisper-large-v3-turbo',
  }) async {
    try {
      final wavBytes = _encodePcm16Wav(samples, sampleRate: 16000);
      final req = http.MultipartRequest(
        'POST',
        Uri.parse('https://api.groq.com/openai/v1/audio/transcriptions'),
      )
        ..headers['Authorization'] = 'Bearer $apiKey'
        ..fields['model'] = model
        ..fields['response_format'] = 'json'
        ..files.add(
          http.MultipartFile.fromBytes(
            'file',
            wavBytes,
            filename: 'chunk.wav',
          ),
        );

      final streamed = await req.send().timeout(const Duration(seconds: 20));
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        return null;
      }
      final data = jsonDecode(body) as Map<String, dynamic>;
      final raw = data['text'] as String? ?? '';
      return _cleanAsrArtifacts(raw);
    } catch (_) {
      return null;
    }
  }

  static Uint8List _encodePcm16Wav(
    Float32List samples, {
    int sampleRate = 16000,
  }) {
    final dataSize = samples.length * 2;
    final bytes = Uint8List(44 + dataSize);
    final bd = ByteData.sublistView(bytes);
    void writeTag(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        bd.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    writeTag(0, 'RIFF');
    bd.setUint32(4, 36 + dataSize, Endian.little);
    writeTag(8, 'WAVE');
    writeTag(12, 'fmt ');
    bd.setUint32(16, 16, Endian.little);
    bd.setUint16(20, 1, Endian.little);
    bd.setUint16(22, 1, Endian.little);
    bd.setUint32(24, sampleRate, Endian.little);
    bd.setUint32(28, sampleRate * 2, Endian.little);
    bd.setUint16(32, 2, Endian.little);
    bd.setUint16(34, 16, Endian.little);
    writeTag(36, 'data');
    bd.setUint32(40, dataSize, Endian.little);
    for (var i = 0; i < samples.length; i++) {
      final pcm = (samples[i].clamp(-1.0, 1.0) * 32767.0).round();
      bd.setInt16(44 + i * 2, pcm, Endian.little);
    }
    return bytes;
  }

  static Float32List pcm16BytesToFloats(Uint8List bytes) {
    final sampleCount = bytes.length ~/ 2;
    final floats = Float32List(sampleCount);
    final bd = ByteData.sublistView(bytes);
    for (var i = 0; i < sampleCount; i++) {
      floats[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return floats;
  }

  static Float32List _resampleLinear(
    Float32List input,
    int srcRate,
    int dstRate,
  ) {
    if (input.isEmpty || srcRate == dstRate) return input;
    final ratio = srcRate / dstRate;
    final outLen = (input.length / ratio).floor();
    final out = Float32List(outLen);
    for (var i = 0; i < outLen; i++) {
      final pos = i * ratio;
      final idx = pos.floor();
      final frac = pos - idx;
      final s0 = input[idx];
      final s1 = (idx + 1 < input.length) ? input[idx + 1] : s0;
      out[i] = s0 + (s1 - s0) * frac;
    }
    return out;
  }

  static String _cleanAsrArtifacts(String raw) {
    final s = raw
        .replaceAll(RegExp(r'<\|[^>]*\|>'), '')
        .replaceAll(RegExp(r'\[(?:MUSIC|BLANK_AUDIO|SILENCE|APPLAUSE|LAUGHTER|NOISE|INAUDIBLE)\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\((?:music|silence|applause|laughter|upbeat music)\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (s == '.' || s == ',' || s == '-' || s.isEmpty) return '';
    return s;
  }

  void dispose() {
    _workerPort?.send('dispose');
    _workerPort = null;
    _workerIsolate?.kill(priority: Isolate.beforeNextEvent);
    _workerIsolate = null;
    _micVad?.free();
    _micVad = null;
    _sysVad?.free();
    _sysVad = null;
    _micWindowBuf.clear();
    _sysWindowBuf.clear();
    _loadedPaths = null;
  }
}
