import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path_provider/path_provider.dart';

import '../models/meeting_models.dart';
import 'security_service.dart';

enum AsrModelFamily {
  parakeetTransducer,
  moonshine,
  whisper,
}

class AsrModelSpec {
  const AsrModelSpec({
    required this.preset,
    required this.displayName,
    required this.subtitle,
    required this.approxSizeLabel,
    required this.archiveUrl,
    required this.folderName,
    required this.family,
    this.whisperLanguage = 'en',
  });

  final AsrModelPreset preset;
  final String displayName;
  final String subtitle;
  final String approxSizeLabel;
  final String archiveUrl;
  final String folderName;
  final AsrModelFamily family;
  final String whisperLanguage;
}

class LocalLlmSpec {
  const LocalLlmSpec({
    required this.preset,
    required this.displayName,
    required this.subtitle,
    required this.approxSizeLabel,
    required this.downloadUrl,
    required this.fileName,
  });

  final LocalLlmPreset preset;
  final String displayName;
  final String subtitle;
  final String approxSizeLabel;
  final String downloadUrl;
  final String fileName;
}

class ResolvedAsrModelPaths {
  const ResolvedAsrModelPaths({
    required this.vadModelPath,
    required this.family,
    required this.tokensPath,
    this.whisperEncoderPath = '',
    this.whisperDecoderPath = '',
    this.whisperLanguage = 'en',
    this.transducerEncoderPath = '',
    this.transducerDecoderPath = '',
    this.transducerJoinerPath = '',
    this.moonshinePreprocessor = '',
    this.moonshineEncoder = '',
    this.moonshineUncachedDecoder = '',
    this.moonshineCachedDecoder = '',
    this.moonshineMergedDecoder = '',
    this.speakerModelPath = '',
  });

  final String vadModelPath;
  final AsrModelFamily family;
  final String tokensPath;
  final String whisperEncoderPath;
  final String whisperDecoderPath;
  final String whisperLanguage;
  final String transducerEncoderPath;
  final String transducerDecoderPath;
  final String transducerJoinerPath;
  final String moonshinePreprocessor;
  final String moonshineEncoder;
  final String moonshineUncachedDecoder;
  final String moonshineCachedDecoder;
  final String moonshineMergedDecoder;
  final String speakerModelPath;
}

class ModelManagerService {
  static const String vadUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.int8.onnx';
  static const String speakerModelUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/nemo_en_titanet_large.onnx';
  static const String speakerModelFilename = 'nemo_en_titanet_large.onnx';

  static const Map<AsrModelPreset, AsrModelSpec> presets = {
    AsrModelPreset.parakeetTdtV2: AsrModelSpec(
      preset: AsrModelPreset.parakeetTdtV2,
      displayName: 'NVIDIA Parakeet TDT 0.6B v2 (English)',
      subtitle:
          'English transcription with punctuation and capitalization. Recommended for meetings.',
      approxSizeLabel: '460 MB',
      archiveUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8.tar.bz2',
      folderName: 'parakeet_tdt_06b_v2',
      family: AsrModelFamily.parakeetTransducer,
    ),
    AsrModelPreset.parakeetTdtV3: AsrModelSpec(
      preset: AsrModelPreset.parakeetTdtV3,
      displayName: 'NVIDIA Parakeet TDT 0.6B v3 (25 Languages)',
      subtitle:
          'Multilingual transcription with native punctuation.',
      approxSizeLabel: '465 MB',
      archiveUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8.tar.bz2',
      folderName: 'parakeet_tdt_06b_v3',
      family: AsrModelFamily.parakeetTransducer,
    ),
    AsrModelPreset.whisperTurbo: AsrModelSpec(
      preset: AsrModelPreset.whisperTurbo,
      displayName: 'OpenAI Whisper Large-v3-Turbo',
      subtitle:
          'High-accuracy 100+ language model (~538 MB) for Hindi, Telugu, accents & multilingual calls.',
      approxSizeLabel: '538 MB',
      archiveUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-turbo.tar.bz2',
      folderName: 'whisper_large_v3_turbo',
      family: AsrModelFamily.whisper,
      whisperLanguage: '',
    ),
    AsrModelPreset.moonshineBaseEn: AsrModelSpec(
      preset: AsrModelPreset.moonshineBaseEn,
      displayName: 'Moonshine v2 Base EN (Fast & Light)',
      subtitle:
          'Much higher accuracy than Tiny while staying fast & lightweight (~106 MB) for Android phones.',
      approxSizeLabel: '106 MB',
      archiveUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-moonshine-base-en-quantized-2026-02-27.tar.bz2',
      folderName: 'moonshine_base_en',
      family: AsrModelFamily.moonshine,
    ),
    AsrModelPreset.whisperBaseEn: AsrModelSpec(
      preset: AsrModelPreset.whisperBaseEn,
      displayName: 'OpenAI Whisper Base EN',
      subtitle: 'Compact Whisper model (~199 MB). Runs 100% offline.',
      approxSizeLabel: '199 MB',
      archiveUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-base.en.tar.bz2',
      folderName: 'whisper_base_en',
      family: AsrModelFamily.whisper,
    ),
    AsrModelPreset.whisperTinyEn: AsrModelSpec(
      preset: AsrModelPreset.whisperTinyEn,
      displayName: 'OpenAI Whisper Tiny EN',
      subtitle: 'Small & fast fallback (~113 MB). Runs 100% offline.',
      approxSizeLabel: '113 MB',
      archiveUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-tiny.en.tar.bz2',
      folderName: 'whisper_tiny_en',
      family: AsrModelFamily.whisper,
    ),
    AsrModelPreset.moonshineTinyEn: AsrModelSpec(
      preset: AsrModelPreset.moonshineTinyEn,
      displayName: 'Moonshine v2 Tiny EN (Ultra-Light)',
      subtitle:
          'Smallest & fastest (~29 MB). Use only on very low-RAM phones.',
      approxSizeLabel: '29 MB',
      archiveUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-moonshine-tiny-en-quantized-2026-02-27.tar.bz2',
      folderName: 'moonshine_tiny_en',
      family: AsrModelFamily.moonshine,
    ),
  };

