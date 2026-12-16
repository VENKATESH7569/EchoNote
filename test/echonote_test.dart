import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:echonote/models/meeting_models.dart';
import 'package:echonote/services/asr_service.dart';
import 'package:echonote/services/audio_platform_service.dart';
import 'package:echonote/services/diagram_generator.dart';
import 'package:echonote/services/docx_exporter.dart';
import 'package:echonote/services/llm_service.dart';
import 'package:echonote/services/meeting_coordinator.dart';
import 'package:echonote/services/meeting_storage_service.dart';
import 'package:echonote/services/model_manager_service.dart';
import 'package:echonote/services/nlp_summarizer_service.dart';
import 'package:echonote/services/security_service.dart';
import 'package:echonote/services/speaker_diarizer.dart';
import 'package:echonote/ui/doc_options_dialog.dart';
import 'package:echonote/ui/live_listener_tab.dart';
import 'package:echonote/ui/models_settings_tab.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAudioPlatform extends AudioPlatformService {
  bool paused = false;
  bool capturing = false;
  bool failStart = false;
  bool? lastPermissionMic;
  bool? lastStartMic;
  bool? lastStartSystem;
  final StreamController<NativeAudioChunk> chunkController =
      StreamController<NativeAudioChunk>.broadcast();

  @override
  Stream<NativeAudioChunk> get audioChunks => chunkController.stream;

  @override
  Future<bool> ensurePermissions({bool captureMic = true}) async {
    lastPermissionMic = captureMic;
    return true;
  }

  @override
  Future<void> setHideOnClose(bool enabled) async {}

  @override
  Future<bool> startCapture({
    required bool captureMic,
    required bool captureSystem,
  }) async {
    if (failStart) return false;
    capturing = true;
    paused = false;
    lastStartMic = captureMic;
    lastStartSystem = captureSystem;
    return captureMic || captureSystem;
  }

  @override
  Future<void> pauseCapture() async {
    paused = true;
  }

  @override
  Future<void> resumeCapture() async {
    paused = false;
  }

  @override
  Future<void> stopCapture() async {
    capturing = false;
    paused = false;
  }
}

class _DirModelManager extends ModelManagerService {
  _DirModelManager(this.root);
  final Directory root;

  @override
  Future<Directory> getModelsRoot() async => root;
}

class _FakeModelManager extends ModelManagerService {
  _FakeModelManager(this.root);
  final Directory root;

  @override
  Future<Directory> getModelsRoot() async => root;

  @override
  Future<ResolvedAsrModelPaths?> resolveModelPaths(
    AsrModelPreset preset,
  ) async =>
      null;
}

