import 'dart:convert';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../models/meeting_models.dart';

class MeetingStorageService {
  static const String fileFullNotes = '01_Full_Meeting_Notes.md';
  static const String fileSummary = '02_Meeting_Summary.md';
  static const String fileHighlights = '03_Important_Points_And_Todos.md';
  static const String fileMeta = 'meeting_meta.json';

  Future<Directory> resolveMeetingsRoot({String customRoot = ''}) async {
    if (customRoot.trim().isNotEmpty) {
      final dir = Directory(customRoot.trim());
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    }

    Directory base;
    if (Platform.isWindows) {
      base = await getApplicationDocumentsDirectory();
    } else if (Platform.isAndroid) {
      base = (await getExternalStorageDirectory()) ??
          await getApplicationDocumentsDirectory();
    } else {
      base = await getApplicationDocumentsDirectory();
    }

    final root = Directory('${base.path}${Platform.pathSeparator}EchoNote_Meetings');
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    return root;
  }

  /// Creates/updates a crash-safe working folder while recording so full notes
  /// are persisted incrementally and never lost if battery dies.
  Future<Directory> createDraftFolder(DateTime startedAt,
      {String customRoot = ''}) async {
    final root = await resolveMeetingsRoot(customRoot: customRoot);
    final stamp = DateFormat('yyyy-MM-dd_HH-mm-ss').format(startedAt);
    final draft = Directory(
      '${root.path}${Platform.pathSeparator}${stamp}_Active_Meeting',
    );
    if (!await draft.exists()) {
      await draft.create(recursive: true);
    }
    return draft;
  }

  Future<void> writeIncrementalNotes(
    Directory folder, {
    required DateTime startedAt,
    required List<TranscriptSegment> segments,
  }) async {
    final file = File('${folder.path}${Platform.pathSeparator}$fileFullNotes');
    final buf = StringBuffer()
      ..writeln('# Full Meeting Notes (Live Recording)')
      ..writeln()
      ..writeln('- **Date:** ${DateFormat('yyyy-MM-dd HH:mm').format(startedAt)}')
      ..writeln('- **Segments Captured:** ${segments.length}')
      ..writeln()
      ..writeln('---')
      ..writeln()
      ..writeln('## Chronological Transcript')
      ..writeln();

    for (final seg in segments) {
      final t = DateFormat('HH:mm:ss').format(seg.timestamp);
      buf.writeln('- **[$t] ${seg.speakerLabel}:** ${seg.text}');
    }
    await file.writeAsString(buf.toString());
  }

  /// Finalizes the meeting folder with a descriptive folder name derived from
  /// the entire meeting content, containing the 3 requested Markdown files.
  Future<MeetingRecord> saveFinalMeeting({
    required Directory? draftFolder,
    required DateTime startedAt,
    required DateTime endedAt,
    required List<TranscriptSegment> segments,
    required MeetingAnalysisResult analysis,
    String? audioWavPath,
    String customRoot = '',
  }) async {
    final root = await resolveMeetingsRoot(customRoot: customRoot);
    final datePrefix = DateFormat('yyyy-MM-dd_HH-mm').format(startedAt);
    final baseName = '${datePrefix}_${analysis.folderSlug}';
    final targetDir = await _allocateUniqueDir(root, baseName, draftFolder);

    String? finalWavPath;
    if (draftFolder != null && await draftFolder.exists()) {
      if (draftFolder.path != targetDir.path) {
        try {
          await draftFolder.rename(targetDir.path);
        } catch (_) {
          if (!await targetDir.exists()) {
            await targetDir.create(recursive: true);
          }
          await for (final ent in draftFolder.list()) {
            if (ent is File) {
              final name = ent.uri.pathSegments.last;
              await ent.copy('${targetDir.path}${Platform.pathSeparator}$name');
            }
          }
          await draftFolder.delete(recursive: true);
        }
      }
      final candidateWav =
          File('${targetDir.path}${Platform.pathSeparator}meeting_audio.wav');
      if (await candidateWav.exists()) {
        finalWavPath = candidateWav.path;
      }
    } else {
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }
      if (audioWavPath != null && await File(audioWavPath).exists()) {
        finalWavPath = audioWavPath;
      }
    }

    final durationSeconds = maxInt(0, endedAt.difference(startedAt).inSeconds);

    // 1) 01_Full_Meeting_Notes.md
    final fullNotesFile =
        File('${targetDir.path}${Platform.pathSeparator}$fileFullNotes');
    await fullNotesFile.writeAsString(
      _buildFullNotesMarkdown(
        title: analysis.meetingTitle,
        startedAt: startedAt,
        endedAt: endedAt,
        durationSeconds: durationSeconds,
        engineUsed: analysis.engineUsed,
        segments: segments,
      ),
    );

