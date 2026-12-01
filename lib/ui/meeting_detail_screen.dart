import 'dart:io';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../models/meeting_models.dart';
import '../services/meeting_coordinator.dart';

class MeetingDetailScreen extends StatefulWidget {
  const MeetingDetailScreen({
    super.key,
    required this.record,
    required this.coordinator,
  });

  final MeetingRecord record;
  final MeetingCoordinator coordinator;

  @override
  State<MeetingDetailScreen> createState() => _MeetingDetailScreenState();
}

class _MeetingDetailScreenState extends State<MeetingDetailScreen> {
  late MeetingRecord _record;
  String _fullNotes = '';
  String _summary = '';
  String _highlights = '';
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
    if (mounted) setState(() => _loading = false);
  }

  Future<String> _readSafe(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) return await f.readAsString();
      return '_File not found: $path _';
    } catch (e) {
      return '_Failed to read file: $e _';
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

  Future<void> _shareThreeFiles() async {
    final files = <XFile>[];
    for (final p in [
      _record.fullNotesPath,
      _record.summaryPath,
      _record.highlightsPath,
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

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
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
              tooltip: 'Share 3 Markdown files',
              icon: const Icon(Icons.share_outlined),
              onPressed: _shareThreeFiles,
            ),
            if (Platform.isWindows)
              IconButton(
                tooltip: 'Open Folder in Explorer',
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
                      'This permanently deletes "${_record.folderName}" and its 3 Markdown files.',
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
          bottom: const TabBar(
            tabs: [
              Tab(text: '1. Full Notes'),
              Tab(text: '2. Summary'),
              Tab(text: '3. Points & To-Dos'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  _MarkdownPane(
                    fileName: '01_Full_Meeting_Notes.md',
                    content: _fullNotes,
                  ),
                  _MarkdownPane(
                    fileName: '02_Meeting_Summary.md',
                    content: _summary,
                  ),
                  _MarkdownPane(
                    fileName: '03_Important_Points_And_Todos.md',
                    content: _highlights,
                  ),
                ],
              ),
      ),
    );
  }
}

class _MarkdownPane extends StatelessWidget {
  const _MarkdownPane({required this.fileName, required this.content});

  final String fileName;
  final String content;

  @override
  Widget build(BuildContext context) {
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
            padding: const EdgeInsets.all(16),
          ),
        ),
      ],
    );
  }
}