Future<String> readGuideText(String path) async {
  final file = File(path);
  expect(path, endsWith('explanation.pdf'));
  expect(latin1.decode((await file.readAsBytes()).take(5).toList()), '%PDF-');
  final result = Platform.isWindows && File('.venv/Scripts/python.exe').existsSync()
      ? await Process.run('.venv/Scripts/python.exe', ['-X','utf8','-c',
          'import sys; from PySide6.QtGui import QGuiApplication; from PySide6.QtPdf import QPdfDocument; app=QGuiApplication([]); d=QPdfDocument(); d.load(sys.argv[1]); print(" ".join(d.getAllText(i).text() for i in range(d.pageCount())))',path])
      : await Process.run('pdftotext', ['-layout', path, '-']);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  return result.stdout.toString().replaceAll(RegExp(r'\s+'), ' ');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('workflow SVG preserves labeled branches and escaped source names', () async {
    final folder = await Directory.systemTemp.createTemp('echonote-workflow');
    addTearDown(() => folder.delete(recursive: true));
    const topic = TopicExplanation(topic: 'Cooling water', timestampRange: '',
        simpleMeaning: 'Water can freeze.', howSpeakerExplained: '', realExample: '',
        diagramSpec: DiagramSpec(diagramType: 'process', title: 'Water & ice', caption: 'Phase changes',
            nodes: [DiagramNode(id: 'liquid', label: 'Liquid water'), DiagramNode(id: 'ice', label: 'Ice')],
            edges: [DiagramEdge(src: 'liquid', dst: 'ice', label: 'freezes'),
                    DiagramEdge(src: 'ice', dst: 'liquid', label: 'melts')]));
    await DiagramGenerator.generateTopicVisuals(targetDir: folder, title: topic.topic, topics: [topic]);
    final svg = await File('${folder.path}/diagrams/topic_1.svg').readAsString();
    expect(svg, contains('Water &amp; ice'));
    expect(svg, contains('Liquid water'));
    expect(svg, contains('freezes'));
    expect(svg, contains('melts'));
  });
  test('class export preserves the analyzed topics without injecting subject-pack lessons', () async {
    final tmp = await Directory.systemTemp.createTemp('echonote-study');
    addTearDown(() => tmp.delete(recursive: true));
    final start = DateTime(2026, 12, 8);
    final turns = [
      'Power Query records Applied Steps.',
      'Append the monthly sales.',
      'Merge matching keys.',
      'Compare inner join with left anti and right anti.',
    ].asMap().entries.map((e) => TranscriptSegment(
      timestamp: start.add(Duration(minutes: e.key)),
      offsetSeconds: e.key * 60.0,
      source: 'system',
      text: e.value,
    )).toList();
    final analyzed = NlpSummarizerService().analyze(turns);
    final record = await MeetingStorageService().saveFinalMeeting(
      draftFolder: null, customRoot: tmp.path, startedAt: start,
      endedAt: start.add(const Duration(minutes: 4)), segments: turns,
      analysis: analyzed,
    );
    final text = await readGuideText(record.explanationPath);
    expect(text, isNot(contains('Six join kinds with the same two inputs')));
    for (final lesson in analyzed.topicExplanations) {
      expect(text, contains(lesson.topic));
    }
  });
  group('NlpSummarizerService', () {
    test('extracts topic-based title, summary, decisions, highlights, and todos', () {
      final nlp = NlpSummarizerService();
      final base = DateTime(2026, 11, 29, 10, 0);
      final segments = [
        TranscriptSegment(
          timestamp: base,
          source: 'system',
          text:
              'Today we are reviewing the backend API migration and database latency.',
        ),
        TranscriptSegment(
          timestamp: base.add(const Duration(seconds: 20)),
          source: 'mic',
          text:
              'Important takeaway: our Postgres connection pool hit a critical bottleneck under load.',
        ),
        TranscriptSegment(
          timestamp: base.add(const Duration(seconds: 40)),
          source: 'system',
          text:
              'We agreed to upgrade PgBouncer and finalized the rollout schedule for Tuesday.',
        ),
        TranscriptSegment(
          timestamp: base.add(const Duration(seconds: 60)),
          source: 'mic',
          text:
              'Action item: I will update the Terraform config and share the load test report by Friday.',
        ),
      ];

      final res = nlp.analyze(segments);
      expect(res.meetingTitle, isNotEmpty);
      expect(res.folderSlug, isNotEmpty);
      expect(res.folderSlug.contains(' '), isFalse);
      expect(res.executiveSummary, isNotEmpty);
      expect(
        res.decisionsMade.any((d) => d.toLowerCase().contains('pgbouncer')),
        isTrue,
      );
      expect(
        res.actionItems.any((a) => a.toLowerCase().contains('terraform')),
        isTrue,
      );
      expect(
        res.risksAndBlockers.any((r) => r.toLowerCase().contains('bottleneck')),
        isTrue,
      );
    });
  });

  group('MeetingStorageService', () {
    test('creates content-named folder containing exact 3 markdown files', () async {
      final tempRoot = await Directory.systemTemp.createTemp('echonote_test_');
      try {
        final storage = MeetingStorageService();
        final nlp = NlpSummarizerService();
        final started = DateTime(2026, 11, 29, 14, 30);
        final ended = started.add(const Duration(minutes: 15));
        final segments = [
          TranscriptSegment(
            timestamp: started,
            source: 'system',
            text:
                'Let us review the Android release checklist and security audit.',
          ),
          TranscriptSegment(
            timestamp: started.add(const Duration(minutes: 2)),
            source: 'mic',
            text:
                'We decided to ship the Android APK after updating the foreground service permissions.',
          ),
          TranscriptSegment(
            timestamp: started.add(const Duration(minutes: 4)),
            source: 'mic',
            text:
                'I will run the integration tests and upload the build tomorrow.',
          ),
        ];

        final analysis = nlp.analyze(segments);
        final draft = await storage.createDraftFolder(
          started,
          customRoot: tempRoot.path,
        );
        await storage.writeIncrementalNotes(
          draft,
          startedAt: started,
          segments: segments,
        );

        final record = await storage.saveFinalMeeting(
          draftFolder: draft,
          startedAt: started,
          endedAt: ended,
          segments: segments,
          analysis: analysis,
          customRoot: tempRoot.path,
        );

        expect(Directory(record.folderPath).existsSync(), isTrue);
        expect(record.folderName.startsWith('2026-11-29_14-30_'), isTrue);
        expect(File(record.fullNotesPath).existsSync(), isTrue);
        expect(File(record.summaryPath).existsSync(), isTrue);
        expect(File(record.highlightsPath).existsSync(), isTrue);

        final fullContent = await File(record.fullNotesPath).readAsString();
        final summaryContent = await File(record.summaryPath).readAsString();
        final highlightsContent = await File(record.highlightsPath).readAsString();

        expect(fullContent, contains('Android release checklist'));
        expect(summaryContent, contains('Executive Summary'));
        expect(highlightsContent, contains('- [ ]'));

        final loaded = await storage.loadAllMeetings(customRoot: tempRoot.path);
        expect(loaded.length, 1);
        expect(loaded.first.id, record.id);
      } finally {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });
  });

  group('LlmService', () {
    test('falls back cleanly to Offline ML when offlineMlOnly is selected', () async {
      final llm = LlmService();
      final segments = [
        TranscriptSegment(
          timestamp: DateTime(2026, 11, 29, 9, 0),
          source: 'mic',
          text: 'We need to finalize the quarterly budget by Thursday.',
        ),
      ];
      final result = await llm.analyzeMeeting(
        segments,
        EchoNoteSettings(llmBackend: LlmBackendMode.offlineMlOnly),
      );
      expect(result.engineUsed, contains('Offline ML'));
      expect(result.actionItems, isNotEmpty);
    });

    test('splitTranscriptIntoChunks covers entire meeting without dropping middle', () {
      final lines = List.generate(
        80,
        (i) => '[10:00:${(i % 60).toString().padLeft(2, "0")}] Speaker: Point number $i about roadmap and milestones.',
      );
      final transcript = lines.join('\n');
      final chunks = LlmService.splitTranscriptIntoChunks(
        transcript,
        maxChars: 1200,
        overlapChars: 150,
      );
      expect(chunks.length, greaterThan(2));
      final joined = chunks.join('\n');
      expect(joined, contains('Point number 0'));
      expect(joined, contains('Point number 40'));
      expect(joined, contains('Point number 79'));
    });

    test('NlpSummarizerService strips filler and synthesizes summary across whole meeting', () {
      final nlp = NlpSummarizerService();
      final base = DateTime(2026, 12, 2, 10, 0);
      final segments = [
        TranscriptSegment(
          timestamp: base,
          source: 'system',
          text: 'Um, yeah, so today we reviewed mobile onboarding performance and login latency.',
        ),
        TranscriptSegment(
          timestamp: base.add(const Duration(minutes: 5)),
          source: 'mic',
          text: 'You know, basically our token refresh takes three seconds because of redundant database calls.',
        ),
        TranscriptSegment(
          timestamp: base.add(const Duration(minutes: 10)),
          source: 'system',
          text: 'We decided to add Redis session caching for faster authentication.',
        ),
        TranscriptSegment(
          timestamp: base.add(const Duration(minutes: 15)),
          source: 'mic',
          text: 'I will benchmark the Redis cache and share latency metrics by Friday.',
        ),
      ];
      final res = nlp.analyze(segments);
      expect(res.executiveSummary.toLowerCase(), contains('this session focused on'));
      expect(res.executiveSummary.toLowerCase(), isNot(contains('um,')));
      expect(res.actionItems.first, contains('Owner: You'));
      expect(res.actionItems.first, contains('by Friday'));
    });
  });

  group('ModelManagerService isolate extraction', () {
    test('extractTarBz2InIsolate extracts archive without unsendable closure errors', () async {
      final tempDir = await Directory.systemTemp.createTemp('echonote_bz2_');
      try {
        final archive = Archive()
          ..addFile(ArchiveFile.string('model/tokens.txt', 'hello\nworld\n'));
        final tarBytes = TarEncoder().encode(archive);
        final bz2Bytes = BZip2Encoder().encode(tarBytes);

        final bz2File = File('${tempDir.path}${Platform.pathSeparator}test.tar.bz2');
        await bz2File.writeAsBytes(bz2Bytes);

        final outDir = Directory('${tempDir.path}${Platform.pathSeparator}out');
        await outDir.create();

        await extractTarBz2InIsolate(bz2File.path, outDir.path);
        final extracted = File('${outDir.path}${Platform.pathSeparator}model${Platform.pathSeparator}tokens.txt');
        expect(extracted.existsSync(), isTrue);
        expect(await extracted.readAsString(), contains('hello'));
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });

  group('Pause & Resume UI and Coordinator', () {
    testWidgets('shows Pause Listening and switches to Resume Listening on tap',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final tempRoot = await tester.runAsync(
        () => Directory.systemTemp.createTemp('echonote_ui_'),
      );
      final fakePlatform = _FakeAudioPlatform();
      final coordinator = (await tester.runAsync(() async {
        final c = MeetingCoordinator(
          platform: fakePlatform,
          modelManager: _FakeModelManager(tempRoot!),
        );
        await c.updateSettings(
          EchoNoteSettings(
            customMeetingsRoot: tempRoot.path,
            llmBackend: LlmBackendMode.offlineMlOnly,
            saveAudioBackup: false,
          ),
        );
        return c;
      }))!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: coordinator,
              builder: (_, _) => LiveListenerTab(
                coordinator: coordinator,
                onNavigateToModels: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('Start Meeting Listener'), findsOneWidget);
      fakePlatform.failStart = true;
      await tester.runAsync(() => coordinator.startListening());
      await tester.pump();
      expect(find.text('Retry audio capture'), findsOneWidget);
      fakePlatform.failStart = false;
      await tester.runAsync(() => coordinator.retryFailed());
      await tester.pump();

      expect(coordinator.status, ListenerStatus.listening);
      expect(find.text('Pause Listening'), findsOneWidget);
      expect(find.text('Stop & Save'), findsOneWidget);

      await tester.ensureVisible(find.text('Pause Listening'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pause Listening'));
      await tester.pump();

      expect(coordinator.status, ListenerStatus.paused);
      expect(fakePlatform.paused, isTrue);
      expect(find.text('Resume Listening'), findsOneWidget);

      await tester.ensureVisible(find.text('Resume Listening'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume Listening'));
      await tester.pump();

      expect(coordinator.status, ListenerStatus.listening);
      expect(fakePlatform.paused, isFalse);
      expect(find.text('Pause Listening'), findsOneWidget);

      final rec = await tester.runAsync(() => coordinator.stopAndGenerateNotes());
      expect(rec, isNotNull);
      expect(coordinator.status, ListenerStatus.idle);

      await tester.runAsync(() async {
        await fakePlatform.chunkController.close();
        coordinator.dispose();
        if (await tempRoot!.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });
    });

    testWidgets(
        'Audio Source selector supports System Only and strictly blocks mic/background audio',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final tempRoot = await tester.runAsync(
        () => Directory.systemTemp.createTemp('echonote_src_'),
      );
      final fakePlatform = _FakeAudioPlatform();
      final coordinator = (await tester.runAsync(() async {
        final c = MeetingCoordinator(
          platform: fakePlatform,
          modelManager: _FakeModelManager(tempRoot!),
        );
        await c.updateSettings(
          EchoNoteSettings(
            customMeetingsRoot: tempRoot.path,
            llmBackend: LlmBackendMode.offlineMlOnly,
            saveAudioBackup: true,
          ),
        );
        return c;
      }))!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: coordinator,
              builder: (_, _) => LiveListenerTab(
                coordinator: coordinator,
                onNavigateToModels: () {},
              ),
            ),
          ),
        ),
      );

      expect(coordinator.settings.audioCaptureMode, AudioCaptureMode.systemAndMic);

      await tester.ensureVisible(find.text('System Only'));
      await tester.tap(find.text('System Only'));
      await tester.pump();

      expect(coordinator.settings.audioCaptureMode, AudioCaptureMode.systemOnly);
      expect(coordinator.settings.captureMic, isFalse);
      expect(coordinator.settings.captureSystemAudio, isTrue);

      await tester.runAsync(() => coordinator.startListening());
      await tester.pump();

      expect(fakePlatform.lastPermissionMic, isFalse);
      expect(fakePlatform.lastStartMic, isFalse);
      expect(fakePlatform.lastStartSystem, isTrue);

      // Emit a mic chunk while System Only is selected -> must be completely ignored!
      await tester.runAsync(() async {
        fakePlatform.chunkController.add(
          NativeAudioChunk(
            source: 'mic',
            pcm16: Uint8List.fromList([10, 20, 30, 40]),
            rms: 0.75,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      expect(coordinator.currentRms, 0.0);

      // Emit a system audio chunk -> accepted cleanly!
      await tester.runAsync(() async {
        fakePlatform.chunkController.add(
          NativeAudioChunk(
            source: 'system',
            pcm16: Uint8List.fromList([50, 60, 70, 80]),
            rms: 0.42,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      expect(coordinator.currentRms, closeTo(0.42, 0.001));

      final rec = await tester.runAsync(() => coordinator.stopAndGenerateNotes());
      expect(rec, isNotNull);

      await tester.runAsync(() async {
        await fakePlatform.chunkController.close();
        coordinator.dispose();
        if (await tempRoot!.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });
    });
  });

  group('Top Free ASR Presets & Audio Preprocessing', () {
    test('defaults to Parakeet TDT 0.6B v2 and includes Whisper Turbo + Moonshine Base', () {
      expect(EchoNoteSettings().asrPreset, AsrModelPreset.parakeetTdtV2);
      expect(
        ModelManagerService.presets[AsrModelPreset.parakeetTdtV2]!.family,
        AsrModelFamily.parakeetTransducer,
      );
      expect(
        ModelManagerService.presets[AsrModelPreset.parakeetTdtV3]!.family,
        AsrModelFamily.parakeetTransducer,
      );
      expect(
        ModelManagerService.presets[AsrModelPreset.whisperTurbo]!.family,
        AsrModelFamily.whisper,
      );
      expect(
        ModelManagerService.presets[AsrModelPreset.moonshineBaseEn]!.family,
        AsrModelFamily.moonshine,
      );
    });

    test('resolveModelPaths handles both .ort Moonshine v2 files and Parakeet transducer files', () async {
      final root = await Directory.systemTemp.createTemp('echonote_resolve_');
      try {
        await File('${root.path}${Platform.pathSeparator}silero_vad.int8.onnx')
            .writeAsBytes(List<int>.filled(60000, 1));

        final moonDir = Directory(
          '${root.path}${Platform.pathSeparator}moonshine_tiny_en${Platform.pathSeparator}sub',
        );
        await moonDir.create(recursive: true);
        await File('${moonDir.path}${Platform.pathSeparator}tokens.txt').writeAsString('a 0');
        await File('${moonDir.path}${Platform.pathSeparator}encoder_model.ort').writeAsBytes([1]);
        await File('${moonDir.path}${Platform.pathSeparator}decoder_model_merged.ort').writeAsBytes([1]);

        final pDir = Directory(
          '${root.path}${Platform.pathSeparator}parakeet_tdt_06b_v2${Platform.pathSeparator}sub',
        );
        await pDir.create(recursive: true);
        await File('${pDir.path}${Platform.pathSeparator}tokens.txt').writeAsString('a 0');
        await File('${pDir.path}${Platform.pathSeparator}encoder.int8.onnx').writeAsBytes([1]);
        await File('${pDir.path}${Platform.pathSeparator}decoder.int8.onnx').writeAsBytes([1]);
        await File('${pDir.path}${Platform.pathSeparator}joiner.int8.onnx').writeAsBytes([1]);

        final mm = _DirModelManager(root);
        final resolvedMoon = await mm.resolveModelPaths(AsrModelPreset.moonshineTinyEn);
        expect(resolvedMoon, isNotNull);
        expect(resolvedMoon!.moonshineEncoder, endsWith('encoder_model.ort'));
        expect(resolvedMoon.moonshineMergedDecoder, endsWith('decoder_model_merged.ort'));

        final resolvedParakeet = await mm.resolveModelPaths(AsrModelPreset.parakeetTdtV2);
        expect(resolvedParakeet, isNotNull);
        expect(resolvedParakeet!.family, AsrModelFamily.parakeetTransducer);
        expect(resolvedParakeet.transducerEncoderPath, endsWith('encoder.int8.onnx'));
        expect(resolvedParakeet.transducerJoinerPath, endsWith('joiner.int8.onnx'));
      } finally {
        if (await root.exists()) {
          await root.delete(recursive: true);
        }
      }
    });

    test('prepareSpeechForAsr pads 150ms silence boundaries and safely boosts quiet audio', () {
      final raw = Float32List.fromList([0.05, -0.05, 0.1, -0.1]);
      final prepared = AsrService.prepareSpeechForAsr(raw);
      expect(prepared.length, raw.length + 4800);
      expect(prepared.first, 0.0);
      expect(prepared.last, 0.0);
      // 0.1 peak -> scaled up by 6.0x (capped at 6x) -> 0.6
      expect(prepared[2402], closeTo(0.6, 0.001));
    });
  });

  group('Speaker Diarizer, Nemotron 4 & Manage Speakers (Android + Windows Parity)', () {
    Float32List synthVoice(List<double> freqs, {double sec = 2.0}) {
      final n = (SpeakerDiarizer.sampleRate * sec).round();
      final out = Float32List(n);
      for (var i = 0; i < n; i++) {
        final t = i / SpeakerDiarizer.sampleRate;
        double s = 0.0;
        for (var k = 0; k < freqs.length; k++) {
          s += (0.25 / (k + 1)) * math.sin(2.0 * math.pi * freqs[k] * t);
        }
        out[i] = s * (0.55 + 0.45 * math.sin(2.0 * math.pi * 3.8 * t));
      }
      return out;
    }

    test('SpeakerDiarizer distinguishes multiple speakers and stays consistent', () {
      final diarizer = SpeakerDiarizer();
      final v1 = synthVoice([130, 380, 900]);
      final v2 = synthVoice([310, 920, 2300]);
      final v3 = synthVoice([650, 1950, 4100]);

      final a1 = diarizer.identifyFromSamplesAndEmbedding(v1);
      final a1Again = diarizer.identifyFromSamplesAndEmbedding(v1);
      final a2 = diarizer.identifyFromSamplesAndEmbedding(v2);
      final a3 = diarizer.identifyFromSamplesAndEmbedding(v3);

      expect(a1.speakerLabel, 'Person 1');
      expect(a1Again.speakerId, a1.speakerId);
      expect(a2.speakerLabel, 'Person 2');
      expect(a3.speakerLabel, 'Person 3');
    });

    test('SpeakerDiarizer neural multi-exemplar + reclusterSegments merges duplicates and guards short turns', () {
      final diarizer = SpeakerDiarizer();
      final longTurn = synthVoice([200, 600, 1400], sec: 2.3);
      final shortTurn = synthVoice([200, 600, 1400], sec: 1.0);

      Float32List vec(double a, double b, double c) =>
          Float32List.fromList([a, b, c, 0.0, 0.0, 0.0]);

      // Speaker 1 anchors cleanly
      final s1 = diarizer.identifyFromSamplesAndEmbedding(
        longTurn,
        neuralEmbedding: vec(0.98, 0.20, 0.0),
      );
      expect(s1.speakerId, 'spk_1');

      // Short <1.9s variation NEVER creates duplicate Person 2
      final shortSame = diarizer.identifyFromSamplesAndEmbedding(
        shortTurn,
        neuralEmbedding: vec(0.75, 0.45, 0.0),
      );
      expect(shortSame.speakerId, 'spk_1');

      // Truly distinct Speaker 2 (>=1.9s clean) creates Person 2
      final s2 = diarizer.identifyFromSamplesAndEmbedding(
        longTurn,
        neuralEmbedding: vec(0.05, 0.05, 0.99),
      );
      expect(s2.speakerId, 'spk_2');

      // Early shifted sample of Speaker 1 (cos ~0.34 vs Turn 1) temporarily mints spk_3,
      // then a bridge turn (cos ~0.75 to s1 AND ~0.87 to edge) joins spk_1 -> reclusterSegments merges spk_3 into spk_1!
      final edge = diarizer.identifyFromSamplesAndEmbedding(
        longTurn,
        neuralEmbedding: vec(0.15, 0.98, 0.0),
      );
      expect(edge.speakerId, 'spk_3');

      final bridge = diarizer.identifyFromSamplesAndEmbedding(
        longTurn,
        neuralEmbedding: vec(0.60, 0.80, 0.0),
      );

      final segs = [
        TranscriptSegment(timestamp: DateTime(2026), source: 'system', text: 'turn 1', speakerId: s1.speakerId, speakerLabel: s1.speakerLabel),
        TranscriptSegment(timestamp: DateTime(2026), source: 'system', text: 'short', speakerId: shortSame.speakerId, speakerLabel: shortSame.speakerLabel),
        TranscriptSegment(timestamp: DateTime(2026), source: 'system', text: 'turn 2', speakerId: s2.speakerId, speakerLabel: s2.speakerLabel),
        TranscriptSegment(timestamp: DateTime(2026), source: 'system', text: 'edge', speakerId: edge.speakerId, speakerLabel: edge.speakerLabel),
        TranscriptSegment(timestamp: DateTime(2026), source: 'system', text: 'bridge', speakerId: bridge.speakerId, speakerLabel: bridge.speakerLabel),
      ];
      final profs = diarizer.reclusterSegments(segs);
      expect(profs.length, 2);
      expect(segs[0].speakerId, 'spk_1');
      expect(segs[1].speakerId, 'spk_1');
      expect(segs[2].speakerId, 'spk_2');
      expect(segs[3].speakerId, 'spk_1');
      expect(segs[4].speakerId, 'spk_1');
    });

    test('MeetingStorageService applySpeakerUpdates renames speakers globally across 3 Markdown files', () async {
      final tmp = await Directory.systemTemp.createTemp('echonote_spk_dart_');
      try {
        final storage = MeetingStorageService();
        final nlp = NlpSummarizerService();
        final start = DateTime(2026, 12, 3, 10, 0);
        final segs = [
          TranscriptSegment(
            timestamp: start,
            source: 'system',
            speakerId: 'spk_1',
            speakerLabel: 'Person 1',
            text: 'I will complete the API migration by Friday.',
          ),
          TranscriptSegment(
            timestamp: start.add(const Duration(seconds: 6)),
            source: 'system',
            speakerId: 'spk_2',
            speakerLabel: 'Person 2',
            text: 'I will verify the dashboard accuracy today.',
          ),
        ];
        final rec = await storage.saveFinalMeeting(
          draftFolder: null,
          startedAt: start,
          endedAt: start.add(const Duration(minutes: 2)),
          segments: segs,
          analysis: nlp.analyze(segs),
          customRoot: tmp.path,
        );
        final renamed = await storage.applySpeakerUpdates(
          record: rec,
          renameMap: {'spk_1': 'Venkatesh', 'spk_2': 'Rahul'},
        );
        expect(renamed.speakers['spk_1']!.displayName, 'Venkatesh');
        final fullMd = await File(renamed.fullNotesPath).readAsString();
        final highMd = await File(renamed.highlightsPath).readAsString();
        expect(fullMd, contains('Venkatesh:'));
        expect(fullMd, contains('Rahul:'));
        expect(fullMd, isNot(contains('Person 1:')));
        expect(highMd, contains('Venkatesh'));
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    test('Nemotron 3 Ultra NIM, Nemotron 3 Nano 4B GGUF & top model auto-selection are wired cleanly', () {
      expect(
        ModelManagerService.llmPresets[LocalLlmPreset.nemotron3Nano4B]!.fileName,
        'NVIDIA-Nemotron3-Nano-4B-Q4_K_M.gguf',
      );
      expect(
        EchoNoteSettings().nvidiaModel,
        'nvidia/nemotron-3-ultra-550b-a55b',
      );

      // Legacy config automatically upgrades to top models cleanly
      final upgraded = EchoNoteSettings.fromJsonString('''{
        "asrPreset": "whisperTinyEn",
        "localLlmPreset": "nemotron4Mini4B",
        "nvidiaModel": "nvidia/llama-3.3-nemotron-super-49b-v1.5"
      }''');
      expect(upgraded.asrPreset, AsrModelPreset.parakeetTdtV2);
      expect(upgraded.localLlmPreset, LocalLlmPreset.nemotron3Nano4B);
      expect(upgraded.nvidiaModel, 'nvidia/nemotron-3-ultra-550b-a55b');

      final s = EchoNoteSettings(
        llmBackend: LlmBackendMode.nvidiaNim,
        localLlmPreset: LocalLlmPreset.nemotron3Nano4B,
        noteMode: AppMode.video,
      );
      final decoded = EchoNoteSettings.fromJsonString(s.toJsonString());
      expect(decoded.llmBackend, LlmBackendMode.nvidiaNim);
      expect(decoded.localLlmPreset, LocalLlmPreset.nemotron3Nano4B);
      expect(decoded.noteMode, AppMode.video);
    });

    test('SecurityService enforces HTTPS allowlist, safe Ollama URLs, secret redaction & Tar-Slip guard', () {
      expect(
        SecurityService.validateHttpsDownloadUrl(
          'https://huggingface.co/nvidia/test/model.gguf',
        ).scheme,
        'https',
      );
      expect(
        SecurityService.validateHttpsDownloadUrl(
          'https://us.aws.cdn.hf.co/repos/nemotron.gguf',
        ).scheme,
        'https',
      );
      expect(
        SecurityService.validateHttpsDownloadUrl(
          'https://release-assets.githubusercontent.com/model.onnx',
        ).scheme,
        'https',
      );
      expect(
        () => SecurityService.validateHttpsDownloadUrl('http://huggingface.co/m.gguf'),
        throwsA(isA<HttpException>()),
      );
      expect(
        () => SecurityService.validateHttpsDownloadUrl('https://evil.example.com/a.gguf'),
        throwsA(isA<HttpException>()),
      );
      expect(
        SecurityService.validateOllamaUrl('http://localhost:11434'),
        'http://localhost:11434',
      );
      expect(
        () => SecurityService.validateOllamaUrl('http://remote-host.example.com:11434'),
        throwsA(isA<HttpException>()),
      );
      final redacted = SecurityService.redactSensitiveText(
        'Error: Authorization Bearer gsk_testtoken12345 failed with nvapi-xyz987654321',
      );
      expect(redacted, isNot(contains('gsk_testtoken12345')));
      expect(redacted, isNot(contains('nvapi-xyz987654321')));

      final tmpDir = Directory.systemTemp.createTempSync('echonote_sec_');
      try {
        final tarArchive = Archive();
        final data = [1, 2, 3];
        tarArchive.addFile(ArchiveFile('../escape.txt', data.length, data));
        final bz2 = BZip2Encoder().encode(TarEncoder().encode(tarArchive));
        final archiveFile = File('${tmpDir.path}/evil.tar.bz2')..writeAsBytesSync(bz2);
        expect(
          () => SecurityService.safeExtractTarBz2(archiveFile.path, '${tmpDir.path}/out'),
          throwsA(isA<PathAccessException>()),
        );
      } finally {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      }
    });

    test('Video & Meeting elapsed timestamps format as MM:SS / HH:MM:SS and persist across modes', () async {
      final t0 = DateTime(2026, 12, 3, 16, 30, 12);
      final s0 = TranscriptSegment(
        timestamp: t0,
        source: 'video',
        text: 'Video intro starts right now.',
        offsetSeconds: 0.0,
      );
      final s1 = TranscriptSegment(
        timestamp: t0.add(const Duration(seconds: 84)),
        source: 'system',
        speakerId: 'spk_1',
        speakerLabel: 'Person 1',
        text: 'Latency dropped below twenty milliseconds.',
        offsetSeconds: 84.4,
      );
      final s2 = TranscriptSegment(
        timestamp: t0.add(const Duration(seconds: 3661)),
        source: 'video',
        text: 'Wrapping up the final Q&A section.',
        offsetSeconds: 3661.0,
      );
      final legacy = TranscriptSegment.fromJson({
        'timestamp': '2026-12-03T16:45:09.000',
        'source': 'mic',
        'text': 'Legacy meeting line.',
      });

      expect(s0.clockLabel, '00:00');
      expect(s1.clockLabel, '01:24');
      expect(s2.clockLabel, '01:01:01');
      expect(legacy.offsetSeconds, isNull);
      expect(legacy.clockLabel, '16:45:09');

      final rt = TranscriptSegment.fromJson(s1.toJson());
      expect(rt.offsetSeconds, closeTo(84.4, 0.01));
      expect(rt.clockLabel, '01:24');

      final storage = MeetingStorageService();
      final nlp = NlpSummarizerService();
      final tmp = await Directory.systemTemp.createTemp('echonote_ts_');
      try {
        final recVideo = await storage.saveFinalMeeting(
          draftFolder: null,
          startedAt: t0,
          endedAt: t0.add(const Duration(seconds: 3661)),
          segments: [s0, s2],
          analysis: nlp.analyze([s0, s2]),
          customRoot: tmp.path,
          noteMode: AppMode.video.name,
        );
        final videoMd = await File(recVideo.fullNotesPath).readAsString();
        expect(videoMd, contains('**[00:00]**'));
        expect(videoMd, contains('**[01:01:01]**'));
        expect(videoMd, isNot(contains('**[16:30:12]**')));

        final recMtg = await storage.saveFinalMeeting(
          draftFolder: null,
          startedAt: t0,
          endedAt: t0.add(const Duration(minutes: 2)),
          segments: [s1],
          analysis: nlp.analyze([s1]),
          customRoot: tmp.path,
          noteMode: AppMode.meeting.name,
        );
        final mtgMd = await File(recMtg.fullNotesPath).readAsString();
        expect(mtgMd, contains('**[01:24] Person 1:**'));
        expect(mtgMd, isNot(contains('**[16:31:24]')));
        expect(mtgMd, isNot(contains('**[16:31:36]')));
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    test('Streaming tar.bz2 extraction handles multi-MB nested weights cleanly', () async {
      final tmp = await Directory.systemTemp.createTemp('echonote_stream_');
      try {
        final payload = Uint8List(4 * 1024 * 1024);
        for (var i = 0; i < payload.length; i++) {
          payload[i] = i & 0xff;
        }
        final archive = Archive()
          ..addFile(ArchiveFile('./model/encoder.int8.onnx', payload.length, payload))
          ..addFile(ArchiveFile.string('./model/tokens.txt', '<blk> 0\nhello 1\n'));
        final bz2Bytes = BZip2Encoder().encode(TarEncoder().encode(archive));
        final bz2File = File('${tmp.path}${Platform.pathSeparator}weights.tar.bz2');
        await bz2File.writeAsBytes(bz2Bytes);

        final outDir = Directory('${tmp.path}${Platform.pathSeparator}extracted');
        await extractTarBz2InIsolate(bz2File.path, outDir.path);

        final onnx = File(
          '${outDir.path}${Platform.pathSeparator}model${Platform.pathSeparator}encoder.int8.onnx',
        );
        final tokens = File(
          '${outDir.path}${Platform.pathSeparator}model${Platform.pathSeparator}tokens.txt',
        );
        expect(onnx.existsSync(), isTrue);
        expect(onnx.lengthSync(), payload.length);
        expect(tokens.existsSync(), isTrue);
        expect(await tokens.readAsString(), contains('<blk> 0'));
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    testWidgets('ModelsSettingsTab renders cleanly at 360x800 narrow phone width without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final tempRoot = await tester.runAsync(
        () => Directory.systemTemp.createTemp('echonote_mobile_ui_'),
      );
      final fakePlatform = _FakeAudioPlatform();
      final coordinator = (await tester.runAsync(() async {
        final c = MeetingCoordinator(
          platform: fakePlatform,
          modelManager: _FakeModelManager(tempRoot!),
        );
        await c.updateSettings(
          EchoNoteSettings(
            customMeetingsRoot: tempRoot.path,
            llmBackend: LlmBackendMode.auto,
          ),
        );
        return c;
      }))!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: coordinator,
              builder: (_, _) => ModelsSettingsTab(coordinator: coordinator),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(
        find.text('AI Summarizer Mode'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('AI Summarizer Mode'), findsOneWidget);

      await tester.runAsync(() async {
        await fakePlatform.chunkController.close();
        coordinator.dispose();
        if (await tempRoot!.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });
    });

    test('ModelManagerService cleanup, disk usage accounting, custom root, and error formatting',
        () async {
      final tmp = await Directory.systemTemp.createTemp('echonote_mstore_');
      try {
        final mgr = _DirModelManager(tmp);
        final stalePart = File('${tmp.path}${Platform.pathSeparator}big.tar.bz2.part');
        await stalePart.writeAsBytes(List.filled(2048, 7));
        final keptPart = File('${tmp.path}${Platform.pathSeparator}active.gguf.part');
        await keptPart.writeAsBytes(List.filled(1024, 9));

        final presetDir = Directory('${tmp.path}${Platform.pathSeparator}parakeet_tdt_06b_v2');
        await presetDir.create(recursive: true);
        await File('${presetDir.path}${Platform.pathSeparator}tokens.txt')
            .writeAsString('<blk> 0\n');
        await File('${presetDir.path}${Platform.pathSeparator}encoder.int8.onnx')
            .writeAsBytes(List.filled(4096, 1));

        expect(await mgr.getModelsStorageBytes(), greaterThanOrEqualTo(2048 + 1024 + 4096));

        final freedTemp = await mgr.cleanupStaleTempFiles(keepFilePath: keptPart.path);
        expect(freedTemp, 2048);
        expect(stalePart.existsSync(), isFalse);
        expect(keptPart.existsSync(), isTrue);

        await mgr.deleteAsrPreset(AsrModelPreset.parakeetTdtV2);
        expect(presetDir.existsSync(), isFalse);

        final customDir = Directory('${tmp.path}${Platform.pathSeparator}custom_models');
        final realMgr = ModelManagerService()..customModelsRoot = customDir.path;
        expect((await realMgr.getModelsRoot()).path, customDir.path);
        expect(customDir.existsSync(), isTrue);

        final friendlyClosed = MeetingCoordinator.formatFriendlyDownloadError(
          'ClientException: Connection closed while receiving data, uri=https://release-assets.githubusercontent.com/a/b.tar.bz2?sp=r&sig=SECRET123',
        );
        expect(friendlyClosed, isNot(contains('sig=SECRET123')));
        expect(friendlyClosed.toLowerCase(), contains('resume'));

        final friendlySpace = MeetingCoordinator.formatFriendlyDownloadError(
          const FileSystemException('Write failed', '', OSError('No space left on device', 28)),
        );
        expect(friendlySpace.toLowerCase(), contains('free device storage'));
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    testWidgets('ModelsSettingsTab hides model pickers and auto-selects top stack',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tempRoot = await tester.runAsync(
        () => Directory.systemTemp.createTemp('echonote_mui_'),
      );
      final coordinator = (await tester.runAsync(() async {
        final c = MeetingCoordinator(
          platform: _FakeAudioPlatform(),
          modelManager: _FakeModelManager(tempRoot!),
        );
        await c.updateSettings(EchoNoteSettings(customMeetingsRoot: tempRoot.path));
        return c;
      }))!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: coordinator,
              builder: (_, _) => ModelsSettingsTab(coordinator: coordinator),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(RadioGroup<AsrModelPreset>), findsNothing);
      expect(find.byType(RadioGroup<LocalLlmPreset>), findsNothing);
      expect(find.textContaining('Qwen3 4B'), findsWidgets);
      expect(find.textContaining('Parakeet TDT'), findsWidgets);

      await tester.runAsync(() async {
        coordinator.dispose();
        if (await tempRoot!.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });
    });

    test('MeetingStorageService creates explaination.md with all topics, workflows, diagrams & speaker updates',
        () async {
      final tmp = await Directory.systemTemp.createTemp('echonote_exp_');
      try {
        final storage = MeetingStorageService();
        final nlp = NlpSummarizerService();
        final started = DateTime(2026, 12, 7, 9, 0, 0);
        final segs = [
          TranscriptSegment(
            timestamp: started,
            source: 'system',
            speakerId: 'spk_1',
            speakerLabel: 'Person 1',
            offsetSeconds: 0,
            text:
                'First topic is gradient descent, which walks downhill step by step to shrink model error.',
          ),
          TranscriptSegment(
            timestamp: started.add(const Duration(seconds: 75)),
            source: 'system',
            speakerId: 'spk_2',
            speakerLabel: 'Person 2',
            offsetSeconds: 75,
            text:
                'For example, with learning rate 0.01 we update weights across 10 batches cleanly.',
          ),
          TranscriptSegment(
            timestamp: started.add(const Duration(seconds: 190)),
            source: 'system',
            speakerId: 'spk_1',
            speakerLabel: 'Person 1',
            offsetSeconds: 190,
            text:
                'Second topic is overfitting prevention, using dropout 20 percent so neurons do not memorize.',
          ),
          TranscriptSegment(
            timestamp: started.add(const Duration(seconds: 310)),
            source: 'system',
            speakerId: 'spk_2',
            speakerLabel: 'Person 2',
            offsetSeconds: 310,
            text:
                'Third topic is early stopping when validation loss stops dropping after 5 epochs.',
          ),
        ];

        final analysis = nlp.analyze(segs);
        expect(analysis.topicExplanations.length, greaterThanOrEqualTo(3));

        final rec = await storage.saveFinalMeeting(
          docOptions: const DocGenOptions(exportDocx: true, includeScreenshots: false),
          draftFolder: null,
          startedAt: started,
          endedAt: started.add(const Duration(minutes: 6)),
          segments: segs,
          analysis: analysis,
          customRoot: tmp.path,
        );

        final expDocx = File('${rec.folderPath}${Platform.pathSeparator}explanation.pdf');
        final expPreviewMd = File('${rec.folderPath}${Platform.pathSeparator}explaination.md');
        expect(rec.explanationPath, expDocx.path);
        expect(expDocx.existsSync(), isTrue);
        expect(expPreviewMd.existsSync(), isTrue);
        final editable = File('${rec.folderPath}/explanation.docx');
        final archive = ZipDecoder().decodeBytes(await editable.readAsBytes(), verify: true);
        final body = utf8.decode(archive.findFile('word/document.xml')!.content as List<int>);
        expect(body.toLowerCase(), contains('gradient'));
        await editable.delete();

        final text = (await readGuideText(rec.explanationPath)).toLowerCase();
        expect(text, contains('gradient'));
        expect(text, contains('overfitting'));
        expect(text, contains('stopping'));
        expect(text, isNot(contains('led this explanation')));
        final md = await expPreviewMd.readAsString();
        expect(md, contains('## Topics Covered & Visual Explanations'));
        expect(md, contains('Practical example'));
        for (final heading in ['Subtopics', 'In Simple Words:', 'Step-by-Step Guide:', 'Walkthrough', 'Troubleshooting']) {
          expect(md, isNot(contains('### $heading')));
        }

        final t1Svg = File('${rec.folderPath}${Platform.pathSeparator}diagrams${Platform.pathSeparator}topic_1.svg');
        expect(t1Svg.existsSync(), isTrue);

        // Speaker rename updates notes cleanly without breaking explanation.pdf
        final updated = await storage.applySpeakerUpdates(
          record: rec,
          renameMap: const {'spk_1': 'Dr. Ananya'},
        );
        expect(File(updated.explanationPath).existsSync(), isTrue);
        expect(editable.existsSync(), isTrue);
        expect(await File(updated.fullNotesPath).readAsString(), contains('Dr. Ananya'));
        expect(await File(updated.fullNotesPath).readAsString(), isNot(contains('Person 1')));
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    test('Upload Full Notes (.md) creates explanation.pdf, SpeakerDiarizer splits/promotes, and auto-download triggers internally',
        () async {
      // 1) Uploaded Full Notes.md -> explanation.pdf
      final tmp = await Directory.systemTemp.createTemp('echonote_md2exp_');
      try {
        SharedPreferences.setMockInitialValues({});
        final spyMgr = _SpyAutoDownloadModelManager(tmp);
        final coord = MeetingCoordinator(
          platform: _FakeAudioPlatform(),
          modelManager: spyMgr,
          autoDownloadMissingModels: true,
          forceAutoDownloadInTests: true,
        );
        await coord.updateSettings(
          EchoNoteSettings(
            customMeetingsRoot: tmp.path,
            llmBackend: LlmBackendMode.offlineMlOnly,
          ),
        );
        await coord.initialize();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(spyMgr.downloadedAsrPresets, contains(AsrModelPreset.parakeetTdtV2));
        expect(spyMgr.downloadedLlmPresets, contains(LocalLlmPreset.qwen3FourB));

        final notesFile = File('${tmp.path}${Platform.pathSeparator}01_Full_Meeting_Notes.md');
        await notesFile.writeAsString('''
# Operating Systems & Power Query Class

- **Started:** 2026-12-07 10:00:00
- **Duration:** 10m 0s

---

## Complete Transcript

- **[00:00] Person 1:** Today we explain Power Query Group By which groups rows by Category and computes Total Sales sum cleanly.
- **[02:15] Person 2:** For example, Apple 10 and Banana 20 merge under Fruit with Total Sales 30.
- **[05:40] Person 1:** Second topic is virtual memory paging where 4 KB pages map virtual addresses through page tables to RAM frames.
''');
        final rec = await coord.createFromNotesMarkdown(notesFile.path);
        expect(rec.summaryPath, isEmpty);
        expect(rec.highlightsPath, isEmpty);
        expect(rec.explanationPath.endsWith('explanation.pdf'), isTrue);
        expect(File(rec.explanationPath).existsSync(), isTrue);
        final text = (await readGuideText(rec.explanationPath)).toLowerCase();
        expect(text, contains('power query'));
        expect(text, contains('paging'));
        coord.dispose();

        // 2) SpeakerDiarizer splits continuous multi-speaker audio cleanly in Dart
        final v1 = synthVoice([130, 410, 950], sec: 2.4);
        final gap = Float32List(4000);
        final v2 = synthVoice([560, 1750, 3900], sec: 2.4);
        final combined = Float32List(v1.length + gap.length + v2.length);
        combined.setRange(0, v1.length, v1);
        combined.setRange(v1.length + gap.length, combined.length, v2);
        final splitParts = await SpeakerDiarizer.splitOnSpeakerChanges(combined);
        expect(splitParts.length, greaterThanOrEqualTo(2));
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    test('EducationalPipeline: messy Power Query STT repair, zero generic titles, demo vs decision vs genuine actions, and math-verified Group By table',
        () async {
      final tmp = await Directory.systemTemp.createTemp('echonote_pq_pipe_');
      try {
        final coord = MeetingCoordinator(
          platform: _FakeAudioPlatform(),
          modelManager: _FakeModelManager(tmp),
        );
        await coord.updateSettings(
          EchoNoteSettings(
            outputs: ['full', 'summary', 'tasks', 'explanation'],
            customMeetingsRoot: tmp.path,
            llmBackend: LlmBackendMode.offlineMlOnly,
          ),
        );

        final rawMd = '''# Analytics Data Prep Workshop

- **Started:** 2026-12-07 09:00:00

---

## Complete Transcript

- **[00:00] Person 1:** Um okay so can you see my screen? Uh today we look at for query and how applied steps work.
- **[00:45] Person 1:** Every transformation stays in applied steps. Every transformation stays in applied steps.
- **[01:15] Person 1:** I'll show you how to open the advanced header and inspect the M query script.
- **[01:50] Person 1:** I'll remove this column and let me click Group I to aggregate sales by Category.
- **[02:30] Person 2:** Suppose Apple costs 10 in Fruit, Banana costs 20 in Fruit, and Carrot costs 15 in Veg. Group By gives Fruit count 2 sum 30 and Veg count 1 sum 15.
- **[03:10] Person 1:** You can also check the power value function later if needed.
- **[03:45] Person 1:** Rule: never delete applied steps referenced downstream without updating dependent formulas.
- **[04:10] Person 1:** We agreed to freeze schema changes by Friday.
- **[04:30] Person 2:** Rahul will audit the gateway credentials before Wednesday.
''';
        final notesFile = File('${tmp.path}${Platform.pathSeparator}uploaded_notes.md');
        await notesFile.writeAsString(rawMd);

        final rec = await coord.createFromNotesMarkdown(notesFile.path);
        // Uploaded markdown remains unmutated
        expect(await notesFile.readAsString(), rawMd);

        final meta = jsonDecode(
          await File('${rec.folderPath}${Platform.pathSeparator}meeting_meta.json')
              .readAsString(),
        ) as Map<String, dynamic>;
        final anJson = meta['analysis'] as Map<String, dynamic>;
        final an = MeetingAnalysisResult.fromJson(anJson);

        final repairsLow = an.sttRepairs.join(' ').toLowerCase();
        expect(repairsLow, contains('power query'));
        expect(repairsLow, contains('advanced editor'));
        expect(repairsLow, contains('group by'));
        expect(
          an.uncertainInterpretations.join(' ').toLowerCase(),
          contains('power value function'),
        );

        const banned = {'data', 'step', 'column', 'table', 'change', 'data sales'};
        for (final t in an.topicsDiscussed) {
          expect(banned.contains(t.trim().toLowerCase()), isFalse);
        }

        final hlText = await File(rec.highlightsPath).readAsString();
        expect(hlText.toLowerCase(), isNot(contains("i'll show you")));
        expect(hlText.toLowerCase(), isNot(contains("i'll remove this column")));
        expect(hlText.toLowerCase(), isNot(contains('let me click')));
        expect(hlText.toLowerCase(), contains('audit the gateway credentials'));
        final actionsPart = hlText.split('## Things To Do (Action Items)').last;
        expect(actionsPart.toLowerCase(), isNot(contains('freeze schema changes')));
        expect(
          (await File(rec.summaryPath).readAsString()).toLowerCase(),
          contains('freeze schema changes'),
        );

        final text = await readGuideText(rec.explanationPath);
        for(final term in ['Topics Covered & Visual Explanations','Fruit','30','45']) { expect(text, contains(term)); }
        expect(an.glossary, isEmpty);
        expect(an.learningOutcomes, isNotEmpty);

        coord.dispose();
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    test('Domain-agnostic clinical non-code gating, code-relevant guide, DiagramSpec retry, and DOCX preset export',
        () async {
      final tmp = await Directory.systemTemp.createTemp('echonote_dom_');
      try {
        final storage = MeetingStorageService();
        final nlp = NlpSummarizerService();
        final now = DateTime(2026, 12, 7, 15, 0, 0);

        // 1) Clinical triage -> NO code blocks hallucinated
        final clinSegs = [
          TranscriptSegment(
            timestamp: now,
            source: 'system',
            speakerId: 'spk_1',
            speakerLabel: 'Dr. Nair',
            offsetSeconds: 0,
            text:
                'In emergency triage, NEWS2 vital signs scoring flags sepsis risk early using respiratory rate, SpO2, temperature, and systolic blood pressure.',
          ),
          TranscriptSegment(
            timestamp: now.add(const Duration(seconds: 45)),
            source: 'system',
            speakerId: 'spk_2',
            speakerLabel: 'Nurse Sam',
            offsetSeconds: 45,
            text:
                'If the score reaches 7 or higher, escalate immediately within 10 minutes; scores 1 to 4 stay on hourly observation.',
          ),
        ];
        const clinOpts = DocGenOptions(
          style: DocxStylePreset.visualGuide,
          depth: ExplanationDepth.intermediate,
          includeCode: true,
        );
        final clinAn = nlp.analyze(
          clinSegs,
          titleHint: 'Emergency Triage & NEWS2 Escalation',
          docOptions: clinOpts,
        );
        expect(clinAn.codeRelevant, isFalse);
        for (final te in clinAn.topicExplanations) {
          expect(te.codeExamples, isEmpty);
        }

        final clinRec = await storage.saveFinalMeeting(
          draftFolder: null,
          startedAt: now,
          endedAt: now.add(const Duration(minutes: 3)),
          segments: clinSegs,
          analysis: clinAn,
          customRoot: tmp.path,
          docOptions: clinOpts,
        );
        expect(await readGuideText(clinRec.explanationPath), isNot(contains("Consolas")));

        // Executive Summary preset keeps DOCX concise & omits visuals
        final execFile = File('${tmp.path}${Platform.pathSeparator}exec.docx');
        await DocxExporter.writeExplanationDocx(
          outFile: execFile,
          title: 'Executive Brief',
          overview: clinAn.executiveSummary,
          analysis: clinAn,
          topicImages: const [],
          options: const DocGenOptions(style: DocxStylePreset.executiveSummary),
        );
        final execArc = ZipDecoder().decodeBytes(await execFile.readAsBytes());
        expect(execArc.files.any((f) => f.name.startsWith('word/media/')), isFalse);

        // 2) Software REST API -> codeRelevant=true + Consolas XML code card
        final apiSegs = [
          TranscriptSegment(
            timestamp: now,
            source: 'system',
            speakerId: 'spk_1',
            speakerLabel: 'Lead Dev',
            offsetSeconds: 0,
            text:
                'Our FastAPI Python endpoint validates the JSON request payload with Pydantic, queries SQL rows, and returns HTTP 422 on invalid input.',
          ),
        ];
        const techOpts = DocGenOptions(
          style: DocxStylePreset.technicalGuide,
          depth: ExplanationDepth.advanced,
          includeCode: true,
        );
        final apiAn = nlp.analyze(
          apiSegs,
          titleHint: 'FastAPI Schema Validation',
          docOptions: techOpts,
        );
        expect(apiAn.codeRelevant, isTrue);
        expect(apiAn.topicExplanations.any((t) => t.codeExamples.isNotEmpty), isTrue);
        final apiRec = await storage.saveFinalMeeting(
          draftFolder: null,
          startedAt: now,
          endedAt: now.add(const Duration(minutes: 2)),
          segments: apiSegs,
          analysis: apiAn,
          customRoot: tmp.path,
          docOptions: techOpts,
        );
        expect((await readGuideText(apiRec.explanationPath)).toLowerCase(), contains('python'));

        // 3) DiagramSpec 'none' skip + fallback recovery
        final diagOut = Directory('${tmp.path}${Platform.pathSeparator}diag_check');
        final visuals = await DiagramGenerator.generateTopicVisuals(
          targetDir: diagOut,
          title: 'Visual Check',
          topics: const [
            TopicExplanation(
              topic: 'Skipped Visual Topic',
              timestampRange: '00:00',
              simpleMeaning: 'In simple words, use tables when visuals are unnecessary.',
              howSpeakerExplained: 'Checklist guidance.',
              realExample: 'Example check.',
              diagramSpec: DiagramSpec(diagramType: 'none', title: 'None'),
            ),
            TopicExplanation(
              topic: 'Decision Routing Rule',
              timestampRange: '01:00',
              simpleMeaning: 'In simple words, route valid items forward and flag errors.',
              howSpeakerExplained: 'Evaluates threshold condition.',
              realExample: 'Latency above 200ms triggers alert.',
              diagramSpec: DiagramSpec(diagramType: 'decision_tree', title: 'Decision Routing'),
            ),
          ],
          publicImageTerms: '',
          includeDiagrams: true,
        );
        expect(visuals.length, 2);
        expect(visuals[0].relPath, isEmpty);
        expect(visuals[1].relPath, isNotEmpty);
        expect(await visuals[1].file.exists(), isTrue);
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    test('Learning settings round-trip without private web terms', () {
      const original = DocGenOptions(style: DocxStylePreset.completeLearning,
        detail: 'Standard', exportDocx: true, includeTables: false,
        includeScreenshots: false, publicImageTerms: 'private term');
      final restored = DocGenOptions.restore(jsonDecode(jsonEncode(original.guideSettings())));
      expect(restored.guideSettings(), original.guideSettings());
      expect(restored.publicImageTerms, isEmpty);
    });

    testWidgets('ModelsSettingsTab Document Generation controls work at 360x800 without overflow and DocOptionsDialog returns selection',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final tempRoot = await tester.runAsync(
        () => Directory.systemTemp.createTemp('echonote_doc_ui_'),
      );
      final coord = (await tester.runAsync(() async {
        final c = MeetingCoordinator(
          platform: _FakeAudioPlatform(),
          modelManager: _FakeModelManager(tempRoot!),
        );
        await c.updateSettings(EchoNoteSettings(customMeetingsRoot: tempRoot.path));
        return c;
      }))!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: coord,
              builder: (_, _) => ModelsSettingsTab(coordinator: coord),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.scrollUntilVisible(
        find.text('Include Visual Diagrams'),
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Document Style Preset'), findsOneWidget);
      expect(find.text('Learning level'), findsOneWidget);
      expect(find.text('Explanation depth'), findsOneWidget);

      await tester.tap(find.text('Include Visual Diagrams'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(coord.settings.docIncludeDiagrams, isFalse);
      expect(tester.takeException(), isNull);

      // Test DocOptionsDialog selection cleanly
      DocGenOptions? dialogResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await showDocGenOptionsDialog(
                    ctx,
                    const DocGenOptions(),
                  );
                },
                child: const Text('Open Options'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Options'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Include Glossary'));
      await tester.tap(find.text('Include Glossary'));
      await tester.pump();
      await tester.tap(find.text('Generate PDF'));
      await tester.pumpAndSettle();
      expect(dialogResult, isNotNull);
      expect(dialogResult!.includeGlossary, isTrue);

      await tester.runAsync(() async {
        coord.dispose();
        if (await tempRoot!.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });
    });

    test('Compact Power Query session separates topics cleanly, splits mixed decision/Ananya action, and avoids power fence',
        () async {
      final tmp = await Directory.systemTemp.createTemp('echonote_compact_pq_');
      try {
        final coord = MeetingCoordinator(
          platform: _FakeAudioPlatform(),
          modelManager: _FakeModelManager(tmp),
        );
        await coord.updateSettings(
          EchoNoteSettings(
            customMeetingsRoot: tmp.path,
            llmBackend: LlmBackendMode.offlineMlOnly,
          ),
        );

        final notesFile = File('${tmp.path}${Platform.pathSeparator}compact_pq.md');
        await notesFile.writeAsString('''# Power Query Data Prep Session

## Complete Transcript

- **[00:00] Person 1:** Today we are looking at for query and applied steps so data cleans stay repeatable without losing original Excel files.
- **[00:40] Person 1:** I'll show you how to open the advanced header and inspect the M script.
- **[01:15] Person 2:** In Group I, aggregations count total sales per category: Apple 10 Fruit, Banana 20 Fruit, Carrot 15 Veg gives Fruit sum 30 and Veg sum 15.
- **[01:55] Person 1:** We agreed to freeze schema contracts by Friday, and Ananya will validate refresh credentials before Thursday.
''');

        final rec = await coord.createFromNotesMarkdown(notesFile.path);
        final meta = jsonDecode(
          await File('${rec.folderPath}${Platform.pathSeparator}meeting_meta.json')
              .readAsString(),
        ) as Map<String, dynamic>;
        final an = MeetingAnalysisResult.fromJson(meta['analysis'] as Map<String, dynamic>);

        final topicsLow = an.topicsDiscussed.map((t) => t.trim().toLowerCase()).toList();
        expect(topicsLow.length, greaterThanOrEqualTo(2));
        expect(topicsLow, isNot(contains('count total')));
        expect(
          topicsLow.any((t) => t.contains('power query') || t.contains('applied steps')),
          isTrue,
        );
        expect(
          topicsLow.any((t) => t.contains('group by') || t.contains('aggregat')),
          isTrue,
        );

        final decLow = an.decisionsMade.join(' | ').toLowerCase();
        expect(decLow, contains('freeze schema contracts by friday'));
        expect(decLow, isNot(contains('ananya')));

        expect(
          an.actionItemEntries.any(
            (e) =>
                e.owner == 'Ananya' &&
                e.task.toLowerCase().contains('validate refresh credentials before thursday'),
          ),
          isTrue,
        );

        for (final te in an.topicExplanations) {
          final body = '${te.simpleMeaning} ${te.howSpeakerExplained}'.toLowerCase();
          expect(body, isNot(contains('today we are looking at')));
          expect(body, isNot(contains("i'll show you")));
          expect(body, isNot(contains('freeze schema contracts')));
          expect(body, isNot(contains('ananya')));
        }

        final expMd = await File('${rec.folderPath}${Platform.pathSeparator}explaination.md')
            .readAsString();
        expect(expMd, contains('```powerquery'));
        expect(expMd, isNot(contains('```power\n')));
        expect(expMd, isNot(contains('```power\r\n')));

        coord.dispose();
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });
  });
}

class _SpyAutoDownloadModelManager extends ModelManagerService {
  _SpyAutoDownloadModelManager(this.root);
  final Directory root;
  final List<AsrModelPreset> downloadedAsrPresets = [];
  final List<LocalLlmPreset> downloadedLlmPresets = [];

  @override
  Future<Directory> getModelsRoot() async => root;

  @override
  Future<bool> isPresetReady(AsrModelPreset preset) async => false;

  @override
  Future<bool> isLlmPresetReady(LocalLlmPreset preset) async => false;

  @override
  Future<ResolvedAsrModelPaths?> resolveModelPaths(AsrModelPreset preset) async =>
      null;

  @override
  Future<ResolvedAsrModelPaths> downloadPreset(
    AsrModelPreset preset, {
    void Function(double progress, String status)? onProgress,
    bool includeSpeakerModel = true,
  }) async {
    downloadedAsrPresets.add(preset);
    return const ResolvedAsrModelPaths(
      family: AsrModelFamily.parakeetTransducer,
      vadModelPath: '',
      tokensPath: '',
    );
  }

  @override
  Future<String> downloadLlmPreset(
    LocalLlmPreset preset, {
    void Function(double progress, String status)? onProgress,
  }) async {
    downloadedLlmPresets.add(preset);
    return '${root.path}${Platform.pathSeparator}stub.gguf';
  }
}
