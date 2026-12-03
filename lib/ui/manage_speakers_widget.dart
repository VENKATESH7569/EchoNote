import 'package:material_ui/material_ui.dart';

import '../models/meeting_models.dart';

List<String> orderedSpeakerIds(MeetingRecord record) {
  final ids = record.speakers.keys.toList();
  ids.sort((a, b) {
    if (a == uncertainSpeakerId) return 1;
    if (b == uncertainSpeakerId) return -1;
    final na = int.tryParse(a.split('_').last);
    final nb = int.tryParse(b.split('_').last);
    if (na != null && nb != null) return na.compareTo(nb);
    return a.compareTo(b);
  });
  return ids;
}

class ManageSpeakersPanel extends StatefulWidget {
  const ManageSpeakersPanel({
    super.key,
    required this.record,
    required this.onApply,
    this.onSkip,
    this.showSkip = true,
  });

  final MeetingRecord record;
  final Future<void> Function(Map<String, String> renameMap) onApply;
  final VoidCallback? onSkip;
  final bool showSkip;

  @override
  State<ManageSpeakersPanel> createState() => _ManageSpeakersPanelState();
}

class _ManageSpeakersPanelState extends State<ManageSpeakersPanel> {
  final Map<String, TextEditingController> _controllers = {};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _initControllers();
  }

  @override
  void didUpdateWidget(covariant ManageSpeakersPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.record.id != widget.record.id ||
        oldWidget.record.speakers.length != widget.record.speakers.length) {
      _disposeControllers();
      _initControllers();
    }
  }

  void _initControllers() {
    for (final sid in orderedSpeakerIds(widget.record)) {
      final prof = widget.record.speakers[sid];
      _controllers[sid] = TextEditingController(text: prof?.customName ?? '');
    }
  }

  void _disposeControllers() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    _controllers.clear();
  }

  @override
  void dispose() {
    _disposeControllers();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final map = <String, String>{};
      for (final e in _controllers.entries) {
        map[e.key] = e.value.text.trim();
      }
      await widget.onApply(map);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ids = orderedSpeakerIds(widget.record);

    final counts = <String, int>{};
    final samples = <String, String>{};
    for (final s in widget.record.segments) {
      counts[s.speakerId] = (counts[s.speakerId] ?? 0) + 1;
      samples.putIfAbsent(
        s.speakerId,
        () => s.text.length > 68 ? '${s.text.substring(0, 68)}...' : s.text,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Manage Speakers',
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          'Assign real participant names below. Applying changes updates every occurrence across full notes, summary, action items, and exported files.',
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        if (ids.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'No distinct speakers detected for this recording.',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          )
        else
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: ids.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final sid = ids[idx];
                final prof = widget.record.speakers[sid]!;
                final spkColor = Color(prof.colorArgb);
                final cnt = counts[sid] ?? 0;
                final quote = samples[sid] ?? '';
                return Card(
                  margin: EdgeInsets.zero,
                  color: cs.surfaceContainerHighest,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: spkColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: spkColor.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Text(
                                prof.defaultLabel,
                                style: TextStyle(
                                  color: spkColor,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              '$cnt utterance${cnt == 1 ? '' : 's'}',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ],
                        ),
                        if (quote.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            '"$quote"',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                        const SizedBox(height: 8),
                        TextField(
                          controller: _controllers[sid],
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _submit(),
                          decoration: const InputDecoration(
                            labelText: 'Participant Name',
                            hintText: 'Enter name (e.g. Venkatesh)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            FilledButton(
              onPressed: ids.isEmpty || _saving ? null : _submit,
              child: Text(_saving ? 'Applying...' : 'Apply Changes'),
            ),
            if (widget.showSkip && widget.onSkip != null) ...[
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: _saving ? null : widget.onSkip,
                child: const Text('Skip for Now'),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

Future<MeetingRecord?> showManageSpeakersModal(
  BuildContext context, {
  required MeetingRecord record,
  required Future<MeetingRecord> Function(Map<String, String> renameMap) onApply,
}) {
  return showDialog<MeetingRecord>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) {
      return Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540, maxHeight: 580),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: ManageSpeakersPanel(
              record: record,
              showSkip: true,
              onSkip: () => Navigator.of(ctx).pop(null),
              onApply: (renameMap) async {
                final updated = await onApply(renameMap);
                if (ctx.mounted) {
                  Navigator.of(ctx).pop(updated);
                }
              },
            ),
          ),
        ),
      );
    },
  );
}
