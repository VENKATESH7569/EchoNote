import 'dart:convert';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../models/meeting_models.dart';
import 'diagram_generator.dart';

class MeetingStorageService {
  static const String fileFullNotes = '01_Full_Meeting_Notes.md';
  static const String fileSummary = '02_Meeting_Summary.md';
  static const String fileHighlights = '03_Important_Points_And_Todos.md';
  static const String fileExplanation = 'explaination.md';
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

  static String _replaceSpeakerTokens(
      String text, Map<String, String> oldToNew) {
    if (oldToNew.isEmpty || text.isEmpty) return text;
    var out = text;
    final entries = oldToNew.entries.toList()
      ..sort((a, b) => b.key.length.compareTo(a.key.length));
    for (final e in entries) {
      if (e.key.isNotEmpty && e.value.isNotEmpty && e.key != e.value) {
        out = out.replaceAll(
          RegExp(r'\b' + RegExp.escape(e.key) + r'\b'),
          e.value,
        );
      }
    }
    return out;
  }

  static Map<String, SpeakerProfile> ensureSpeakerProfiles(
    List<TranscriptSegment> segments, {
    Map<String, SpeakerProfile>? existing,
  }) {
    final profiles = <String, SpeakerProfile>{};
    if (existing != null) {
      for (final e in existing.entries) {
        profiles[e.key] = SpeakerProfile(
          speakerId: e.value.speakerId,
          defaultLabel: e.value.defaultLabel,
          customName: e.value.customName,
          colorArgb: e.value.colorArgb,
        );
      }
    }
    var nextIdx = 1;
    for (final seg in segments) {
      final sid = seg.speakerId.isEmpty ? 'spk_1' : seg.speakerId;
      if (!profiles.containsKey(sid)) {
        if (sid == uncertainSpeakerId) {
          profiles[sid] = SpeakerProfile(
            speakerId: sid,
            defaultLabel: 'Uncertain',
            colorArgb: uncertainSpeakerColorArgb,
          );
        } else {
          var num = nextIdx;
          final m = RegExp(r'(\d+)$').firstMatch(sid);
          if (m != null) {
            num = int.tryParse(m.group(1) ?? '') ?? nextIdx;
          }
          profiles[sid] = SpeakerProfile(
            speakerId: sid,
            defaultLabel: 'Person $num',
            colorArgb: speakerColorForIndex(num),
          );
          if (num + 1 > nextIdx) nextIdx = num + 1;
        }
      }
      seg.speakerLabel = profiles[sid]!.displayName;
    }
    return profiles;
  }

