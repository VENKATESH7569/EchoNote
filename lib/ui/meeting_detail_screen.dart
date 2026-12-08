import 'dart:io';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../models/meeting_models.dart';
import '../services/meeting_coordinator.dart';
import 'manage_speakers_widget.dart';
import 'doc_options_dialog.dart';

class MeetingDetailScreen extends StatefulWidget {
  const MeetingDetailScreen({
    super.key,
    required this.record,
    required this.coordinator,
    this.initialTabIndex = 0,
  });

  final MeetingRecord record;
  final MeetingCoordinator coordinator;
  final int initialTabIndex;

  @override
  State<MeetingDetailScreen> createState() => _MeetingDetailScreenState();
}

class _MeetingDetailScreenState extends State<MeetingDetailScreen> {
  late MeetingRecord _record;
  String _fullNotes = '';
  String _summary = '';
  String _highlights = '';
  String _explanation = '';
  bool _loading = true;
  bool _resummarizing = false;

  @override
  void initState() {
    super.initState();
    _record = widget.record;
    _loadFiles();
  }

  Future<void> _loadFiles() async {
    setState(() => _loading = true);
    _fullNotes = await _readSafe(_record.fullNotesPath);
    _summary = await _readSafe(_record.summaryPath);
    _highlights = await _readSafe(_record.highlightsPath);
    final expPreviewPath =
        '${_record.folderPath}${Platform.pathSeparator}explaination.md';
    _explanation = await _readSafe(expPreviewPath);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _openOrShareDocx() async {
    final docxPath = _record.explanationPath.endsWith('.docx')
        ? _record.explanationPath
        : '${_record.folderPath}${Platform.pathSeparator}explaination.docx';
    if (!await File(docxPath).exists()) return;
    if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', docxPath]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [docxPath]);
    } else {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(docxPath)],
          subject: '${_record.title} — explaination.docx',
          text: 'Visual Explanation Word Document (explaination.docx)',
        ),
      );
    }
  }

  Future<String> _readSafe(String path) async {
    try {
      if (path.isEmpty) return '_This output was not selected._';
      final f = File(path);
      if (await f.exists()) return await f.readAsString();
      return '_File not found: $path _';
    } catch (e) {
      return '_Failed to read file: $e _';
    }
  }

  Future<void> _generateGuide() async {
    final coordinator = widget.coordinator;
    final options = await showDocGenOptionsDialog(
      context, coordinator.settings.buildDocOptions(),
    );
    if (options == null || !mounted) return;
    setState(() => _resummarizing = true);
    try {
      final result = await coordinator.createFromNotesMarkdown(
        _record.fullNotesPath, docOptions: options, guideRequested: true,
        rawOverride: _record.fullNotesPath.isEmpty ? _record.segments
            .map((s) => '- **[${s.clockLabel}] ${s.speakerLabel}:** ${s.text}').join('\n') : null,
      );
      if (!mounted) return;
      _record = result;
      await _loadFiles();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _resummarizing = false);
    }
  }

  Future<void> _resummarize() async {
    setState(() => _resummarizing = true);
    try {
      final updated = await widget.coordinator.resummarizeMeeting(_record);
      _record = updated;
      await _loadFiles();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Updated using ${updated.engineUsed}')),
        );
      }
    } finally {
      if (mounted) setState(() => _resummarizing = false);
    }
  }

  Future<void> _shareAllFiles() async {
    final files = <XFile>[];
    final expPath = _record.explanationPath.isNotEmpty
        ? _record.explanationPath
        : '${_record.folderPath}${Platform.pathSeparator}explaination.docx';
    for (final p in [
      _record.fullNotesPath,
      _record.summaryPath,
      _record.highlightsPath,
      expPath,
    ]) {
      if (await File(p).exists()) {
        files.add(XFile(p));
      }
    }
    if (files.isEmpty) return;
    await SharePlus.instance.share(
      ShareParams(
        files: files,
        subject: _record.title,
        text: 'EchoNote meeting files for ${_record.title}',
      ),
    );
  }

  Future<void> _reassignSegment(String segmentId, String targetSpeakerId) async {
    setState(() => _resummarizing = true);
    try {
      final updated = await widget.coordinator.reassignSegmentSpeaker(
        _record,
        segmentId,
        targetSpeakerId,
      );
      _record = updated;
      await _loadFiles();
    } finally {
      if (mounted) setState(() => _resummarizing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = _record.noteMode == 'video';
    final tabCount = isVideo ? 4 : 5;
    return DefaultTabController(
      length: tabCount,
      initialIndex: widget.initialTabIndex.clamp(0, tabCount - 1),
      child: Scaffold(
        appBar: AppBar(
          title: Text(_record.title),
          actions: [
            if (_resummarizing)
              const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                tooltip: 'Re-summarize with current AI',
                icon: const Icon(Icons.auto_awesome),
                onPressed: _resummarize,
              ),
            IconButton(
              tooltip: 'Share 4 Markdown files',
              icon: const Icon(Icons.share_outlined),
              onPressed: _shareAllFiles,
            ),
            if (Platform.isWindows || Platform.isMacOS)
              IconButton(
                tooltip: Platform.isMacOS
                    ? 'Open Folder in Finder'
                    : 'Open Folder in Explorer',
                icon: const Icon(Icons.folder_open),
                onPressed: () =>
                    widget.coordinator.openMeetingFolder(_record.folderPath),
              ),
            IconButton(
              tooltip: 'Delete Meeting',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Delete Meeting Folder?'),
                    content: Text(
                      'This permanently deletes "${_record.folderName}" and its 4 Markdown files & diagrams.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Delete'),
                      ),
                    ],
                  ),
                );
                if (ok == true) {
                  await widget.coordinator.deleteMeeting(_record);
                  if (!context.mounted) return;
                  Navigator.of(context).pop();
                }
              },
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabs: [
              const Tab(text: '1. Full Notes'),
              const Tab(text: '2. Summary'),
              const Tab(text: '3. Points & To-Dos'),
              const Tab(text: '4. Explanation'),
              if (!isVideo) const Tab(text: '5. Manage Speakers'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  _InteractiveNotesPane(
                    record: _record,
                    markdownFallback: _fullNotes,
                    onReassign: isVideo ? null : _reassignSegment,
                  ),
                  _MarkdownPane(
                    fileName: '02_Meeting_Summary.md',
                    content: _summary,
                    baseDirPath: _record.folderPath,
                  ),
                  _MarkdownPane(
                    fileName: '03_Important_Points_And_Todos.md',
                    content: _highlights,
                    baseDirPath: _record.folderPath,
                  ),
                  Column(
                    children: [
                      MaterialBanner(
                        content: AnimatedBuilder(
                          animation: widget.coordinator,
                          builder: (context, _) => Text(_resummarizing
                              ? widget.coordinator.statusBanner
                              : 'Learning document'),
                        ),
                        actions: [
                          TextButton(
                            onPressed: _resummarizing || widget.coordinator.status != ListenerStatus.idle
                                ? null : _generateGuide,
                            child: const Text('Generate learning guide'),
                          ),
                          TextButton.icon(
                            onPressed: _openOrShareDocx,
                            icon: const Icon(Icons.description_outlined),
                            label: Text(
                              (Platform.isWindows || Platform.isMacOS)
                                  ? 'Open Word document'
                                  : 'Open / Share .docx',
                            ),
                          ),
                        ],
                      ),
                      Expanded(
                        child: _MarkdownPane(
                          fileName: 'explaination.docx (Visual Preview)',
                          content: _explanation,
                          baseDirPath: _record.folderPath,
                        ),
                      ),
                    ],
                  ),
                  if (!isVideo)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: ManageSpeakersPanel(
                        record: _record,
                        showSkip: false,
                        onApply: (renameMap) async {
                          final updated = await widget.coordinator.applySpeakerUpdates(
                            _record,
                            renameMap,
                          );
                          _record = updated;
                          await _loadFiles();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Speaker names updated across transcript, summary & notes.',
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _InteractiveNotesPane extends StatelessWidget {
  const _InteractiveNotesPane({
    required this.record,
    required this.markdownFallback,
    required this.onReassign,
  });

  final MeetingRecord record;
  final String markdownFallback;
  final Future<void> Function(String segmentId, String targetSpeakerId)?
      onReassign;

  @override
  Widget build(BuildContext context) {
    final isVideo = record.noteMode == 'video';
    if (record.segments.isEmpty) {
      return _MarkdownPane(
        fileName: '01_Full_Meeting_Notes.md',
        content: markdownFallback,
      );
    }
    final cs = Theme.of(context).colorScheme;
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: record.segments.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) {
        final seg = record.segments[i];
        final ts = seg.clockLabel;
        final prof = record.speakers[seg.speakerId];
        final spkColor = prof != null
            ? Color(prof.colorArgb)
            : Color(speakerColorForIndex(1));
        final displayLabel = prof?.displayName ?? seg.speakerLabel;

        return Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                ts,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 8),
              if (!isVideo && displayLabel.isNotEmpty) ...[
                PopupMenuButton<String>(
                  enabled: onReassign != null,
                  tooltip: 'Tap to change speaker',
                  onSelected: (target) => onReassign?.call(seg.segmentId, target),
                  itemBuilder: (_) => [
                    for (final entry in record.speakers.entries)
                      if (entry.key != seg.speakerId)
                        PopupMenuItem(
                          value: entry.key,
                          child: Text('Reassign to ${entry.value.displayName}'),
                        ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: '__new__',
                      child: Text('+ Assign as New Speaker'),
                    ),
                  ],
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: spkColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(6),
                      border:
                          Border.all(color: spkColor.withValues(alpha: 0.45)),
                    ),
                    child: Text(
                      displayLabel,
                      style: TextStyle(
                        color: spkColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(child: SelectableText(seg.text)),
            ],
          ),
        );
      },
    );
  }
}

class _MarkdownPane extends StatelessWidget {
  const _MarkdownPane({
    required this.fileName,
    required this.content,
    this.baseDirPath,
  });

  final String fileName;
  final String content;
  final String? baseDirPath;

  @override
  Widget build(BuildContext context) {
    final imageDir = (baseDirPath != null && baseDirPath!.isNotEmpty)
        ? Uri.directory(baseDirPath!).toString()
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Text(
            'File: $fileName',
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        Expanded(
          child: Markdown(
            data: content,
            selectable: true,
            imageDirectory: imageDir,
            padding: const EdgeInsets.all(16),
          ),
        ),
      ],
    );
  }
}