    // 2) 02_Meeting_Summary.md
    final summaryFile =
        File('${targetDir.path}${Platform.pathSeparator}$fileSummary');
    await summaryFile.writeAsString(
      _buildSummaryMarkdown(
        title: analysis.meetingTitle,
        startedAt: startedAt,
        durationSeconds: durationSeconds,
        analysis: analysis,
      ),
    );

    // 3) 03_Important_Points_And_Todos.md
    final highlightsFile =
        File('${targetDir.path}${Platform.pathSeparator}$fileHighlights');
    await highlightsFile.writeAsString(
      _buildHighlightsMarkdown(
        title: analysis.meetingTitle,
        startedAt: startedAt,
        analysis: analysis,
      ),
    );

    final record = MeetingRecord(
      id: targetDir.uri.pathSegments.where((s) => s.isNotEmpty).last,
      title: analysis.meetingTitle,
      folderPath: targetDir.path,
      folderName: targetDir.uri.pathSegments.where((s) => s.isNotEmpty).last,
      startedAt: startedAt,
      endedAt: endedAt,
      durationSeconds: durationSeconds,
      engineUsed: analysis.engineUsed,
      segmentCount: segments.length,
      fullNotesPath: fullNotesFile.path,
      summaryPath: summaryFile.path,
      highlightsPath: highlightsFile.path,
      audioWavPath: finalWavPath,
      segments: segments,
    );

