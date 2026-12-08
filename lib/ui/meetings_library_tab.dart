import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../models/meeting_models.dart';
import '../services/meeting_coordinator.dart';
import 'doc_options_dialog.dart';
import 'meeting_detail_screen.dart';

class MeetingsLibraryTab extends StatefulWidget {
  const MeetingsLibraryTab({super.key, required this.coordinator});

  final MeetingCoordinator coordinator;

  @override
  State<MeetingsLibraryTab> createState() => _MeetingsLibraryTabState();
}

class _MeetingsLibraryTabState extends State<MeetingsLibraryTab> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = widget.coordinator;
    final filtered = c.meetings.where((m) {
      if (_query.trim().isEmpty) return true;
      final q = _query.toLowerCase();
      return m.title.toLowerCase().contains(q) ||
          m.folderName.toLowerCase().contains(q) ||
          m.segments.any((s) => s.text.toLowerCase().contains(q));
    }).toList();

    return Column(
      children: [
        if (c.status == ListenerStatus.processingNotes &&
            c.statusBanner.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Card(
              color: Theme.of(context).colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: Text(c.statusBanner)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(),
                  ],
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search meetings, folders, or transcript text...',
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Folder: ${c.meetingsRootPath}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: c.status == ListenerStatus.processingNotes
                        ? null
                        : () async {
                            final picked =
                                await FilePicker.pickFile(type: FileType.any);
                            final path = picked?.path;
                            if (path == null || !context.mounted) return;
                            final chosen = await showDocGenOptionsDialog(
                              context,
                              c.settings.buildDocOptions(),
                            );
                            if (chosen == null || !context.mounted) return;
                            try {
                              final rec = await c.createFromNotesMarkdown(
                                path,
                                docOptions: chosen, guideRequested: true,
                              );
                              if (context.mounted && c.status == ListenerStatus.idle) {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => MeetingDetailScreen(
                                      record: rec,
                                      coordinator: c,
                                      initialTabIndex: 3,
                                    ),
                                  ),
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('$e')),
                                );
                              }
                            }
                          },
                    icon: const Icon(Icons.description_outlined, size: 18),
                    label: const Text('Notes (.md) -> Explain'),
                  ),
                  TextButton.icon(
                    onPressed: c.meetings.isEmpty
                        ? null
                        : () async {
                            final cleared = await c.flushUiMeetings();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Flushed $cleared item(s) from UI list. Folders on disk were kept untouched.',
                                  ),
                                ),
                              );
                            }
                          },
                    icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                    label: const Text('Flush UI'),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: c.refreshMeetings,
                    icon: const Icon(Icons.refresh, size: 20),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      c.meetings.isEmpty
                          ? 'No meetings saved yet.\nEvery completed session creates 4 Markdown files + visual explaination.md.'
                          : 'No meetings match "$_query".',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  itemCount: filtered.length,
                  itemBuilder: (ctx, i) {
                    final m = filtered[i];
                    final mins = (m.durationSeconds / 60).ceil();
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.folder_copy_outlined),
                        ),
                        title: Text(
                          m.title,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${DateFormat('MMM d, yyyy • HH:mm').format(m.startedAt)} • ${mins}m • ${m.engineUsed}\nFolder: ${m.folderName}',
                        ),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => MeetingDetailScreen(
                                record: m,
                                coordinator: c,
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
