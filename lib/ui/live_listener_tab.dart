import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/meeting_models.dart';
import '../services/meeting_coordinator.dart';
import 'meeting_detail_screen.dart';

class LiveListenerTab extends StatefulWidget {
  const LiveListenerTab({
    super.key,
    required this.coordinator,
    required this.onNavigateToModels,
  });

  final MeetingCoordinator coordinator;
  final VoidCallback onNavigateToModels;

  @override
  State<LiveListenerTab> createState() => _LiveListenerTabState();
}

class _LiveListenerTabState extends State<LiveListenerTab> {
  final ScrollController _scrollController = ScrollController();
  int _lastSegmentCount = 0;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _autoScrollIfNeeded(int count) {
    if (count > _lastSegmentCount) {
      _lastSegmentCount = count;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.coordinator;
    final status = c.status;
    final segments = c.liveSegments;
    _autoScrollIfNeeded(segments.length);

    final isActive = status == ListenerStatus.listening ||
        status == ListenerStatus.paused ||
        status == ListenerStatus.standbyAutoDetect;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (!c.isAsrLoaded)
          Card(
            color: Theme.of(context).colorScheme.tertiaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.download_for_offline_outlined),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'One-Time Setup: Download Free Offline Speech Model',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    c.isDownloadingModel
                        ? c.modelStatusMessage
                        : 'Download the free 30 MB Moonshine speech model once so meetings transcribe offline.',
                  ),
                  if (c.isDownloadingModel) ...[
                    const SizedBox(height: 10),
                    LinearProgressIndicator(value: c.modelDownloadProgress),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: c.isDownloadingModel
                            ? null
                            : c.downloadSelectedModel,
                        icon: const Icon(Icons.download_rounded),
                        label: const Text('Download Speech Model (30 MB)'),
                      ),
                      OutlinedButton(
                        onPressed: widget.onNavigateToModels,
                        child: const Text('All AI & Model Options'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (c.statusBanner.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Card(
              color: Theme.of(context).colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, size: 20),
                    const SizedBox(width: 10),
                    Expanded(child: Text(c.statusBanner)),
                  ],
                ),
              ),
            ),
          ),
        _buildHeroCard(context, c, isActive),
        const SizedBox(height: 16),
        _buildSourceToggles(context, c, isActive),
        const SizedBox(height: 16),
        _buildQuickTools(context, c, isActive),
        const SizedBox(height: 16),
        _buildTranscriptPanel(context, segments, status),
      ],
    );
  }

  Widget _buildHeroCard(
    BuildContext context,
    MeetingCoordinator c,
    bool isActive,
  ) {
    final cs = Theme.of(context).colorScheme;
    final status = c.status;

    String title;
    Color accent;
    IconData icon;
    switch (status) {
      case ListenerStatus.idle:
        title = 'Ready to Listen';
        accent = cs.primary;
        icon = Icons.mic_none_rounded;
      case ListenerStatus.standbyAutoDetect:
        title = 'Background Auto-Detect Active';
        accent = Colors.teal;
        icon = Icons.hearing_rounded;
      case ListenerStatus.listening:
        title = 'Listening & Taking Notes';
        accent = Colors.redAccent;
        icon = Icons.graphic_eq_rounded;
      case ListenerStatus.paused:
        title = 'Listener Paused';
        accent = Colors.amber.shade700;
        icon = Icons.pause_circle_outline_rounded;
      case ListenerStatus.processingNotes:
        title = 'Generating 3 Meeting Files...';
        accent = cs.secondary;
        icon = Icons.auto_awesome;
    }

    final elapsed = c.elapsedDuration;
    final hh = elapsed.inHours.toString().padLeft(2, '0');
    final mm = (elapsed.inMinutes % 60).toString().padLeft(2, '0');
    final ss = (elapsed.inSeconds % 60).toString().padLeft(2, '0');

    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: accent.withValues(alpha: 0.14),
                  child: Icon(icon, color: accent, size: 28),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        status == ListenerStatus.paused
                            ? 'Paused at $hh:$mm:$ss  •  Tap Resume to continue this meeting'
                            : status == ListenerStatus.listening
                                ? 'Elapsed: $hh:$mm:$ss  •  ${c.liveSegments.length} utterances'
                                : 'Captures meeting audio in background and writes 3 Markdown files',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: status == ListenerStatus.processingNotes
                    ? null
                    : (c.currentRms * 5.0).clamp(0.02, 1.0),
                minHeight: 8,
                backgroundColor: cs.surfaceContainerHighest,
                color: accent,
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (!isActive && status != ListenerStatus.processingNotes)
                  FilledButton.icon(
                    onPressed: () => c.startListening(
                      standbyAutoDetect: c.settings.autoDetectMeetings,
                    ),
                    icon: const Icon(Icons.fiber_manual_record),
                    label: Text(
                      c.settings.autoDetectMeetings
                          ? 'Start Background Auto-Listen'
                          : 'Start Meeting Listener',
                    ),
                  ),
                if (isActive) ...[
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.redAccent,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () async {
                      final rec = await c.stopAndGenerateNotes();
                      if (rec != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Saved 3 files in ${rec.folderName}'),
                            action: SnackBarAction(
                              label: 'Open',
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => MeetingDetailScreen(
                                      record: rec,
                                      coordinator: c,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('Stop & Save 3 Files'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: status == ListenerStatus.paused
                          ? Colors.green.shade600
                          : Colors.amber.shade700,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: c.togglePause,
                    icon: Icon(
                      status == ListenerStatus.paused
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                    ),
                    label: Text(
                      status == ListenerStatus.paused
                          ? 'Resume Listening'
                          : 'Pause Listening',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.moveToBackground,
                    icon: Icon(
                      Platform.isWindows
                          ? Icons.minimize_rounded
                          : Icons.notifications_active_outlined,
                    ),
                    label: Text(
                      Platform.isWindows
                          ? 'Hide to Tray'
                          : 'Keep in Background',
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceToggles(
    BuildContext context,
    MeetingCoordinator c,
    bool isActive,
  ) {
    final s = c.settings;
    return Card(
      child: Column(
        children: [
          SwitchListTile(
            secondary: const Icon(Icons.mic_outlined),
            title: const Text('Capture Microphone (Your Voice)'),
            subtitle: const Text('Records what you speak during the meeting'),
            value: s.captureMic,
            onChanged: isActive
                ? null
                : (v) => c.updateSettings(s.copyWith(captureMic: v)),
          ),
          const Divider(height: 1),
          SwitchListTile(
            secondary: const Icon(Icons.speaker_group_outlined),
            title: const Text('Capture System / Meeting Audio'),
            subtitle: Text(
              Platform.isWindows
                  ? 'WASAPI loopback: captures Zoom, Teams, Meet & browser audio'
                  : 'Android 10+: captures playback from meeting apps (requires prompt)',
            ),
            value: s.captureSystemAudio,
            onChanged: isActive
                ? null
                : (v) => c.updateSettings(s.copyWith(captureSystemAudio: v)),
          ),
          const Divider(height: 1),
          SwitchListTile(
            secondary: const Icon(Icons.auto_mode_outlined),
            title: const Text('Auto-Detect Meetings in Background'),
            subtitle: const Text(
              'Stays on standby, auto-starts when speech begins, and saves after 90s silence',
            ),
            value: s.autoDetectMeetings,
            onChanged: isActive
                ? null
                : (v) => c.updateSettings(s.copyWith(autoDetectMeetings: v)),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickTools(
    BuildContext context,
    MeetingCoordinator c,
    bool isActive,
  ) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        OutlinedButton.icon(
          onPressed: isActive || c.status == ListenerStatus.processingNotes
              ? null
              : () async {
                  final picked = await FilePicker.pickFile(
                    type: FileType.custom,
                    allowedExtensions: ['wav'],
                  );
                  final path = picked?.path;
                  if (path == null) return;
                  try {
                    final rec = await c.importWavRecording(path);
                    if (context.mounted) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => MeetingDetailScreen(
                            record: rec,
                            coordinator: c,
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
          icon: const Icon(Icons.audio_file_outlined),
          label: const Text('Transcribe .WAV Recording'),
        ),
        OutlinedButton.icon(
          onPressed: isActive || c.status == ListenerStatus.processingNotes
              ? null
              : () => _showPasteTranscriptDialog(context, c),
          icon: const Icon(Icons.paste_rounded),
          label: const Text('Summarize Pasted Notes'),
        ),
      ],
    );
  }

  Future<void> _showPasteTranscriptDialog(
    BuildContext context,
    MeetingCoordinator c,
  ) async {
    final controller = TextEditingController();
    final submitted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Generate 3 Files from Transcript'),
        content: SizedBox(
          width: 480,
          child: TextField(
            controller: controller,
            maxLines: 10,
            decoration: const InputDecoration(
              hintText: 'Paste meeting transcript or raw notes here...',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Generate 3 Files'),
          ),
        ],
      ),
    );
    if (submitted == true && controller.text.trim().isNotEmpty) {
      final rec = await c.createFromTranscriptText(controller.text);
      if (context.mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => MeetingDetailScreen(record: rec, coordinator: c),
          ),
        );
      }
    }
  }

  Widget _buildTranscriptPanel(
    BuildContext context,
    List<TranscriptSegment> segments,
    ListenerStatus status,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.subtitles_outlined, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Live Meeting Transcript',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 260,
              child: segments.isEmpty
                  ? Center(
                      child: Text(
                        status == ListenerStatus.listening
                            ? 'Listening... speech segments will appear here automatically.'
                            : 'Start listening to capture live meeting notes.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    )
                  : ListView.separated(
                      controller: _scrollController,
                      itemCount: segments.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (ctx, i) {
                        final seg = segments[i];
                        final isRemote = seg.source == 'system';
                        return Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isRemote
                                ? cs.primaryContainer.withValues(alpha: 0.45)
                                : cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    seg.speakerLabel,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: isRemote ? cs.primary : cs.secondary,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    DateFormat('HH:mm:ss').format(seg.timestamp),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(seg.text),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
