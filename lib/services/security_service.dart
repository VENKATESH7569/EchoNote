import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/services.dart';

class SecurityService {
  static const MethodChannel _channel = MethodChannel('com.echonote/audio');

  static const Set<String> _trustedDownloadHosts = {
    'github.com',
    'githubusercontent.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
    'raw.githubusercontent.com',
    'huggingface.co',
    'hf.co',
    'cdn-lfs.huggingface.co',
    'cdn-lfs-us-1.huggingface.co',
    'cas-bridge.xethub.hf.co',
    'integrate.api.nvidia.com',
    'api.nvidia.com',
    'api.groq.com',
    'generativelanguage.googleapis.com',
    'en.wikipedia.org',
    'upload.wikimedia.org',
  };

  static final RegExp _secretPattern = RegExp(
    r'(Bearer\s+[A-Za-z0-9._\-]{8,}|nvapi-[A-Za-z0-9_\-]{8,}|gsk_[A-Za-z0-9_\-]{8,}|AIza[A-Za-z0-9_\-]{12,}|sk-[A-Za-z0-9_\-]{12,})',
    caseSensitive: false,
  );

  static String redactSensitiveText(String text) {
    if (text.isEmpty) return '';
    return text.replaceAll(_secretPattern, '[REDACTED_SECRET]');
  }

  static Uri validateHttpsDownloadUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https') {
      throw const HttpException('Blocked insecure non-HTTPS model URL.');
    }
    final host = uri.host.toLowerCase();
    final trusted = host.isNotEmpty &&
        (_trustedDownloadHosts.contains(host) ||
            _trustedDownloadHosts.any((d) => host.endsWith('.$d')));
    if (!trusted) {
      throw HttpException('Blocked untrusted download host: $host');
    }
    return uri;
  }

  static String validateOllamaUrl(String url) {
    final raw = url.trim().isEmpty ? 'http://localhost:11434' : url.trim();
    final normalized =
        raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
    final uri = Uri.tryParse(normalized);
    if (uri == null) return 'http://localhost:11434';
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    if (scheme == 'https') return normalized;
    if (scheme == 'http' &&
        (host == 'localhost' || host == '127.0.0.1' || host == '::1')) {
      return normalized;
    }
    throw const HttpException(
      'Remote Ollama URL must use https:// (http:// is allowed only on localhost).',
    );
  }

  static void safeExtractTarBz2(String archivePath, String outPath) {
    final rootDir = Directory(outPath).absolute;
    if (!rootDir.existsSync()) {
      rootDir.createSync(recursive: true);
    }
    final rootUri = rootDir.uri.normalizePath().path;

    // Stream bzip2 -> tar entry-by-entry directly from disk to disk so large
    // neural model archives (460-540 MB) extract in <16 MB RAM without OOM.
    final input = InputFileStream(archivePath);
    try {
      final tarStream = BZip2Decoder().decodeLazy(input, verify: true);
      TarDecoder().decodeStream(
        tarStream,
        verify: false,
        throwOnError: true,
        keepEntries: false,
        callback: (file) {
          if (file.isSymbolicLink) {
            return;
          }
          final rel = file.name.replaceAll('\\', '/').trim();
          if (rel.isEmpty ||
              rel.startsWith('/') ||
              rel.contains('..') ||
              rel.contains(':')) {
            throw PathAccessException(
              rel,
              const OSError('Blocked unsafe archive entry path'),
            );
          }

          final targetPath =
              '${rootDir.path}${Platform.pathSeparator}${rel.replaceAll('/', Platform.pathSeparator)}';
          final normalizedTarget =
              File(targetPath).absolute.uri.normalizePath().path;
          if (!normalizedTarget.startsWith(rootUri)) {
            throw PathAccessException(
              rel,
              const OSError('Blocked archive path traversal outside target root'),
            );
          }

          if (file.isFile) {
            final outFile = File(targetPath);
            outFile.parent.createSync(recursive: true);
            final outStream = OutputFileStream(targetPath);
            try {
              file.writeContent(outStream, freeMemory: true);
            } finally {
              outStream.closeSync();
            }
          } else {
            Directory(targetPath).createSync(recursive: true);
          }
        },
      );
    } finally {
      input.closeSync();
    }
  }

  Future<void> saveSecrets(Map<String, String> secrets) async {
    try {
      await _channel.invokeMethod<void>(
        'saveEncryptedSecrets',
        jsonEncode(secrets),
      );
    } on MissingPluginException {
      // Headless unit test environment
    } catch (_) {}
  }

  Future<Map<String, String>> loadSecrets() async {
    try {
      final raw = await _channel.invokeMethod<String>('loadEncryptedSecrets');
      if (raw == null || raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, v?.toString() ?? ''));
    } on MissingPluginException {
      return {};
    } catch (_) {
      return {};
    }
  }

  Future<void> wipeSecrets() async {
    try {
      await _channel.invokeMethod<void>('wipeEncryptedSecrets');
    } on MissingPluginException {
      // Headless unit test environment
    } catch (_) {}
  }
}
