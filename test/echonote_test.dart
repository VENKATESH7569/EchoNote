import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:echonote/models/meeting_models.dart';
import 'package:echonote/services/llm_service.dart';
import 'package:echonote/services/meeting_storage_service.dart';
import 'package:echonote/services/model_manager_service.dart';
import 'package:echonote/services/nlp_summarizer_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
        res.decisionsMade.any((d) => d.toLowerCase().contains('agreed')),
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
}
