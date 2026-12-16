import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../models/meeting_models.dart';
import '../services/meeting_coordinator.dart';
import '../services/model_manager_service.dart';
import 'doc_options_dialog.dart';
import 'manage_speakers_widget.dart';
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
    final selectedAsrSpec = ModelManagerService.presets[c.settings.asrPreset]!;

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
                          'One-Time Setup: Download Top Free Speech Model',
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
                        : 'Selected: ${selectedAsrSpec.displayName} (${selectedAsrSpec.approxSizeLabel}). Download once for accurate offline transcription.',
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
                        label: Text(
                          'Download Free Speech Model (${selectedAsrSpec.approxSizeLabel})',
                        ),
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
        Text('Generate', style: Theme.of(context).textTheme.titleSmall),
        Wrap(spacing: 8, children: [
          for (final entry in const {'full': 'Full notes', 'explanation': 'Explanation', 'summary': 'Summary', 'tasks': 'Things to do'}.entries)
            FilterChip(label: Text(entry.value), selected: c.settings.outputs.contains(entry.key),
              onSelected: (value) {
                final next = c.settings.outputs.toSet();
                if (value) { next.add(entry.key); } else { next.remove(entry.key); }
                if (next.isNotEmpty) c.updateSettings(c.settings.copyWith(outputs: next.toList()));
              }),
        ]),
        if (c.backgroundMessage.isNotEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c.backgroundMessage),
            if (c.documentPercent >= 0 && c.documentPercent < 100) ...[
              Text('About ${100 - c.documentPercent}% remaining'),
              LinearProgressIndicator(value: c.documentPercent / 100),
              TextButton(onPressed: c.cancelDocumentGeneration, child: const Text("Cancel document generation")),
            ],
          ])),
        if (c.retryLabel case final label?)
          OutlinedButton(onPressed: c.retryFailed, child: Text(label)),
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
        title = 'Generating Visual Guide & DOCX...';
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
                        status == ListenerStatus.processingNotes
                            ? (c.statusBanner.isNotEmpty
                                ? c.statusBanner
                                : 'Analyzing concepts, building diagrams, and writing explanation.pdf...')
                            : status == ListenerStatus.paused
                                ? 'Paused at $hh:$mm:$ss  •  Tap Resume to continue this meeting'
                                : status == ListenerStatus.listening
                                    ? 'Elapsed: $hh:$mm:$ss  •  ${c.liveSegments.length} utterances'
                                    : 'Captures meeting audio in background and writes notes + explanation.pdf',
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
            const SizedBox(height: 14),
            Text(
              'Note-Taking Mode',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 6),
            SegmentedButton<AppMode>(
              segments: const [
                ButtonSegment<AppMode>(
                  value: AppMode.meeting,
                  icon: Icon(Icons.groups_outlined, size: 18),
                  label: Text(
                    'Meeting (Speakers)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ButtonSegment<AppMode>(
                  value: AppMode.video,
                  icon: Icon(Icons.ondemand_video_outlined, size: 18),
                  label: Text(
                    'Video Note-Taker',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              selected: {c.settings.noteMode},
              onSelectionChanged:
                  isActive || status == ListenerStatus.processingNotes
                      ? null
                      : (selection) {
                          if (selection.isNotEmpty) {
                            c.setNoteMode(selection.first);
                          }
                        },
            ),
            const SizedBox(height: 14),
            Text(
              'Audio Source',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 6),
            SegmentedButton<AudioCaptureMode>(
              segments: [
                ButtonSegment<AudioCaptureMode>(
                  value: AudioCaptureMode.systemOnly,
                  enabled: !Platform.isIOS,
                  icon: const Icon(Icons.volume_up_outlined, size: 18),
                  label: const Text(
                    'System Only',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const ButtonSegment<AudioCaptureMode>(
                  value: AudioCaptureMode.systemAndMic,
                  icon: Icon(Icons.record_voice_over_outlined, size: 18),
                  label: Text(
                    'System + Mic',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const ButtonSegment<AudioCaptureMode>(
                  value: AudioCaptureMode.micOnly,
                  icon: Icon(Icons.mic_none_outlined, size: 18),
                  label: Text(
                    'Mic Only',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              selected: {c.settings.audioCaptureMode},
              onSelectionChanged: isActive || status == ListenerStatus.processingNotes
                  ? null
                  : (selection) {
                      if (selection.isNotEmpty) {
                        c.setAudioCaptureMode(selection.first);
                      }
                    },
            ),
            const SizedBox(height: 6),
            Text(
              _audioModeHint(c.settings.audioCaptureMode),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: c.settings.audioCaptureMode == AudioCaptureMode.systemOnly
                        ? Colors.teal.shade700
                        : cs.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 16),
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
                        await _handleCompletedRecord(context, c, rec);
                      }
                    },
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('Stop & Save'),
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
                      (Platform.isWindows || Platform.isMacOS)
                          ? Icons.minimize_rounded
                          : Icons.notifications_active_outlined,
                    ),
                    label: Text(
                      (Platform.isWindows || Platform.isMacOS)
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

  static String _audioModeHint(AudioCaptureMode mode) {
    switch (mode) {
      case AudioCaptureMode.systemOnly:
        return 'System audio only: microphone is OFF so your voice & room noise will NOT be recorded.';
      case AudioCaptureMode.systemAndMic:
        return 'System + Mic: records both meeting/system audio and your microphone voice.';
      case AudioCaptureMode.micOnly:
        return 'Mic only: records only your microphone (system playback audio is ignored).';
    }
  }

  Widget _buildSourceToggles(
    BuildContext context,
    MeetingCoordinator c,
    bool isActive,
  ) {
    final s = c.settings;
    final current = s.audioCaptureMode;
    final cs = Theme.of(context).colorScheme;

    Widget buildModeTile({
      required AudioCaptureMode mode,
      required IconData icon,
      required String title,
      required String subtitle,
      bool allowed = true,
    }) {
      final selected = current == mode;
      return ListTile(
        enabled: !isActive && allowed,
        selected: selected,
        leading: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_off,
          color: selected ? cs.primary : cs.onSurfaceVariant,
        ),
        trailing: Icon(icon, color: selected ? cs.primary : cs.onSurfaceVariant),
        title: Text(
          title,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
        subtitle: Text(subtitle),
        onTap: (!isActive && allowed) ? () => c.setAudioCaptureMode(mode) : null,
      );
    }

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Text(
              'Recording Source Options',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
          ),
          buildModeTile(
            mode: AudioCaptureMode.systemOnly,
            icon: Icons.speaker_group_outlined,
            allowed: !Platform.isIOS,
            title: 'Listen Only System Audio (No Mic / Room Noise)',
            subtitle: Platform.isWindows
                ? 'Records only Zoom, Teams, Meet & browser audio. Your mic & background noise are completely off.'
                : Platform.isMacOS
                    ? 'Records only Zoom, Teams, Meet & browser audio via ScreenCaptureKit. Your mic & background noise are completely off.'
                    : Platform.isIOS
                        ? 'iOS restricts other apps\' system playback capture; use Microphone Only or Video/Audio Import.'
                        : 'Android 10+: records only app playback audio. Your phone mic & background noise are completely off.',
          ),
          const Divider(height: 1),
          buildModeTile(
            mode: AudioCaptureMode.systemAndMic,
            icon: Icons.record_voice_over_outlined,
            title: 'Listen System Audio + User Microphone',
            subtitle:
                'Records both computer/meeting audio and your microphone voice together.',
          ),
          const Divider(height: 1),
          buildModeTile(
            mode: AudioCaptureMode.micOnly,
            icon: Icons.mic_outlined,
            title: 'Listen Only User Microphone',
            subtitle: 'Records only your microphone voice (for in-person meetings).',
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
                      await _handleCompletedRecord(context, c, rec, openDetail: true);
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
              : () async {
                  final picked = await FilePicker.pickFile(type: FileType.any);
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
                      docOptions: chosen,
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
          icon: const Icon(Icons.description_outlined),
          label: const Text('Upload Notes (.md) -> Explain'),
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
        title: const Text('Generate notes from transcript'),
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
            child: const Text('Generate selected outputs'),
          ),
        ],
      ),
    );
    if (submitted == true && controller.text.trim().isNotEmpty) {
      final rec = await c.createFromTranscriptText(controller.text);
      if (context.mounted && c.status == ListenerStatus.idle) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => MeetingDetailScreen(record: rec, coordinator: c),
          ),
        );
      }
    }
  }

  Future<void> _handleCompletedRecord(
    BuildContext context,
    MeetingCoordinator c,
    MeetingRecord rec, {
    bool openDetail = false,
  }) async {
    if (c.status != ListenerStatus.idle) return;
    var finalRec = rec;
    final pending = c.consumePendingSpeakerReview();
    if (pending != null &&
        pending.id == rec.id &&
        pending.speakers.isNotEmpty &&
        context.mounted) {
      final renamed = await showManageSpeakersModal(
        context,
        record: pending,
        onApply: (renameMap) => c.applySpeakerUpdates(pending, renameMap),
      );
      if (renamed != null) finalRec = renamed;
    }
    if (!context.mounted) return;
    if (openDetail) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => MeetingDetailScreen(record: finalRec, coordinator: c),
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Saved selected outputs in ${finalRec.folderName}'),
        action: SnackBarAction(
          label: 'Open',
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => MeetingDetailScreen(
                  record: finalRec,
                  coordinator: c,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildTranscriptPanel(
    BuildContext context,
    List<TranscriptSegment> segments,
    ListenerStatus status,
  ) {
    final c = widget.coordinator;
    final isVideo = c.settings.noteMode == AppMode.video;
    final profiles = c.liveSpeakerProfiles;
    final realSpkCount =
        profiles.keys.where((k) => k != uncertainSpeakerId).length;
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
                Expanded(
                  child: Text(
                    isVideo
                        ? 'Live Video Notes (Speaker-Free)'
                        : 'Live Transcript (Auto-Diarized)',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                Text(
                  isVideo
                      ? 'Video Mode'
                      : '$realSpkCount speaker${realSpkCount == 1 ? '' : 's'}',
                  style: Theme.of(context)
                      .textTheme
                      .labelMedium
                      ?.copyWith(color: cs.onSurfaceVariant),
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
                            : 'Start listening to capture live notes.',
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
                        final prof = profiles[seg.speakerId];
                        final spkColor = prof != null
                            ? Color(prof.colorArgb)
                            : Color(speakerColorForIndex(1));
                        final showLabel =
                            !isVideo && seg.speakerLabel.isNotEmpty;
                        return Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (showLabel)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: spkColor.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: spkColor.withValues(alpha: 0.45),
                                        ),
                                      ),
                                      child: Text(
                                        prof?.displayName ?? seg.speakerLabel,
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                          color: spkColor,
                                        ),
                                      ),
                                    ),
                                  const Spacer(),
                                  Text(
                                    seg.clockLabel,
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
