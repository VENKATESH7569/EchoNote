import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/meeting_models.dart';

class AsrModelSpec {
  const AsrModelSpec({
    required this.preset,
    required this.displayName,
    required this.subtitle,
    required this.approxSizeLabel,
    required this.archiveUrl,
    required this.folderName,
    required this.isMoonshine,
  });

  final AsrModelPreset preset;
  final String displayName;
  final String subtitle;
  final String approxSizeLabel;
  final String archiveUrl;
  final String folderName;
  final bool isMoonshine;
}

class ResolvedAsrModelPaths {
  const ResolvedAsrModelPaths({
    required this.vadModelPath,
    required this.isMoonshine,
    required this.tokensPath,
    this.whisperEncoderPath = '',
    this.whisperDecoderPath = '',
    this.moonshinePreprocessor = '',
    this.moonshineEncoder = '',
    this.moonshineUncachedDecoder = '',
    this.moonshineCachedDecoder = '',
    this.moonshineMergedDecoder = '',
  });

  final String vadModelPath;
  final bool isMoonshine;
  final String tokensPath;
  final String whisperEncoderPath;
  final String whisperDecoderPath;
  final String moonshinePreprocessor;
  final String moonshineEncoder;
  final String moonshineUncachedDecoder;
  final String moonshineCachedDecoder;
  final String moonshineMergedDecoder;
}

class ModelManagerService {
  static const String vadUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.int8.onnx';

  static const Map<AsrModelPreset, AsrModelSpec> presets = {
    AsrModelPreset.moonshineTinyEn: AsrModelSpec(
      preset: AsrModelPreset.moonshineTinyEn,
      displayName: 'Moonshine Tiny EN (Quantized)',
      subtitle: 'Fastest & lightest (~30 MB). Ideal for Android phones & laptops.',
      approxSizeLabel: '30 MB',
      archiveUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-moonshine-tiny-en-quantized-2026-02-27.tar.bz2',
      folderName: 'moonshine_tiny_en',
      isMoonshine: true,
    ),
    AsrModelPreset.whisperTinyEn: AsrModelSpec(
      preset: AsrModelPreset.whisperTinyEn,
      displayName: 'OpenAI Whisper Tiny EN',
      subtitle: 'Balanced accuracy & speed (~118 MB). Runs 100% offline.',
      approxSizeLabel: '118 MB',
      archiveUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-tiny.en.tar.bz2',
      folderName: 'whisper_tiny_en',
      isMoonshine: false,
    ),
    AsrModelPreset.whisperBaseEn: AsrModelSpec(
      preset: AsrModelPreset.whisperBaseEn,
      displayName: 'OpenAI Whisper Base EN',
      subtitle: 'Higher accuracy for multi-speaker meetings (~208 MB).',
      approxSizeLabel: '208 MB',
      archiveUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-base.en.tar.bz2',
      folderName: 'whisper_base_en',
      isMoonshine: false,
    ),
  };

