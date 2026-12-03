import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

class NativeAudioChunk {
  NativeAudioChunk({
    required this.source,
    required this.pcm16,
    required this.rms,
  });

  final String source;
  final Uint8List pcm16;
  final double rms;
}

class PlatformCapabilities {
  const PlatformCapabilities({
    required this.platform,
    required this.supportsSystemLoopback,
    required this.supportsTray,
    required this.supportsBackgroundService,
  });

  final String platform;
  final bool supportsSystemLoopback;
  final bool supportsTray;
  final bool supportsBackgroundService;
}

class AudioPlatformService {
  static const MethodChannel _method = MethodChannel('com.echonote/audio');
  static const EventChannel _audioStream =
      EventChannel('com.echonote/audio_stream');
  static const EventChannel _eventStream =
      EventChannel('com.echonote/audio_events');

  Stream<NativeAudioChunk>? _cachedAudioStream;
  Stream<String>? _cachedEventStream;

  Stream<NativeAudioChunk> get audioChunks {
    _cachedAudioStream ??= _audioStream.receiveBroadcastStream().map((event) {
      final map = Map<Object?, Object?>.from(event as Map);
      return NativeAudioChunk(
        source: map['source'] as String? ?? 'mic',
        pcm16: map['pcm16'] as Uint8List? ?? Uint8List(0),
        rms: (map['rms'] as num?)?.toDouble() ?? 0.0,
      );
    });
    return _cachedAudioStream!;
  }

  Stream<String> get controlEvents {
    _cachedEventStream ??= _eventStream
        .receiveBroadcastStream()
        .map((event) => event?.toString() ?? '');
    return _cachedEventStream!;
  }

  Future<bool> ensurePermissions({bool captureMic = true}) async {
    if (!Platform.isAndroid) return true;
    if (captureMic) {
      final mic = await Permission.microphone.request();
      if (!mic.isGranted) return false;
    }
    // Notification permission for foreground service banner on Android 13+
    await Permission.notification.request();
    return true;
  }

  Future<PlatformCapabilities> getCapabilities() async {
    try {
      final raw = await _method.invokeMethod<Map<Object?, Object?>>(
        'getCapabilities',
      );
      if (raw == null) {
        return PlatformCapabilities(
          platform: Platform.operatingSystem,
          supportsSystemLoopback: Platform.isWindows || Platform.isMacOS,
          supportsTray: Platform.isWindows || Platform.isMacOS,
          supportsBackgroundService: Platform.isAndroid ||
              Platform.isIOS ||
              Platform.isWindows ||
              Platform.isMacOS,
        );
      }
      return PlatformCapabilities(
        platform: raw['platform'] as String? ?? Platform.operatingSystem,
        supportsSystemLoopback: raw['supportsSystemLoopback'] as bool? ??
            (Platform.isWindows || Platform.isMacOS),
        supportsTray:
            raw['supportsTray'] as bool? ?? (Platform.isWindows || Platform.isMacOS),
        supportsBackgroundService:
            raw['supportsBackgroundService'] as bool? ?? true,
      );
    } catch (_) {
      return PlatformCapabilities(
        platform: Platform.operatingSystem,
        supportsSystemLoopback: Platform.isWindows || Platform.isMacOS,
        supportsTray: Platform.isWindows || Platform.isMacOS,
        supportsBackgroundService: Platform.isAndroid ||
            Platform.isIOS ||
            Platform.isWindows ||
            Platform.isMacOS,
      );
    }
  }

  Future<bool> startCapture({
    required bool captureMic,
    required bool captureSystem,
  }) async {
    final res = await _method.invokeMethod<bool>('startCapture', {
      'captureMic': captureMic,
      'captureSystem': captureSystem,
    });
    return res ?? false;
  }

  Future<void> stopCapture() async {
    await _method.invokeMethod<void>('stopCapture');
  }

  Future<void> pauseCapture() async {
    await _method.invokeMethod<void>('pauseCapture');
  }

  Future<void> resumeCapture() async {
    await _method.invokeMethod<void>('resumeCapture');
  }

  Future<void> moveToBackground() async {
    await _method.invokeMethod<void>('moveToBackground');
  }

  Future<void> setHideOnClose(bool enabled) async {
    if (!Platform.isWindows && !Platform.isMacOS) return;
    await _method.invokeMethod<void>('setHideOnClose', enabled);
  }

  Future<void> openFolder(String folderPath) async {
    if (Platform.isWindows || Platform.isMacOS) {
      await _method.invokeMethod<void>('openFolder', folderPath);
    }
  }
}
