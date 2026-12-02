import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'model_manager_service.dart';

class VadRecognizedSegment {
  VadRecognizedSegment({required this.source, required this.text});

  final String source;
  final String text;
}

class _DecodeRequest {
  _DecodeRequest({
    required this.id,
    required this.samples,
    required this.replyPort,
  });

  final int id;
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

  Isolate? _workerIsolate;
  SendPort? _workerPort;
  int _nextReqId = 0;

  final List<double> _micWindowBuf = [];
  final List<double> _sysWindowBuf = [];

  bool get isReady => _workerPort != null && _micVad != null;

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

    final threads = Platform.isAndroid ? 2 : 4;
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
    try {
      sherpa.initBindings();
      final offlineModelConfig =
          _buildOfflineModelConfig(args.paths, args.threads);

      recognizer = sherpa.OfflineRecognizer(
        sherpa.OfflineRecognizerConfig(model: offlineModelConfig),
      );
    } catch (e) {
      args.readyPort.send(e.toString());
      return;
    }

    final inbox = ReceivePort();
    args.readyPort.send(inbox.sendPort);

    inbox.listen((message) {
      if (message == 'dispose') {
        recognizer?.free();
        recognizer = null;
        inbox.close();
        return;
      }
      if (message is _DecodeRequest && recognizer != null) {
        try {
          final stream = recognizer!.createStream();
          stream.acceptWaveform(samples: message.samples, sampleRate: 16000);
          recognizer!.decode(stream);
          final text = recognizer!.getResult(stream).text.trim();
          stream.free();
          message.replyPort.send(text);
        } catch (e) {
          message.replyPort.send('');
        }
      }
    });
  }

  Future<String> _decodeInWorker(Float32List samples) async {
    final port = _workerPort;
    if (port == null) return '';
    final reply = ReceivePort();
    port.send(
      _DecodeRequest(
        id: _nextReqId++,
        samples: samples,
        replyPort: reply.sendPort,
      ),
    );
    final res = await reply.first;
    reply.close();
    return res is String ? _cleanAsrArtifacts(res) : '';
  }

  /// Accepts a 16kHz PCM16 byte chunk from either 'mic' or 'system', feeds it
  /// through Silero VAD, and decodes completed speech segments.
  Future<List<VadRecognizedSegment>> processAudioChunk({
    required String source,
    required Uint8List pcm16Bytes,
    String groqApiKey = '',
    bool useGroqBoost = false,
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
    );
  }

  Future<List<VadRecognizedSegment>> flushAll({
    String groqApiKey = '',
    bool useGroqBoost = false,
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
  }) async {
    if (_workerPort == null) return const [];

    final out = <VadRecognizedSegment>[];
    while (!vad.isEmpty()) {
      final seg = vad.front();
      vad.pop();
      if (seg.samples.length < 3200) continue; // skip tiny <0.2s blips

      final prepared = prepareSpeechForAsr(seg.samples);
      var text = '';
      if (useGroqBoost && groqApiKey.trim().isNotEmpty) {
        text = await transcribeFloatSamplesViaGroq(
              prepared,
              apiKey: groqApiKey.trim(),
            ) ??
            '';
      }
      if (text.isEmpty) {
        text = await _decodeInWorker(prepared);
      }
      if (text.isNotEmpty) {
        out.add(VadRecognizedSegment(source: source, text: text));
      }
    }
    return out;
  }

  /// Transcribes an existing WAV file (any PCM16 rate/channels) offline
  /// (or with optional Groq Whisper Large-v3-Turbo free boost).
  Future<List<VadRecognizedSegment>> transcribeWavFile(
    String wavPath, {
    void Function(double progress)? onProgress,
    String groqApiKey = '',
    bool useGroqBoost = false,
  }) async {
    if (!isReady || _loadedPaths == null) {
      throw StateError('Speech recognition model is not loaded yet.');
    }
    _ensureBindings();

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

      final segments = <Float32List>[];
      while (!tempVad.isEmpty()) {
        final seg = tempVad.front();
        tempVad.pop();
        if (seg.samples.length >= 3200) {
          segments.add(prepareSpeechForAsr(seg.samples));
        }
      }

      for (var i = 0; i < segments.length; i++) {
        var text = '';
        if (useGroqBoost && groqApiKey.trim().isNotEmpty) {
          text = await transcribeFloatSamplesViaGroq(
                segments[i],
                apiKey: groqApiKey.trim(),
              ) ??
              '';
        }
        if (text.isEmpty) {
          text = await _decodeInWorker(segments[i]);
        }
        if (text.isNotEmpty) {
          out.add(VadRecognizedSegment(source: 'file', text: text));
        }
        if (segments.isNotEmpty) {
          onProgress?.call(0.5 + ((i + 1) / segments.length) * 0.5);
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