  Future<Directory> getModelsRoot() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}${Platform.pathSeparator}echonote_models');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<bool> isPresetReady(AsrModelPreset preset) async {
    final resolved = await resolveModelPaths(preset);
    return resolved != null;
  }

  Future<ResolvedAsrModelPaths?> resolveModelPaths(AsrModelPreset preset) async {
    final root = await getModelsRoot();
    final vadFile = File('${root.path}${Platform.pathSeparator}silero_vad.int8.onnx');
    if (!await vadFile.exists() || await vadFile.length() < 50000) {
      return null;
    }

    final spec = presets[preset]!;
    final modelDir = Directory('${root.path}${Platform.pathSeparator}${spec.folderName}');
    if (!await modelDir.exists()) return null;

    final allFiles = await modelDir
        .list(recursive: true)
        .where((e) => e is File)
        .cast<File>()
        .toList();

    String findMatch(bool Function(String lowerName) test) {
      for (final f in allFiles) {
        final name = f.uri.pathSegments.last.toLowerCase();
        if (test(name)) return f.path;
      }
      return '';
    }

    final tokens = findMatch((n) => n.endsWith('tokens.txt'));
    if (tokens.isEmpty) return null;

    if (spec.isMoonshine) {
      final merged = findMatch(
        (n) => n.endsWith('.onnx') && n.contains('merged'),
      );
      final encoder = findMatch(
        (n) =>
            n.endsWith('.onnx') &&
            (n.contains('encoder') || n.contains('encode')) &&
            !n.contains('decoder'),
      );
      final preprocess = findMatch(
        (n) => n.endsWith('.onnx') && n.contains('preprocess'),
      );
      final uncached = findMatch(
        (n) => n.endsWith('.onnx') && n.contains('uncached'),
      );
      final cached = findMatch(
        (n) =>
            n.endsWith('.onnx') &&
            n.contains('cached') &&
            !n.contains('uncached'),
      );

      if (encoder.isEmpty) return null;
      if (merged.isEmpty && (uncached.isEmpty || cached.isEmpty)) return null;

      return ResolvedAsrModelPaths(
        vadModelPath: vadFile.path,
        isMoonshine: true,
        tokensPath: tokens,
        moonshinePreprocessor: preprocess,
        moonshineEncoder: encoder,
        moonshineUncachedDecoder: uncached,
        moonshineCachedDecoder: cached,
        moonshineMergedDecoder: merged,
      );
    } else {
      final encoder = findMatch(
            (n) => n.endsWith('.int8.onnx') && n.contains('encoder'),
          ).isNotEmpty
          ? findMatch((n) => n.endsWith('.int8.onnx') && n.contains('encoder'))
          : findMatch((n) => n.endsWith('.onnx') && n.contains('encoder'));

      final decoder = findMatch(
            (n) => n.endsWith('.int8.onnx') && n.contains('decoder'),
          ).isNotEmpty
          ? findMatch((n) => n.endsWith('.int8.onnx') && n.contains('decoder'))
          : findMatch((n) => n.endsWith('.onnx') && n.contains('decoder'));

      if (encoder.isEmpty || decoder.isEmpty) return null;

      return ResolvedAsrModelPaths(
        vadModelPath: vadFile.path,
        isMoonshine: false,
        tokensPath: tokens,
        whisperEncoderPath: encoder,
        whisperDecoderPath: decoder,
      );
    }
  }

  Future<void> downloadPreset(
    AsrModelPreset preset, {
    required void Function(double progress, String status) onProgress,
  }) async {
    final root = await getModelsRoot();

    // 1. Download Silero VAD if missing
    final vadFile = File('${root.path}${Platform.pathSeparator}silero_vad.int8.onnx');
    if (!await vadFile.exists() || await vadFile.length() < 50000) {
      onProgress(0.02, 'Downloading Silero VAD (Deep Learning speech detector)...');
      await _downloadToFile(vadUrl, vadFile, (p) {
        onProgress(0.02 + p * 0.05, 'Downloading Silero VAD...');
      });
    }

    // 2. Download ASR model archive
    final spec = presets[preset]!;
    final modelDir = Directory('${root.path}${Platform.pathSeparator}${spec.folderName}');
    if (await modelDir.exists()) {
      await modelDir.delete(recursive: true);
    }
    await modelDir.create(recursive: true);

    final tmpArchive = File('${root.path}${Platform.pathSeparator}${spec.folderName}.tar.bz2');
    try {
      onProgress(0.08, 'Downloading ${spec.displayName} (${spec.approxSizeLabel})...');
      await _downloadToFile(spec.archiveUrl, tmpArchive, (p) {
        onProgress(0.08 + p * 0.72, 'Downloading ${spec.displayName} (${(p * 100).toStringAsFixed(0)}%)...');
      });

      onProgress(0.82, 'Extracting neural model weights...');
      await _extractTarBz2InIsolate(tmpArchive.path, modelDir.path);
      onProgress(1.0, '${spec.displayName} ready offline!');
    } finally {
      if (await tmpArchive.exists()) {
        await tmpArchive.delete();
      }
    }
  }

  Future<void> _downloadToFile(
    String url,
    File dest,
    void Function(double progress) onProgress,
  ) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url));
      final response = await client.send(request);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('Download failed with HTTP ${response.statusCode}');
      }
      final total = response.contentLength ?? 0;
      var received = 0;
      final sink = dest.openWrite();
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress((received / total).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
      await sink.close();
    } finally {
      client.close();
    }
  }
}

Future<void> _extractTarBz2InIsolate(String archivePath, String outPath) {
  return extractTarBz2InIsolate(archivePath, outPath);
}

Future<void> extractTarBz2InIsolate(String archivePath, String outPath) {
  return Isolate.run(() => extractFileToDisk(archivePath, outPath));
}