  static const Map<LocalLlmPreset, LocalLlmSpec> llmPresets = {
    LocalLlmPreset.nemotronBoltE4B: LocalLlmSpec(
      preset: LocalLlmPreset.nemotronBoltE4B,
      displayName: 'NVIDIA Nemotron 3.5 Bolt E4B',
      subtitle: 'Local instruction-following model for source-grounded lessons and structured output.',
      approxSizeLabel: '6.18 GB',
      downloadUrl: 'https://huggingface.co/nvidia/NVIDIA-Nemotron-3.5-Bolt-E4B-4GB/resolve/f42033d1f1cbbb6c01610ee05d33644e7a611f49/Nemotron-3.5-Bolt-E4B-Q4_K_M.gguf',
      fileName: 'Nemotron-3.5-Bolt-E4B-Q4_K_M.gguf',
    ),
    LocalLlmPreset.nemotron3Nano4B: LocalLlmSpec(
      preset: LocalLlmPreset.nemotron3Nano4B,
      displayName: 'NVIDIA Nemotron 3 Nano 4B (Offline Q4_K_M)',
      subtitle:
          'Official NVIDIA Nemotron 3 4B GGUF (~2.64 GB) — writes beginner-friendly summaries, class explanations & key points on Windows, Android, macOS & iOS.',
      approxSizeLabel: '2.64 GB',
      downloadUrl:
          'https://huggingface.co/nvidia/NVIDIA-Nemotron-3-Nano-4B-GGUF/resolve/main/NVIDIA-Nemotron3-Nano-4B-Q4_K_M.gguf',
      fileName: 'NVIDIA-Nemotron3-Nano-4B-Q4_K_M.gguf',
    ),
    LocalLlmPreset.qwen3FourB: LocalLlmSpec(
      preset: LocalLlmPreset.qwen3FourB,
      displayName: 'Qwen3 4B Instruct 2507 (Q4_K_M)',
      subtitle: 'Local 4B educator with a 1.5B topic planner (3.61 GB total).',
      approxSizeLabel: '2.50 GB',
      downloadUrl: 'https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/a06e946bb6b655725eafa393f4a9745d460374c9/Qwen3-4B-Instruct-2507-Q4_K_M.gguf',
      fileName: 'Qwen3-4B-Instruct-2507-Q4_K_M.gguf',
    ),
    LocalLlmPreset.qwen25OneHalfB: LocalLlmSpec(
      preset: LocalLlmPreset.qwen25OneHalfB,
      displayName: 'Qwen 2.5 1.5B Instruct (Q4_K_M)',
      subtitle:
          'Higher-quality reasoning & paraphrasing (~1.04 GB). Great for Windows PCs & 6GB+ RAM phones.',
      approxSizeLabel: '1.04 GB',
      downloadUrl:
          'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf',
      fileName: 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
    ),
    LocalLlmPreset.qwen25HalfB: LocalLlmSpec(
      preset: LocalLlmPreset.qwen25HalfB,
      displayName: 'Qwen 2.5 0.5B Instruct (Q4_K_M)',
      subtitle:
          'Lightweight on-device neural LLM (~470 MB). Writes summaries & key points in its own words offline on phones & PCs.',
      approxSizeLabel: '470 MB',
      downloadUrl:
          'https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf',
      fileName: 'qwen2.5-0.5b-instruct-q4_k_m.gguf',
    ),
  };

