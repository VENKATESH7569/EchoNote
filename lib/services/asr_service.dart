import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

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

  Future<void> loadModels(ResolvedAsrModelPaths paths) async {
    dispose();
    _ensureBindings();

    final threads = Platform.isAndroid ? 2 : 4;
    final vadConfig = sherpa.VadModelConfig(
      sileroVad: sherpa.SileroVadModelConfig(
        model: paths.vadModelPath,
        threshold: 0.45,
        minSilenceDuration: 0.65,
        minSpeechDuration: 0.30,
        windowSize: 512,
        maxSpeechDuration: 18.0,
      ),
      sampleRate: 16000,
      numThreads: 1,
      provider: 'cpu',
      debug: false,
    );

    _micVad = sherpa.VoiceActivityDetector(
      config: vadConfig,
      bufferSizeInSeconds: 60.0,
    );
    _sysVad = sherpa.VoiceActivityDetector(
      config: vadConfig,
      bufferSizeInSeconds: 60.0,
    );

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

  static void _asrWorkerEntry(_LoadWorkerArgs args) {
    sherpa.OfflineRecognizer? recognizer;
    try {
      sherpa.initBindings();
      final paths = args.paths;
      final offlineModelConfig = paths.isMoonshine
          ? sherpa.OfflineModelConfig(
              moonshine: sherpa.OfflineMoonshineModelConfig(
                preprocessor: paths.moonshinePreprocessor,
                encoder: paths.moonshineEncoder,
                uncachedDecoder: paths.moonshineUncachedDecoder,
                cachedDecoder: paths.moonshineCachedDecoder,
                mergedDecoder: paths.moonshineMergedDecoder,
              ),
              tokens: paths.tokensPath,
              modelType: 'moonshine',
              numThreads: args.threads,
              provider: 'cpu',
              debug: false,
            )
          : sherpa.OfflineModelConfig(
              whisper: sherpa.OfflineWhisperModelConfig(
                encoder: paths.whisperEncoderPath,
                decoder: paths.whisperDecoderPath,
                language: 'en',
                task: 'transcribe',
              ),
              tokens: paths.tokensPath,
              modelType: 'whisper',
              numThreads: args.threads,
              provider: 'cpu',
              debug: false,
            );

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

    return _drainVadSegments(vad, source);
  }

  Future<List<VadRecognizedSegment>> flushAll() async {
    final results = <VadRecognizedSegment>[];
    if (_micVad != null) {
      _micVad!.flush();
      results.addAll(await _drainVadSegments(_micVad!, 'mic'));
    }
    if (_sysVad != null) {
      _sysVad!.flush();
      results.addAll(await _drainVadSegments(_sysVad!, 'system'));
    }
    _micWindowBuf.clear();
    _sysWindowBuf.clear();
    return results;
  }

  Future<List<VadRecognizedSegment>> _drainVadSegments(
    sherpa.VoiceActivityDetector vad,
    String source,
  ) async {
    if (_workerPort == null) return const [];

    final out = <VadRecognizedSegment>[];
    while (!vad.isEmpty()) {
      final seg = vad.front();
      vad.pop();
      if (seg.samples.length < 3200) continue; // skip tiny <0.2s blips

      final text = await _decodeInWorker(seg.samples);
      if (text.isNotEmpty) {
        out.add(VadRecognizedSegment(source: source, text: text));
      }
    }
    return out;
  }

  /// Transcribes an existing WAV file (any PCM16 rate/channels) offline.
  Future<List<VadRecognizedSegment>> transcribeWavFile(
    String wavPath, {
    void Function(double progress)? onProgress,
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

    final tempVad = sherpa.VoiceActivityDetector(
      config: sherpa.VadModelConfig(
        sileroVad: sherpa.SileroVadModelConfig(
          model: _loadedPaths!.vadModelPath,
          threshold: 0.45,
          minSilenceDuration: 0.65,
          minSpeechDuration: 0.30,
          windowSize: 512,
          maxSpeechDuration: 18.0,
        ),
        sampleRate: 16000,
        numThreads: 1,
        provider: 'cpu',
        debug: false,
      ),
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
          segments.add(seg.samples);
        }
      }

      for (var i = 0; i < segments.length; i++) {
        final text = await _decodeInWorker(segments[i]);
        if (text.isNotEmpty) {
          out.add(VadRecognizedSegment(source: 'file', text: text));
        }
        onProgress?.call(0.5 + ((i + 1) / segments.length) * 0.5);
      }
    } finally {
      tempVad.free();
    }
    return out;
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
        .replaceAll(RegExp(r'\[.*?\]'), '')
        .replaceAll(RegExp(r'\(.*?\)'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (s == '.' || s == ',' || s.length < 2) return '';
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