    final metaFile = File('${targetDir.path}${Platform.pathSeparator}$fileMeta');
    await metaFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(record.toJson()),
    );

    return record;
  }

  Future<MeetingRecord> updateSummaryFiles({
    required MeetingRecord existing,
    required MeetingAnalysisResult analysis,
  }) async {
    final targetDir = Directory(existing.folderPath);
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final fullNotesFile = File(existing.fullNotesPath);
    await fullNotesFile.writeAsString(
      _buildFullNotesMarkdown(
        title: analysis.meetingTitle,
        startedAt: existing.startedAt,
        endedAt: existing.endedAt,
        durationSeconds: existing.durationSeconds,
        engineUsed: analysis.engineUsed,
        segments: existing.segments,
      ),
    );

    final summaryFile = File(existing.summaryPath);
    await summaryFile.writeAsString(
      _buildSummaryMarkdown(
        title: analysis.meetingTitle,
        startedAt: existing.startedAt,
        durationSeconds: existing.durationSeconds,
        analysis: analysis,
      ),
    );

    final highlightsFile = File(existing.highlightsPath);
    await highlightsFile.writeAsString(
      _buildHighlightsMarkdown(
        title: analysis.meetingTitle,
        startedAt: existing.startedAt,
        analysis: analysis,
      ),
    );

    final updated = MeetingRecord(
      id: existing.id,
      title: analysis.meetingTitle,
      folderPath: existing.folderPath,
      folderName: existing.folderName,
      startedAt: existing.startedAt,
      endedAt: existing.endedAt,
      durationSeconds: existing.durationSeconds,
      engineUsed: analysis.engineUsed,
      segmentCount: existing.segments.length,
      fullNotesPath: existing.fullNotesPath,
      summaryPath: existing.summaryPath,
      highlightsPath: existing.highlightsPath,
      audioWavPath: existing.audioWavPath,
      segments: existing.segments,
    );

    final metaFile = File('${targetDir.path}${Platform.pathSeparator}$fileMeta');
    await metaFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(updated.toJson()),
    );
    return updated;
  }

  Future<List<MeetingRecord>> loadAllMeetings({String customRoot = ''}) async {
    final root = await resolveMeetingsRoot(customRoot: customRoot);
    if (!await root.exists()) return [];

    final records = <MeetingRecord>[];
    await for (final entity in root.list()) {
      if (entity is Directory) {
        final metaFile = File('${entity.path}${Platform.pathSeparator}$fileMeta');
        if (await metaFile.exists()) {
          try {
            final raw = await metaFile.readAsString();
            final rec = MeetingRecord.fromJson(
              jsonDecode(raw) as Map<String, dynamic>,
            );
            records.add(rec);
          } catch (_) {}
        }
      }
    }
    records.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return records;
  }

  Future<void> deleteMeeting(MeetingRecord record) async {
    final dir = Directory(record.folderPath);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  Future<Directory> _allocateUniqueDir(
    Directory root,
    String baseName,
    Directory? draftFolder,
  ) async {
    var candidate = Directory('${root.path}${Platform.pathSeparator}$baseName');
    var idx = 2;
    while (await candidate.exists() &&
        (draftFolder == null || candidate.path != draftFolder.path)) {
      candidate =
          Directory('${root.path}${Platform.pathSeparator}${baseName}_$idx');
      idx++;
    }
    return candidate;
  }

  String _buildFullNotesMarkdown({
    required String title,
    required DateTime startedAt,
    required DateTime endedAt,
    required int durationSeconds,
    required String engineUsed,
    required List<TranscriptSegment> segments,
  }) {
    final buf = StringBuffer()
      ..writeln('# $title — Full Meeting Notes')
      ..writeln()
      ..writeln('- **Started:** ${DateFormat('yyyy-MM-dd HH:mm:ss').format(startedAt)}')
      ..writeln('- **Ended:** ${DateFormat('yyyy-MM-dd HH:mm:ss').format(endedAt)}')
      ..writeln('- **Duration:** ${_formatDuration(durationSeconds)}')
      ..writeln('- **AI Engine:** $engineUsed')
      ..writeln('- **Total Utterances:** ${segments.length}')
      ..writeln()
      ..writeln('---')
      ..writeln()
      ..writeln('## Complete Transcript')
      ..writeln();

    if (segments.isEmpty) {
      buf.writeln('_No speech transcript was recorded._');
    } else {
      for (final seg in segments) {
        final ts = DateFormat('HH:mm:ss').format(seg.timestamp);
        buf.writeln('- **[$ts] ${seg.speakerLabel}:** ${seg.text}');
      }
      buf
        ..writeln()
        ..writeln('---')
        ..writeln()
        ..writeln('## Continuous Notes')
        ..writeln()
        ..writeln(segments.map((s) => s.text.trim()).join(' '));
    }

    return buf.toString();
  }

  String _buildSummaryMarkdown({
    required String title,
    required DateTime startedAt,
    required int durationSeconds,
    required MeetingAnalysisResult analysis,
  }) {
    final buf = StringBuffer()
      ..writeln('# $title — Meeting Summary')
      ..writeln()
      ..writeln('- **Date:** ${DateFormat('yyyy-MM-dd HH:mm').format(startedAt)}')
      ..writeln('- **Duration:** ${_formatDuration(durationSeconds)}')
      ..writeln('- **Generated By:** ${analysis.engineUsed}')
      ..writeln()
      ..writeln('## Executive Summary')
      ..writeln()
      ..writeln(analysis.executiveSummary)
      ..writeln()
      ..writeln('## Key Topics Discussed')
      ..writeln();

    if (analysis.topicsDiscussed.isEmpty) {
      buf.writeln('- General Discussion');
    } else {
      for (final topic in analysis.topicsDiscussed) {
        buf.writeln('- $topic');
      }
    }

    buf
      ..writeln()
      ..writeln('## Decisions Made')
      ..writeln();

    if (analysis.decisionsMade.isEmpty) {
      buf.writeln('- No explicit decisions recorded.');
    } else {
      for (final d in analysis.decisionsMade) {
        buf.writeln('- $d');
      }
    }

    return buf.toString();
  }

  String _buildHighlightsMarkdown({
    required String title,
    required DateTime startedAt,
    required MeetingAnalysisResult analysis,
  }) {
    final buf = StringBuffer()
      ..writeln('# $title — Important Points & Things To Do')
      ..writeln()
      ..writeln('- **Date:** ${DateFormat('yyyy-MM-dd HH:mm').format(startedAt)}')
      ..writeln('- **Generated By:** ${analysis.engineUsed}')
      ..writeln()
      ..writeln('## Important Highlights')
      ..writeln();

    if (analysis.importantPoints.isEmpty) {
      buf.writeln('- No key highlights detected.');
    } else {
      for (final point in analysis.importantPoints) {
        buf.writeln('- **$point**');
      }
    }

    buf
      ..writeln()
      ..writeln('## Things To Do (Action Items)')
      ..writeln();

    if (analysis.actionItems.isEmpty) {
      buf.writeln('- [ ] No specific action items detected.');
    } else {
      for (final item in analysis.actionItems) {
        buf.writeln('- [ ] $item');
      }
    }

    if (analysis.risksAndBlockers.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('## Risks & Blockers')
        ..writeln();
      for (final risk in analysis.risksAndBlockers) {
        buf.writeln('- $risk');
      }
    }

    return buf.toString();
  }

  static String _formatDuration(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) {
      return '${h}h ${m}m ${s}s';
    }
    return '${m}m ${s}s';
  }

  static int maxInt(int a, int b) => a > b ? a : b;
}