  String customModelsRoot = '';

  Future<Directory> getModelsRoot() async {
    final custom = customModelsRoot.trim();
    if (custom.isNotEmpty) {
      try {
        final customDir = Directory(custom);
        if (!await customDir.exists()) {
          await customDir.create(recursive: true);
        }
        return customDir;
      } catch (_) {}
    }
    final support = await getApplicationSupportDirectory();
    final dir =
        Directory('${support.path}${Platform.pathSeparator}echonote_models');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Removes orphaned `.tar.bz2`, `.tar`, and `.part` temp archives (except [keepFilePath]).
  Future<int> cleanupStaleTempFiles({String? keepFilePath}) async {
    final root = await getModelsRoot();
    var freed = 0;
    final normKeep = keepFilePath ?? '';
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final p = entity.path;
      if (p == normKeep) continue;
      final lower = p.toLowerCase();
      if (lower.endsWith('.tar.bz2') ||
          lower.endsWith('.tar.bz2.part') ||
          lower.endsWith('.tar') ||
          lower.endsWith('.part')) {
        try {
          freed += await entity.length();
          await entity.delete();
        } catch (_) {}
      }
    }
    return freed;
  }

  /// Returns total bytes currently used on disk by installed speech, speaker, and LLM models.
  Future<int> getModelsStorageBytes() async {
    final root = await getModelsRoot();
    if (!await root.exists()) return 0;
    var total = 0;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } catch (_) {}
      }
    }
    return total;
  }

  Future<void> deleteAsrPreset(AsrModelPreset preset) async {
    final root = await getModelsRoot();
    final spec = presets[preset]!;
    final modelDir =
        Directory('${root.path}${Platform.pathSeparator}${spec.folderName}');
    if (await modelDir.exists()) {
      await modelDir.delete(recursive: true);
    }
    await cleanupStaleTempFiles();
  }

  Future<void> deleteLlmPreset(LocalLlmPreset preset) async {
    final root = await getModelsRoot();
    final spec = llmPresets[preset]!;
    final file = File(
      '${root.path}${Platform.pathSeparator}llm${Platform.pathSeparator}${spec.fileName}',
    );
    if (await file.exists()) {
      await file.delete();
    }
    await cleanupStaleTempFiles();
  }

  Future<int> clearAllModels() async {
    final before = await getModelsStorageBytes();
    final root = await getModelsRoot();
    if (await root.exists()) {
      await for (final entity in root.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    }
    return before;
  }

  Future<bool> isPresetReady(AsrModelPreset preset) async {
    final resolved = await resolveModelPaths(preset);
    return resolved != null;
  }

  Future<bool> isLlmPresetReady(LocalLlmPreset preset) async {
    final path = await resolveLlmModelPath(preset);
    return path != null;
  }

  Future<String?> resolveLlmModelPath(LocalLlmPreset preset) async {
    final root = await getModelsRoot();
    final spec = llmPresets[preset]!;
    final file = File(
      '${root.path}${Platform.pathSeparator}llm${Platform.pathSeparator}${spec.fileName}',
    );
    if (await file.exists() && await file.length() > 10 * 1024 * 1024) {
      return file.path;
    }
    return null;
  }

  Future<String> resolveSpeakerModelPath() async {
    final root = await getModelsRoot();
    for (final fname in const [
      speakerModelFilename,
      'nemo_en_titanet_small.onnx',
      'wespeaker_en_voxceleb_resnet34_LM.onnx',
    ]) {
      final f = File('${root.path}${Platform.pathSeparator}$fname');
      if (await f.exists() && await f.length() > 1000000) {
        return f.path;
      }
    }
    return '';
  }

  Future<String> ensureSpeakerModel({
    void Function(double progress, String status)? onProgress,
  }) async {
    final root = await getModelsRoot();
    final preferred =
        File('${root.path}${Platform.pathSeparator}$speakerModelFilename');
    if (await preferred.exists() && await preferred.length() > 1000000) {
      return preferred.path;
    }
    final dest = preferred;
    final part =
        File('${root.path}${Platform.pathSeparator}$speakerModelFilename.part');
    try {
      onProgress?.call(
        0.04,
        'Downloading NVIDIA NeMo TitaNet-Large Speaker ID model (97 MB)...',
      );
      await _downloadToFile(speakerModelUrl, part, (p) {
        onProgress?.call(
          0.04 + p * 0.92,
          'Downloading Speaker Diarization model (${(p * 100).toStringAsFixed(0)}%)...',
        );
      });
      if (await dest.exists()) await dest.delete();
      await part.rename(dest.path);
      return dest.path;
    } finally {
      if (await part.exists()) await part.delete();
    }
  }

  Future<ResolvedAsrModelPaths?> resolveModelPaths(
      AsrModelPreset preset) async {
    final root = await getModelsRoot();
    final vadFile =
        File('${root.path}${Platform.pathSeparator}silero_vad.int8.onnx');
    if (!await vadFile.exists() || await vadFile.length() < 50000) {
      return null;
    }
    final speakerPath = await resolveSpeakerModelPath();

    final spec = presets[preset]!;
    final modelDir =
        Directory('${root.path}${Platform.pathSeparator}${spec.folderName}');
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

    bool isWeightFile(String n) => n.endsWith('.onnx') || n.endsWith('.ort');
    String findPreferredWeight(String part) {
      final int8 = findMatch(
        (n) => (n.endsWith('.int8.onnx') || n.endsWith('.int8.ort')) && n.contains(part),
      );
      if (int8.isNotEmpty) return int8;
      return findMatch((n) => isWeightFile(n) && n.contains(part));
    }

    switch (spec.family) {
      case AsrModelFamily.parakeetTransducer:
        final encoder = findPreferredWeight('encoder');
        final decoder = findPreferredWeight('decoder');
        final joiner = findPreferredWeight('joiner');
        if (encoder.isEmpty || decoder.isEmpty || joiner.isEmpty) return null;

        return ResolvedAsrModelPaths(
          vadModelPath: vadFile.path,
          family: AsrModelFamily.parakeetTransducer,
          tokensPath: tokens,
          transducerEncoderPath: encoder,
          transducerDecoderPath: decoder,
          transducerJoinerPath: joiner,
          speakerModelPath: speakerPath,
        );

      case AsrModelFamily.moonshine:
        final merged = findMatch(
          (n) => isWeightFile(n) && n.contains('merged'),
        );
        final encoder = findMatch(
          (n) =>
              isWeightFile(n) &&
              (n.contains('encoder') || n.contains('encode')) &&
              !n.contains('decoder'),
        );
        final preprocess = findMatch(
          (n) => isWeightFile(n) && n.contains('preprocess'),
        );
        final uncached = findMatch(
          (n) => isWeightFile(n) && n.contains('uncached'),
        );
        final cached = findMatch(
          (n) =>
              isWeightFile(n) &&
              n.contains('cached') &&
              !n.contains('uncached'),
        );

        if (encoder.isEmpty) return null;
        if (merged.isEmpty && (uncached.isEmpty || cached.isEmpty)) return null;

        return ResolvedAsrModelPaths(
          vadModelPath: vadFile.path,
          family: AsrModelFamily.moonshine,
          tokensPath: tokens,
          moonshinePreprocessor: preprocess,
          moonshineEncoder: encoder,
          moonshineUncachedDecoder: uncached,
          moonshineCachedDecoder: cached,
          moonshineMergedDecoder: merged,
          speakerModelPath: speakerPath,
        );

      case AsrModelFamily.whisper:
        final encoder = findPreferredWeight('encoder');
        final decoder = findPreferredWeight('decoder');

        if (encoder.isEmpty || decoder.isEmpty) return null;

        return ResolvedAsrModelPaths(
          vadModelPath: vadFile.path,
          family: AsrModelFamily.whisper,
          tokensPath: tokens,
          whisperEncoderPath: encoder,
          whisperDecoderPath: decoder,
          whisperLanguage: spec.whisperLanguage,
          speakerModelPath: speakerPath,
        );
    }
  }

  Future<void> downloadPreset(
    AsrModelPreset preset, {
    required void Function(double progress, String status) onProgress,
  }) async {
    final root = await getModelsRoot();

    // 1. Download Silero VAD if missing
    final vadFile =
        File('${root.path}${Platform.pathSeparator}silero_vad.int8.onnx');
    if (!await vadFile.exists() || await vadFile.length() < 50000) {
      onProgress(
          0.02, 'Downloading Silero VAD (Deep Learning speech detector)...');
      await _downloadToFile(vadUrl, vadFile, (p) {
        onProgress(0.02 + p * 0.05, 'Downloading Silero VAD...');
      });
    }

    // 2. Download Speaker Diarization model (TitaNet-Small 38 MB) if missing
    final existingSpeaker = await resolveSpeakerModelPath();
    if (existingSpeaker.isEmpty) {
      await ensureSpeakerModel(
        onProgress: (p, msg) => onProgress(0.06 + p * 0.08, msg),
      );
    }

    // 3. Download ASR model archive
    final spec = presets[preset]!;
    final modelDir =
        Directory('${root.path}${Platform.pathSeparator}${spec.folderName}');
    final tmpArchive =
        File('${root.path}${Platform.pathSeparator}${spec.folderName}.tar.bz2');
    final tmpPart = File('${tmpArchive.path}.part');
    await cleanupStaleTempFiles(keepFilePath: tmpPart.path);

    if (await modelDir.exists()) {
      await modelDir.delete(recursive: true);
    }
    await modelDir.create(recursive: true);

    try {
      onProgress(0.08,
          'Downloading ${spec.displayName} (${spec.approxSizeLabel})...');
      await _downloadToFile(spec.archiveUrl, tmpArchive, (p) {
        onProgress(
          0.08 + p * 0.72,
          'Downloading ${spec.displayName} (${(p * 100).toStringAsFixed(0)}%)...',
        );
      });

      onProgress(0.82, 'Extracting neural model weights...');
      await _extractTarBz2InIsolate(tmpArchive.path, modelDir.path);
      onProgress(1.0, '${spec.displayName} ready offline!');
    } catch (e) {
      if (await modelDir.exists()) {
        await modelDir.delete(recursive: true);
      }
      rethrow;
    } finally {
      if (await tmpArchive.exists()) {
        await tmpArchive.delete();
      }
      if (await tmpPart.exists()) {
        await tmpPart.delete();
      }
    }
  }

  Future<String> downloadLlmPreset(
    LocalLlmPreset preset, {
    required void Function(double progress, String status) onProgress,
  }) async {
    if (preset == LocalLlmPreset.qwen3FourB &&
        await resolveLlmModelPath(LocalLlmPreset.qwen25OneHalfB) == null) {
      await downloadLlmPreset(LocalLlmPreset.qwen25OneHalfB, onProgress: onProgress);
    }
    final root = await getModelsRoot();
    final llmDir = Directory('${root.path}${Platform.pathSeparator}llm');
    if (!await llmDir.exists()) {
      await llmDir.create(recursive: true);
    }

    final spec = llmPresets[preset]!;
    final finalFile =
        File('${llmDir.path}${Platform.pathSeparator}${spec.fileName}');
    final tmpFile =
        File('${llmDir.path}${Platform.pathSeparator}${spec.fileName}.part');
    await cleanupStaleTempFiles(keepFilePath: tmpFile.path);

    try {
      onProgress(0.02,
          'Downloading ${spec.displayName} (${spec.approxSizeLabel})...');
      await _downloadToFile(spec.downloadUrl, tmpFile, (p) {
        onProgress(
          0.02 + p * 0.96,
          'Downloading ${spec.displayName} (${(p * 100).toStringAsFixed(0)}%)...',
        );
      });
      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await tmpFile.rename(finalFile.path);
      onProgress(1.0, '${spec.displayName} ready offline!');
      return finalFile.path;
    } catch (_) {
      // Keep partial download for resumable retry unless storage error occurs.
      rethrow;
    }
  }

  static int? parseTotalSizeFromHeaders(
    HttpHeaders headers, {
    required int statusCode,
    required int resumeOffset,
  }) {
    final cr = headers.value(HttpHeaders.contentRangeHeader);
    if (statusCode == 206 && cr != null) {
      final slash = cr.lastIndexOf('/');
      if (slash != -1) {
        final totalStr = cr.substring(slash + 1).trim();
        final parsed = int.tryParse(totalStr);
        if (parsed != null && parsed > 0) return parsed;
      }
    }
    final cl = headers.contentLength;
    if (cl > 0) {
      return statusCode == 206 ? resumeOffset + cl : cl;
    }
    return null;
  }

  Future<HttpClientResponse> _openResumableResponse(
    HttpClient client,
    String initialUrl,
    int offset,
  ) async {
    var currentUri = SecurityService.validateHttpsDownloadUrl(initialUrl);
    for (var hop = 0; hop < 6; hop++) {
      final req = await client.getUrl(currentUri);
      req.followRedirects = false;
      if (offset > 0) {
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      }
      final resp = await req.close();
      if (resp.statusCode == HttpStatus.movedPermanently ||
          resp.statusCode == HttpStatus.found ||
          resp.statusCode == HttpStatus.seeOther ||
          resp.statusCode == HttpStatus.temporaryRedirect ||
          resp.statusCode == HttpStatus.permanentRedirect) {
        await resp.drain<void>();
        final loc = resp.headers.value(HttpHeaders.locationHeader);
        if (loc == null || loc.isEmpty) {
          throw HttpException('Redirect missing Location header (${resp.statusCode})');
        }
        currentUri = currentUri.resolve(loc);
        currentUri = SecurityService.validateHttpsDownloadUrl(currentUri.toString());
        continue;
      }
      return resp;
    }
    throw const HttpException('Too many redirects while downloading model.');
  }

  Future<void> _downloadToFile(
    String url,
    File dest,
    void Function(double progress) onProgress,
  ) async {
    SecurityService.validateHttpsDownloadUrl(url);
    final partFile = dest.path.endsWith('.part') ? dest : File('${dest.path}.part');
    if (!await partFile.parent.exists()) {
      await partFile.parent.create(recursive: true);
    }

    const maxAttempts = 10;
    Object? lastError;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 25)
        ..idleTimeout = const Duration(seconds: 45);
      try {
        var received = await partFile.exists() ? await partFile.length() : 0;
        final resp = await _openResumableResponse(client, url, received);

        if (resp.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
            received > 0) {
          await resp.drain<void>();
          if (partFile.path != dest.path) {
            if (await dest.exists()) await dest.delete();
            await partFile.rename(dest.path);
          }
          onProgress(1.0);
          return;
        }

        if (resp.statusCode != HttpStatus.ok &&
            resp.statusCode != HttpStatus.partialContent) {
          await resp.drain<void>();
          throw HttpException('Download failed with HTTP ${resp.statusCode}');
        }

        final isPartial = resp.statusCode == HttpStatus.partialContent;
        if (!isPartial && received > 0) {
          received = 0;
        }

        final total = parseTotalSizeFromHeaders(
              resp.headers,
              statusCode: resp.statusCode,
              resumeOffset: received,
            ) ??
            0;

        var bytesSinceFlush = 0;
        final sink = partFile.openWrite(
          mode: isPartial ? FileMode.append : FileMode.writeOnly,
        );
        try {
          await for (final chunk in resp) {
            sink.add(chunk);
            received += chunk.length;
            bytesSinceFlush += chunk.length;
            // Flush every 4 MB so 460 MB-2.57 GB downloads keep RAM < 8 MB.
            if (bytesSinceFlush >= 4 * 1024 * 1024) {
              await sink.flush();
              bytesSinceFlush = 0;
            }
            if (total > 0) {
              onProgress((received / total).clamp(0.0, 1.0));
            }
          }
          await sink.flush();
        } finally {
          await sink.close();
        }

        if (total > 0 && received < total) {
          throw HttpException(
            'Incomplete download ($received/$total bytes); resuming...',
          );
        }

        if (partFile.path != dest.path) {
          if (await dest.exists()) {
            await dest.delete();
          }
          await partFile.rename(dest.path);
        }
        onProgress(1.0);
        return;
      } catch (e) {
        lastError = e;
        final msg = e.toString().toLowerCase();
        // Do not retry blocked hosts, HTTP 4xx, or out-of-disk-space errors.
        final nonRetryable = msg.contains('blocked') ||
            msg.contains('no space left') ||
            msg.contains('disk full') ||
            msg.contains('errno = 28') ||
            msg.contains('errno = 112') ||
            msg.contains('http 40');
        if (nonRetryable || attempt == maxAttempts) {
          rethrow;
        }
        await Future<void>.delayed(Duration(seconds: attempt.clamp(1, 5)));
      } finally {
        client.close(force: true);
      }
    }
    throw lastError ?? const HttpException('Model download failed after retries.');
  }
}

Future<void> _extractTarBz2InIsolate(String archivePath, String outPath) {
  return extractTarBz2InIsolate(archivePath, outPath);
}

Future<void> extractTarBz2InIsolate(String archivePath, String outPath) {
  return Isolate.run(
    () => SecurityService.safeExtractTarBz2(archivePath, outPath),
  );
}