  Future<void> writeIncrementalNotes(
    Directory folder, {
    required DateTime startedAt,
    required List<TranscriptSegment> segments,
    String noteMode = 'meeting',
  }) async {
    final isVideo = noteMode == 'video';
    final file = File('${folder.path}${Platform.pathSeparator}$fileFullNotes');
    final buf = StringBuffer()
      ..writeln(isVideo
          ? '# Complete Video Notes (Live)'
          : '# Full Meeting Notes (Live Recording)')
      ..writeln()
      ..writeln('- **Date:** ${DateFormat('yyyy-MM-dd HH:mm').format(startedAt)}')
      ..writeln('- **Segments Captured:** ${segments.length}')
      ..writeln()
      ..writeln('---')
      ..writeln()
      ..writeln(isVideo ? '## Continuous Video Notes' : '## Chronological Transcript')
      ..writeln();

    for (final seg in segments) {
      final t = seg.clockLabel;
      if (isVideo || seg.speakerLabel.isEmpty) {
        buf.writeln('- **[$t]** ${seg.text}');
      } else {
        buf.writeln('- **[$t] ${seg.speakerLabel}:** ${seg.text}');
      }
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
    Map<String, SpeakerProfile>? speakers,
    String? audioWavPath,
    String customRoot = '',
    String noteMode = 'meeting',
  }) async {
    final root = await resolveMeetingsRoot(customRoot: customRoot);
    final isVideo = noteMode == 'video';
    final resolvedSpeakers = isVideo
        ? <String, SpeakerProfile>{}
        : ensureSpeakerProfiles(segments, existing: speakers);

    Directory targetDir;
    if (draftFolder != null &&
        await File('${draftFolder.path}${Platform.pathSeparator}$fileMeta')
            .exists()) {
      targetDir = draftFolder;
    } else {
      final datePrefix = DateFormat('yyyy-MM-dd_HH-mm').format(startedAt);
      final baseName = '${datePrefix}_${analysis.folderSlug}';
      targetDir = await _allocateUniqueDir(root, baseName, draftFolder);
    }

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
        speakers: resolvedSpeakers,
        noteMode: noteMode,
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
        noteMode: noteMode,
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
        noteMode: noteMode,
      ),
    );

    // 4) Visual workflow diagrams + explaination.md
    final diagrams = await DiagramGenerator.generateClassDiagrams(
      targetDir: targetDir,
      title: analysis.meetingTitle,
      topics: analysis.topicExplanations,
      speakers: resolvedSpeakers,
      segments: segments,
      isVideo: noteMode == 'video',
    );
    final explanationFile =
        File('${targetDir.path}${Platform.pathSeparator}$fileExplanation');
    await explanationFile.writeAsString(
      _buildExplanationMarkdown(
        title: analysis.meetingTitle,
        startedAt: startedAt,
        durationSeconds: durationSeconds,
        analysis: analysis,
        speakers: resolvedSpeakers,
        workflowImageRel: diagrams.workflowImageRel,
        speakerImageRel: diagrams.speakerImageRel,
        noteMode: noteMode,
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
      explanationPath: explanationFile.path,
      noteMode: noteMode,
      audioWavPath: finalWavPath,
      segments: segments,
      speakers: resolvedSpeakers,
    );

    await _writeMetaJson(targetDir, record, analysis);
    return record;
  }

  Future<void> _writeMetaJson(
    Directory targetDir,
    MeetingRecord record,
    MeetingAnalysisResult? analysis,
  ) async {
    final payload = record.toJson();
    if (analysis != null) {
      payload['analysis'] = {
        'meetingTitle': analysis.meetingTitle,
        'folderSlug': analysis.folderSlug,
        'executiveSummary': analysis.executiveSummary,
        'topicsDiscussed': analysis.topicsDiscussed,
        'decisionsMade': analysis.decisionsMade,
        'importantPoints': analysis.importantPoints,
        'actionItems': analysis.actionItems,
        'risksAndBlockers': analysis.risksAndBlockers,
        'engineUsed': analysis.engineUsed,
        'classOverview': analysis.classOverview,
        'topicExplanations':
            analysis.topicExplanations.map((e) => e.toJson()).toList(),
      };
    }
    final metaFile = File('${targetDir.path}${Platform.pathSeparator}$fileMeta');
    await metaFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
  }

  Future<MeetingRecord> applySpeakerUpdates({
    required MeetingRecord record,
    required Map<String, String> renameMap,
    Map<String, String>? segmentOverrides,
    MeetingAnalysisResult? updatedAnalysis,
  }) async {
    final oldToNew = <String, String>{};
    final updatedSpeakers = ensureSpeakerProfiles(
      record.segments,
      existing: record.speakers,
    );

    for (final entry in renameMap.entries) {
      final prof = updatedSpeakers[entry.key];
      if (prof == null) continue;
      final prevLabel = prof.displayName;
      prof.customName = entry.value.trim();
      final nextLabel = prof.displayName;
      if (prevLabel != nextLabel) {
        oldToNew[prevLabel] = nextLabel;
      }
      if (prof.defaultLabel != nextLabel) {
        oldToNew[prof.defaultLabel] = nextLabel;
      }
    }

    if (segmentOverrides != null) {
      for (final seg in record.segments) {
        final newSid = segmentOverrides[seg.segmentId];
        if (newSid != null && newSid.isNotEmpty) {
          seg.speakerId = newSid;
          if (!updatedSpeakers.containsKey(newSid)) {
            final num = updatedSpeakers.keys
                    .where((k) => k != uncertainSpeakerId)
                    .length +
                1;
            updatedSpeakers[newSid] = SpeakerProfile(
              speakerId: newSid,
              defaultLabel: 'Person $num',
              colorArgb: speakerColorForIndex(num),
            );
          }
        }
      }
    }

    for (final seg in record.segments) {
      final prof = updatedSpeakers[seg.speakerId];
      if (prof != null) {
        seg.speakerLabel = prof.displayName;
      }
    }

    final targetDir = Directory(record.folderPath);
    final metaFile = File('${targetDir.path}${Platform.pathSeparator}$fileMeta');
    MeetingAnalysisResult? analysis = updatedAnalysis;
    if (analysis == null && await metaFile.exists()) {
      try {
        final rawMap = jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
        final rawAn = rawMap['analysis'] as Map<String, dynamic>?;
        if (rawAn != null) {
          List<String> sl(String k) =>
              (rawAn[k] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
          final parsedExplanations = (rawAn['topicExplanations'] as List<dynamic>? ?? [])
              .whereType<Map<String, dynamic>>()
              .map(TopicExplanation.fromJson)
              .toList();
          analysis = MeetingAnalysisResult(
            meetingTitle: rawAn['meetingTitle'] as String? ?? record.title,
            folderSlug: rawAn['folderSlug'] as String? ?? record.folderName,
            executiveSummary: rawAn['executiveSummary'] as String? ?? '',
            topicsDiscussed: sl('topicsDiscussed'),
            decisionsMade: sl('decisionsMade'),
            importantPoints: sl('importantPoints'),
            actionItems: sl('actionItems'),
            risksAndBlockers: sl('risksAndBlockers'),
            engineUsed: rawAn['engineUsed'] as String? ?? record.engineUsed,
            classOverview: rawAn['classOverview'] as String? ?? '',
            topicExplanations: parsedExplanations,
          );
        }
      } catch (_) {}
    }

    analysis ??= MeetingAnalysisResult(
      meetingTitle: record.title,
      folderSlug: record.folderName,
      executiveSummary: '',
      topicsDiscussed: const [],
      decisionsMade: const [],
      importantPoints: const [],
      actionItems: const [],
      risksAndBlockers: const [],
      engineUsed: record.engineUsed,
    );

    final replacedAnalysis = MeetingAnalysisResult(
      meetingTitle: _replaceSpeakerTokens(analysis.meetingTitle, oldToNew),
      folderSlug: analysis.folderSlug,
      executiveSummary: _replaceSpeakerTokens(analysis.executiveSummary, oldToNew),
      topicsDiscussed: analysis.topicsDiscussed
          .map((t) => _replaceSpeakerTokens(t, oldToNew))
          .toList(),
      decisionsMade: analysis.decisionsMade
          .map((d) => _replaceSpeakerTokens(d, oldToNew))
          .toList(),
      importantPoints: analysis.importantPoints
          .map((p) => _replaceSpeakerTokens(p, oldToNew))
          .toList(),
      actionItems: analysis.actionItems
          .map((a) => _replaceSpeakerTokens(a, oldToNew))
          .toList(),
      risksAndBlockers: analysis.risksAndBlockers
          .map((r) => _replaceSpeakerTokens(r, oldToNew))
          .toList(),
      engineUsed: analysis.engineUsed,
      classOverview: _replaceSpeakerTokens(analysis.classOverview, oldToNew),
      topicExplanations: analysis.topicExplanations
          .map(
            (te) => TopicExplanation(
              topic: _replaceSpeakerTokens(te.topic, oldToNew),
              timestampRange: te.timestampRange,
              simpleMeaning: _replaceSpeakerTokens(te.simpleMeaning, oldToNew),
              howSpeakerExplained:
                  _replaceSpeakerTokens(te.howSpeakerExplained, oldToNew),
              realExample: _replaceSpeakerTokens(te.realExample, oldToNew),
              workflowSteps: te.workflowSteps
                  .map((w) => _replaceSpeakerTokens(w, oldToNew))
                  .toList(),
            ),
          )
          .toList(),
    );

    return saveFinalMeeting(
      draftFolder: targetDir,
      startedAt: record.startedAt,
      endedAt: record.endedAt,
      segments: record.segments,
      analysis: replacedAnalysis,
      speakers: updatedSpeakers,
      audioWavPath: record.audioWavPath,
      customRoot: targetDir.parent.path,
      noteMode: record.noteMode,
    );
  }

  Future<MeetingRecord> updateSummaryFiles({
    required MeetingRecord existing,
    required MeetingAnalysisResult analysis,
  }) async {
    final targetDir = Directory(existing.folderPath);
    return saveFinalMeeting(
      draftFolder: targetDir,
      startedAt: existing.startedAt,
      endedAt: existing.endedAt,
      segments: existing.segments,
      analysis: analysis,
      speakers: existing.speakers,
      audioWavPath: existing.audioWavPath,
      customRoot: targetDir.parent.path,
      noteMode: existing.noteMode,
    );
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
            final rawMap =
                jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
            if ((rawMap['explanationPath'] as String? ?? '').isEmpty) {
              final expFile = File(
                '${entity.path}${Platform.pathSeparator}$fileExplanation',
              );
              if (await expFile.exists()) {
                rawMap['explanationPath'] = expFile.path;
              }
            }
            final rec = MeetingRecord.fromJson(rawMap);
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
    Map<String, SpeakerProfile> speakers = const {},
    String noteMode = 'meeting',
  }) {
    final isVideo = noteMode == 'video';
    final spkNames = speakers.entries
        .where((e) => e.key != uncertainSpeakerId)
        .map((e) => e.value.displayName)
        .toList();
    final buf = StringBuffer()
      ..writeln(isVideo
          ? '# $title — Complete Video Notes'
          : '# $title — Full Meeting Notes')
      ..writeln()
      ..writeln('- **Started:** ${DateFormat('yyyy-MM-dd HH:mm:ss').format(startedAt)}')
      ..writeln('- **Ended:** ${DateFormat('yyyy-MM-dd HH:mm:ss').format(endedAt)}')
      ..writeln('- **Duration:** ${_formatDuration(durationSeconds)}')
      ..writeln('- **Mode:** ${isVideo ? "Video Note-Taker" : "Meeting Notes Taker"}')
      ..writeln('- **AI Engine:** $engineUsed');
    if (!isVideo) {
      buf.writeln(
          '- **Speakers Detected:** ${spkNames.isEmpty ? "None" : spkNames.join(", ")}');
    }
    buf
      ..writeln('- **Total Utterances:** ${segments.length}')
      ..writeln()
      ..writeln('---')
      ..writeln()
      ..writeln(isVideo ? '## Continuous Video Notes' : '## Complete Transcript')
      ..writeln();

    if (segments.isEmpty) {
      buf.writeln('_No speech transcript was recorded._');
    } else {
      for (final seg in segments) {
        final ts = seg.clockLabel;
        if (isVideo || seg.speakerLabel.isEmpty) {
          buf.writeln('- **[$ts]** ${seg.text}');
        } else {
          final label = speakers[seg.speakerId]?.displayName ?? seg.speakerLabel;
          buf.writeln('- **[$ts] $label:** ${seg.text}');
        }
      }
      buf
        ..writeln()
        ..writeln('---')
        ..writeln()
        ..writeln(isVideo ? '## Full Unbroken Notes' : '## Continuous Notes')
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
    String noteMode = 'meeting',
  }) {
    final isVideo = noteMode == 'video';
    final buf = StringBuffer()
      ..writeln(isVideo ? '# $title — Video Summary' : '# $title — Meeting Summary')
      ..writeln()
      ..writeln('- **Date:** ${DateFormat('yyyy-MM-dd HH:mm').format(startedAt)}')
      ..writeln('- **Duration:** ${_formatDuration(durationSeconds)}')
      ..writeln('- **Generated By:** ${analysis.engineUsed}')
      ..writeln()
      ..writeln('## Executive Summary')
      ..writeln()
      ..writeln(analysis.executiveSummary)
      ..writeln()
      ..writeln(isVideo ? '## Key Topics Covered' : '## Key Topics Discussed')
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
      ..writeln(isVideo ? '## Key Conclusions' : '## Decisions Made')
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
    String noteMode = 'meeting',
  }) {
    final isVideo = noteMode == 'video';
    final buf = StringBuffer()
      ..writeln(isVideo
          ? '# $title — Key Takeaways & Action Items'
          : '# $title — Important Points & Things To Do')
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

  String _buildExplanationMarkdown({
    required String title,
    required DateTime startedAt,
    required int durationSeconds,
    required MeetingAnalysisResult analysis,
    required Map<String, SpeakerProfile> speakers,
    required String workflowImageRel,
    required String speakerImageRel,
    String noteMode = 'meeting',
  }) {
    final isVideo = noteMode == 'video';
    final spkNames = speakers.entries
        .where((e) => e.key != uncertainSpeakerId)
        .map((e) => e.value.displayName)
        .toList();

    final buf = StringBuffer()
      ..writeln('# $title — Complete Simple Explanation & Class Workflows')
      ..writeln()
      ..writeln('- **Date:** ${DateFormat('yyyy-MM-dd HH:mm').format(startedAt)}')
      ..writeln('- **Duration:** ${_formatDuration(durationSeconds)}')
      ..writeln(
        '- **Mode:** ${isVideo ? 'Video / Class Note-Taker' : 'Live Class & Meeting Explanation'}',
      )
      ..writeln('- **AI Engine:** ${analysis.engineUsed}')
      ..writeln(
        '- **Topics Covered:** ${maxInt(analysis.topicExplanations.length, analysis.topicsDiscussed.length)}',
      );
    if (!isVideo && spkNames.isNotEmpty) {
      buf.writeln('- **Speakers / Instructors:** ${spkNames.join(', ')}');
    }

    final overview = analysis.classOverview.trim().isNotEmpty
        ? analysis.classOverview.trim()
        : analysis.executiveSummary;

    buf
      ..writeln()
      ..writeln('---')
      ..writeln()
      ..writeln('## Simple Class Overview (In Plain Words)')
      ..writeln()
      ..writeln(overview)
      ..writeln()
      ..writeln('---')
      ..writeln()
      ..writeln('## Visual Class Concept Workflow')
      ..writeln()
      ..writeln('![Complete Class Workflow]($workflowImageRel)')
      ..writeln()
      ..writeln('### End-to-End Concept Flow (Mermaid Diagram)')
      ..writeln()
      ..writeln('```mermaid')
      ..writeln('flowchart LR');

    final topics = analysis.topicExplanations;
    if (topics.isNotEmpty) {
      for (var i = 0; i < topics.length; i++) {
        final safeTopic = topics[i].topic.replaceAll('"', "'");
        buf.writeln(
          '    T${i + 1}["${i + 1}. $safeTopic (${topics[i].timestampRange})"]',
        );
        if (i > 0) {
          buf.writeln('    T$i --> T${i + 1}');
        }
      }
    } else {
      buf.writeln(
        '    T1["Class Core Overview"] --> T2["Key Takeaways & Action Steps"]',
      );
    }

    buf
      ..writeln('```')
      ..writeln()
      ..writeln('---')
      ..writeln()
      ..writeln(
        isVideo
            ? '## How the Instructor Explained the Class'
            : '## How the Speakers Explained Each Part',
      )
      ..writeln()
      ..writeln('![How the Speaker Explained the Class]($speakerImageRel)')
      ..writeln()
      ..writeln('---')
      ..writeln()
      ..writeln(
        '## All Topics Explained Simply (With Examples & Step-by-Step Workflows)',
      )
      ..writeln();

    if (topics.isEmpty) {
      for (var i = 0; i < analysis.topicsDiscussed.length; i++) {
        buf
          ..writeln('### ${i + 1}. ${analysis.topicsDiscussed[i]}')
          ..writeln()
          ..writeln('- **Simple Meaning:** ${analysis.executiveSummary}')
          ..writeln();
      }
    } else {
      final coveredLower = topics.map((e) => e.topic.toLowerCase()).toList();
      for (var i = 0; i < topics.length; i++) {
        final te = topics[i];
        buf
          ..writeln('### ${i + 1}. ${te.topic} (`${te.timestampRange}`)')
          ..writeln()
          ..writeln('- **In Simple Words:** ${te.simpleMeaning}')
          ..writeln('- **How It Was Explained in Class:** ${te.howSpeakerExplained}')
          ..writeln('- **Worked / Real-World Example:** ${te.realExample}');
        if (te.workflowSteps.isNotEmpty) {
          buf.writeln('- **Step-by-Step Workflow:**');
          for (var s = 0; s < te.workflowSteps.length; s++) {
            buf.writeln('  ${s + 1}. ${te.workflowSteps[s]}');
          }
        }
        buf.writeln();
      }

      final extraTopics = analysis.topicsDiscussed
          .where(
            (t) => !coveredLower.any(
              (c) => t.toLowerCase().contains(c) || c.contains(t.toLowerCase()),
            ),
          )
          .toList();
      if (extraTopics.isNotEmpty) {
        buf
          ..writeln('### Additional Supporting Topics Covered')
          ..writeln();
        for (final t in extraTopics) {
          buf.writeln('- **$t**');
        }
        buf.writeln();
      }
    }

    buf
      ..writeln('---')
      ..writeln()
      ..writeln(
        isVideo
            ? '## Key Principles & Outcomes'
            : '## Decisions & Key Takeaways',
      )
      ..writeln();
    final outcomes = analysis.decisionsMade.isNotEmpty
        ? analysis.decisionsMade
        : analysis.importantPoints;
    for (final d in outcomes) {
      buf.writeln('- $d');
    }

    buf
      ..writeln()
      ..writeln('## Practice & Next Steps (Workflow Checklist)')
      ..writeln();
    if (analysis.actionItems.isEmpty) {
      buf.writeln('- [ ] Review the class workflow above and practice key concepts.');
    } else {
      for (final item in analysis.actionItems) {
        buf.writeln('- [ ] $item');
      }
    }

    if (analysis.risksAndBlockers.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('## Common Pitfalls & Watch-Outs')
        ..writeln();
      for (final r in analysis.risksAndBlockers) {
        buf.writeln('- $r');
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

  /// Parses an uploaded Full Notes / Markdown file into timestamped
  /// [TranscriptSegment] entries and inferred [SpeakerProfile] speakers.
  static ({
    String titleHint,
    List<TranscriptSegment> segments,
    Map<String, SpeakerProfile> speakers,
    String noteMode,
  }) parseNotesMarkdownSegments(
    String rawMd, {
    DateTime? startedAt,
  }) {
    final baseDt = startedAt ?? DateTime.now();
    var titleHint = '';
    var noteMode = 'meeting';
    final segments = <TranscriptSegment>[];
    final speakerIds = <String, String>{};
    final speakers = <String, SpeakerProfile>{};

    final tsSpkRe = RegExp(
      r'^(?:[-*]\s*)?(?:\*\*)?\[(\d{1,2}:\d{2}(?::\d{2})?)\](?:\*\*)?\s+(?:\*\*)?([^:*\n]{1,48}):(?:\*\*)?\s*(.+)$',
    );
    final tsOnlyRe = RegExp(
      r'^(?:[-*]\s*)?(?:\*\*)?\[(\d{1,2}:\d{2}(?::\d{2})?)\](?:\*\*)?\s+(.+)$',
    );

    double parseOffset(String clock) {
      final parts = clock.split(':').map((x) => int.tryParse(x) ?? 0).toList();
      if (parts.length == 3) {
        return (parts[0] * 3600 + parts[1] * 60 + parts[2]).toDouble();
      }
      if (parts.length == 2) {
        return (parts[0] * 60 + parts[1]).toDouble();
      }
      return 0.0;
    }

    String getSpeakerId(String label) {
      final clean = label.trim().isEmpty ? 'Person 1' : label.trim();
      if (!speakerIds.containsKey(clean)) {
        final nextNum = speakerIds.length + 1;
        final sid = 'spk_$nextNum';
        speakerIds[clean] = sid;
        speakers[sid] = SpeakerProfile(
          speakerId: sid,
          defaultLabel: clean,
          customName: clean.startsWith('Person ') ? '' : clean,
          colorArgb: speakerColorForIndex(nextNum),
        );
      }
      return speakerIds[clean]!;
    }

    var sawTsOnly = false;
    for (final rawLine in rawMd.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line == '---') continue;

      if (line.startsWith('# ')) {
        if (titleHint.isEmpty) {
          titleHint = line
              .substring(2)
              .trim()
              .replaceFirst(
                RegExp(
                  r'\s+[—-]\s+(?:Full Meeting Notes|Complete Video Notes|Meeting Summary).*$',
                  caseSensitive: false,
                ),
                '',
              )
              .trim();
        }
        continue;
      }

      if (line.toLowerCase().contains('mode:') &&
          line.toLowerCase().contains('video')) {
        noteMode = 'video';
        continue;
      }

      if (line.startsWith('- **') &&
          const [
            'Started:**',
            'Ended:**',
            'Duration:**',
            'AI Engine:**',
            'Speakers Detected:**',
            'Total Segments:**',
            'Mode:**',
            'Date:**',
          ].any(line.contains)) {
        continue;
      }

      if (line.startsWith('## ')) {
        final low = line.toLowerCase();
        if (low.contains('continuous video notes') ||
            low.contains('continuous notes') ||
            low.contains('speaker breakdown')) {
          break;
        }
        if (low.contains('complete transcript') ||
            low.contains('timestamped video notes') ||
            low.contains('chronological transcript')) {
          continue;
        }
      }

      final mSpk = tsSpkRe.firstMatch(line);
      if (mSpk != null) {
        final offset = parseOffset(mSpk.group(1)!);
        final spLabel = mSpk.group(2)!.trim();
        final txt = mSpk.group(3)!.trim();
        if (txt.isNotEmpty) {
          final sid = getSpeakerId(spLabel);
          segments.add(
            TranscriptSegment(
              timestamp: baseDt.add(Duration(seconds: offset.round())),
              source: 'file',
              speakerId: sid,
              speakerLabel: spLabel,
              text: txt,
              offsetSeconds: offset,
            ),
          );
        }
        continue;
      }

      final mTs = tsOnlyRe.firstMatch(line);
      if (mTs != null) {
        sawTsOnly = true;
        final offset = parseOffset(mTs.group(1)!);
        final txt = mTs.group(2)!.trim();
        if (txt.isNotEmpty) {
          segments.add(
            TranscriptSegment(
              timestamp: baseDt.add(Duration(seconds: offset.round())),
              source: noteMode == 'video' ? 'video' : 'file',
              speakerId: 'spk_1',
              speakerLabel: noteMode == 'video' ? '' : 'Speaker 1',
              text: txt,
              offsetSeconds: offset,
            ),
          );
        }
        continue;
      }

      var cleanLine = line
          .replaceFirst(RegExp(r'^#{2,6}\s+'), '')
          .replaceFirst(RegExp(r'^[-*]\s+'), '')
          .replaceAll('**', '')
          .trim();
      if (cleanLine.length >= 8 &&
          !cleanLine.toLowerCase().startsWith('no speech content')) {
        final offset = (segments.length * 20).toDouble();
        segments.add(
          TranscriptSegment(
            timestamp: baseDt.add(Duration(seconds: offset.round())),
            source: 'file',
            speakerId: 'spk_1',
            speakerLabel: noteMode == 'video' ? '' : 'Speaker 1',
            text: cleanLine,
            offsetSeconds: offset,
          ),
        );
      }
    }

    if (sawTsOnly && speakerIds.isEmpty) {
      noteMode = 'video';
      speakers.clear();
    }
    return (
      titleHint: titleHint,
      segments: segments,
      speakers: speakers,
      noteMode: noteMode,
    );
  }
}
