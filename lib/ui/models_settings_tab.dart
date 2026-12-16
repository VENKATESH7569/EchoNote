import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../models/meeting_models.dart';
import '../services/meeting_coordinator.dart';
import '../services/model_manager_service.dart';

class ModelsSettingsTab extends StatefulWidget {
  const ModelsSettingsTab({super.key, required this.coordinator, this.onCheckUpdate});

  final MeetingCoordinator coordinator;
  final VoidCallback? onCheckUpdate;

  @override
  State<ModelsSettingsTab> createState() => _ModelsSettingsTabState();
}

class _ModelsSettingsTabState extends State<ModelsSettingsTab> {
  late TextEditingController _ollamaUrlCtrl;
  late TextEditingController _nvidiaKeyCtrl;
  late TextEditingController _geminiKeyCtrl;
  late TextEditingController _groqKeyCtrl;

  @override
  void initState() {
    super.initState();
    final s = widget.coordinator.settings;
    _ollamaUrlCtrl = TextEditingController(text: s.ollamaUrl);
    _nvidiaKeyCtrl = TextEditingController(text: s.nvidiaApiKey);
    _geminiKeyCtrl = TextEditingController(text: s.geminiApiKey);
    _groqKeyCtrl = TextEditingController(text: s.groqApiKey);
  }

  @override
  void dispose() {
    _ollamaUrlCtrl.dispose();
    _nvidiaKeyCtrl.dispose();
    _geminiKeyCtrl.dispose();
    _groqKeyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.coordinator;
    final s = c.settings;
    final selectedSpec = ModelManagerService.presets[s.asrPreset]!;
    final isPresetDownloaded = c.presetReadyMap[s.asrPreset] ?? false;
    final selectedLlmSpec = ModelManagerService.llmPresets[s.localLlmPreset]!;
    final isLlmDownloaded = c.llmPresetReadyMap[s.localLlmPreset] ?? false;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.onCheckUpdate != null && (Platform.isAndroid || Platform.isMacOS || Platform.isIOS))
          ListTile(
            title: const Text('App updates'),
            trailing: TextButton(onPressed: widget.onCheckUpdate, child: const Text('Check for updates')),
          ),
        Text(
          '1. Free On-Device Speech-to-Text (Deep Learning)',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Silero detects speech, Parakeet transcribes it, and speaker embeddings group segments by voice.',
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    isPresetDownloaded
                        ? Icons.check_circle_rounded
                        : Icons.auto_awesome_rounded,
                    color: isPresetDownloaded
                        ? Colors.green
                        : Theme.of(context).colorScheme.primary,
                  ),
                  title: Row(
                    children: [
                      Expanded(child: Text(selectedSpec.displayName)),
                      Chip(
                        label: Text(
                          isPresetDownloaded
                              ? 'Installed'
                              : selectedSpec.approxSizeLabel,
                          style: const TextStyle(fontSize: 11),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  subtitle: Text(selectedSpec.subtitle),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Automatic Speaker Diarization (Person 1, Person 2, ...)'),
                  subtitle: const Text(
                    'Identifies distinct speakers by voice using NVIDIA NeMo TitaNet-Large (97 MB) on-device',
                  ),
                  value: s.enableSpeakerDiarization,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(enableSpeakerDiarization: v)),
                ),
                const SizedBox(height: 10),
                if (c.isDownloadingModel) ...[
                  LinearProgressIndicator(value: c.modelDownloadProgress),
                  const SizedBox(height: 8),
                ],
                if (c.modelStatusMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      c.modelStatusMessage,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed:
                          c.isDownloadingModel ? null : c.downloadSelectedModel,
                      icon: Icon(
                        isPresetDownloaded ? Icons.refresh : Icons.download_rounded,
                      ),
                      label: Text(
                        isPresetDownloaded
                            ? 'Re-download ${selectedSpec.displayName}'
                            : 'Download Free Speech Model (${selectedSpec.approxSizeLabel})',
                      ),
                    ),
                    if (isPresetDownloaded && !c.isDownloadingModel)
                      OutlinedButton.icon(
                        onPressed: c.uninstallSelectedAsrModel,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Remove Model'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '2. Free On-Device AI Summarizer LLM (Writes in Own Words)',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<LocalLlmPreset>(
                  initialValue: s.localLlmPreset,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Offline lesson model'),
                  items: ModelManagerService.llmPresets.entries.map((entry) =>
                    DropdownMenuItem(value: entry.key,
                      child: Text(entry.value.displayName, overflow: TextOverflow.ellipsis))
                  ).toList(),
                  onChanged: (preset) {
                    if (preset != null) c.updateSettings(s.copyWith(localLlmPreset: preset));
                  },
                ),
                if (c.meetings.isNotEmpty)
                  Text('Most recent meeting engine: ${c.meetings.first.engineUsed}'),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    isLlmDownloaded
                        ? Icons.check_circle_rounded
                        : Icons.memory_rounded,
                    color: isLlmDownloaded
                        ? Colors.green
                        : Theme.of(context).colorScheme.primary,
                  ),
                  title: Row(
                    children: [
                      Expanded(child: Text(selectedLlmSpec.displayName)),
                      Chip(
                        label: Text(
                          isLlmDownloaded
                              ? 'Installed'
                              : selectedLlmSpec.approxSizeLabel,
                          style: const TextStyle(fontSize: 11),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  subtitle: Text(selectedLlmSpec.subtitle),
                ),
                const SizedBox(height: 10),
                if (c.isDownloadingLlm) ...[
                  LinearProgressIndicator(value: c.llmDownloadProgress),
                  const SizedBox(height: 8),
                ],
                if (c.llmStatusMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      c.llmStatusMessage,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed:
                          c.isDownloadingLlm ? null : c.downloadSelectedLlmModel,
                      icon: Icon(
                        isLlmDownloaded ? Icons.refresh : Icons.download_rounded,
                      ),
                      label: Text(
                        isLlmDownloaded
                            ? 'Re-download ${selectedLlmSpec.displayName}'
                            : 'Download Free Summarizer LLM (${selectedLlmSpec.approxSizeLabel})',
                      ),
                    ),
                    if (isLlmDownloaded && !c.isDownloadingLlm)
                      OutlinedButton.icon(
                        onPressed: c.uninstallSelectedLlmModel,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Remove LLM'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '3. AI Summarization Backend Priority',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<LlmBackendMode>(
                  isExpanded: true,
                  initialValue: s.llmBackend,
                  decoration: const InputDecoration(
                    labelText: 'AI Summarizer Mode',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: LlmBackendMode.auto,
                      child: Text(
                        'Auto (Ollama -> On-Device Nemotron 3 Nano -> Nemotron 3 Ultra NIM -> Free API -> Offline ML)',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                    DropdownMenuItem(
                      value: LlmBackendMode.onDeviceLlm,
                      child: Text(
                        'On-Device Neural LLM (Nemotron 3 Nano 4B GGUF)',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                    DropdownMenuItem(
                      value: LlmBackendMode.nvidiaNim,
                      child: Text(
                        'NVIDIA NIM Cloud API (Nemotron 3 Ultra 550B)',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                    DropdownMenuItem(
                      value: LlmBackendMode.ollama,
                      child: Text(
                        'Ollama (100% Free Local LLM)',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                    DropdownMenuItem(
                      value: LlmBackendMode.offlineMlOnly,
                      child: Text(
                        'Offline ML/NLP Only (No LLM Download Needed)',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                    DropdownMenuItem(
                      value: LlmBackendMode.geminiFree,
                      child: Text(
                        'Google Gemini (Free API Key)',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                    DropdownMenuItem(
                      value: LlmBackendMode.groqFree,
                      child: Text(
                        'Groq Llama 3.3 (Free API Key)',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      c.updateSettings(s.copyWith(llmBackend: v));
                    }
                  },
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _ollamaUrlCtrl,
                  decoration: InputDecoration(
                    labelText: 'Ollama URL (Desktop localhost or LAN IP)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: 'Detect Ollama models',
                      icon: const Icon(Icons.sync),
                      onPressed: () async {
                        await c.updateSettings(
                          s.copyWith(ollamaUrl: _ollamaUrlCtrl.text.trim()),
                        );
                        await c.refreshOllamaModels();
                      },
                    ),
                  ),
                  onSubmitted: (v) async {
                    await c.updateSettings(s.copyWith(ollamaUrl: v.trim()));
                    await c.refreshOllamaModels();
                  },
                ),
                const SizedBox(height: 10),
                if (c.ollamaModels.isNotEmpty)
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: c.ollamaModels.contains(s.ollamaModel)
                        ? s.ollamaModel
                        : c.ollamaModels.first,
                    decoration: const InputDecoration(
                      labelText: 'Detected Ollama Model',
                      border: OutlineInputBorder(),
                    ),
                    items: c.ollamaModels
                        .map(
                          (m) => DropdownMenuItem(
                            value: m,
                            child: Text(
                              m,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        c.updateSettings(s.copyWith(ollamaModel: v));
                      }
                    },
                  )
                else
                  Text(
                    'Ollama not running on ${_ollamaUrlCtrl.text} — EchoNote automatically uses its built-in Offline ML/NLP summarizer (or your optional free API key below).',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 14),
                TextField(
                  controller: _nvidiaKeyCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Optional Free NVIDIA NIM API Key (Nemotron 3 Ultra Cloud)',
                    hintText: 'build.nvidia.com free key (optional)',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(nvidiaApiKey: v.trim())),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _geminiKeyCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Optional Free Gemini API Key',
                    hintText: 'aistudio.google.com free key (optional)',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(geminiApiKey: v.trim())),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _groqKeyCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Optional Free Groq API Key',
                    hintText: 'console.groq.com free key (optional)',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(groqApiKey: v.trim())),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Boost Voice-to-Text with Groq Whisper Large-v3-Turbo'),
                  subtitle: const Text(
                    'Uses your free Groq key (up to 8 hrs/day free, auto-falls back offline if unreachable)',
                  ),
                  value: s.useGroqSttBoost,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(useGroqSttBoost: v)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '4. Learning document generator',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Configure how explanation.pdf explains topics, depth of explanations, visual diagrams, and optional study appendices.',
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<DocxStylePreset>(
                  isExpanded: true,
                  initialValue: s.docStyle,
                  decoration: const InputDecoration(
                    labelText: 'Document Style Preset',
                    border: OutlineInputBorder(),
                  ),
                  items: DocxStylePreset.values
                      .map(
                        (p) => DropdownMenuItem(
                          value: p,
                          child: Text(
                            p.label,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      c.updateSettings(s.copyWith(docStyle: v));
                    }
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<ExplanationDepth>(
                  isExpanded: true,
                  initialValue: s.explanationDepth,
                  decoration: const InputDecoration(
                    labelText: 'Learning level',
                    border: OutlineInputBorder(),
                  ),
                  items: ExplanationDepth.values
                      .map(
                        (d) => DropdownMenuItem(
                          value: d,
                          child: Text(
                            d.label,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      c.updateSettings(s.copyWith(explanationDepth: v));
                    }
                  },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: s.docDetail,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Explanation depth', border: OutlineInputBorder()),
                  items: [for (final d in ['Concise','Standard','Comprehensive'])
                    DropdownMenuItem(value: d, child: Text(d))],
                  onChanged: (v) => c.updateSettings(s.copyWith(docDetail: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Detailed explanations'),
                  value: s.docIncludeConcepts,
                  onChanged: (v) => c.updateSettings(s.copyWith(docIncludeConcepts: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Before and after tables'),
                  value: s.docIncludeTables,
                  onChanged: (v) => c.updateSettings(s.copyWith(docIncludeTables: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mistakes and fixes'),
                  value: s.docIncludeMistakes,
                  onChanged: (v) => c.updateSettings(s.copyWith(docIncludeMistakes: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Web images with diagrams'),
                  value: s.docIncludeScreenshots,
                  onChanged: (v) => c.updateSettings(s.copyWith(docIncludeScreenshots: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Complete guide checks'),
                  value: s.docValidateContent,
                  onChanged: (v) => c.updateSettings(s.copyWith(docValidateContent: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Also save editable DOCX'),
                  value: s.docExportDocx,
                  onChanged: (v) => c.updateSettings(s.copyWith(docExportDocx: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include Visual Diagrams'),
                  value: s.docIncludeDiagrams,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(docIncludeDiagrams: v)),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: TextFormField(
                    initialValue: s.publicImageTerms,
                    decoration: const InputDecoration(labelText: 'Public topics to search on Wikimedia Commons', hintText: 'Comma-separated topics'),
                    onChanged: (v) => c.updateSettings(c.settings.copyWith(publicImageTerms: v)),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include Worked Examples'),
                  value: s.docIncludeExamples,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(docIncludeExamples: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include Code Examples (when relevant)'),
                  value: s.docIncludeCode,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(docIncludeCode: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include Practice Exercises'),
                  value: s.docIncludeExercises,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(docIncludeExercises: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include Glossary'),
                  value: s.docIncludeGlossary,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(docIncludeGlossary: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Keep internal source references'),
                  value: s.docIncludeSourceRefs,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(docIncludeSourceRefs: v)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '5. Background & Folder Storage',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Save Audio Backup (meeting_audio.wav)'),
                subtitle: const Text(
                  'Also keep a 16kHz WAV file inside each meeting folder',
                ),
                value: s.saveAudioBackup,
                onChanged: (v) =>
                    c.updateSettings(s.copyWith(saveAudioBackup: v)),
              ),
              if (Platform.isWindows || Platform.isMacOS) ...[
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Hide to System Tray / Menu Bar on Close'),
                  subtitle: const Text(
                    'Closing the window keeps EchoNote listening in the background tray',
                  ),
                  value: s.hideToTrayOnClose,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(hideToTrayOnClose: v)),
                ),
              ],
              const Divider(height: 1),
              ListTile(
                title: const Text('Meetings Output Root Folder'),
                subtitle: Text(c.meetingsRootPath),
                trailing: OutlinedButton(
                  onPressed: () async {
                    final uri = await FilePicker.pickDirectory();
                    if (uri != null && uri.scheme == 'file') {
                      await c.updateSettings(
                        s.copyWith(customMeetingsRoot: uri.toFilePath()),
                      );
                    }
                  },
                  child: const Text('Change'),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                title: Text('AI Models Storage Folder (${c.modelsStorageLabel} used)'),
                subtitle: Text(
                  c.modelsRootPath.isEmpty
                      ? 'Default app storage (select a custom folder or free space below)'
                      : c.modelsRootPath,
                ),
                trailing: OutlinedButton(
                  onPressed: (c.isDownloadingModel || c.isDownloadingLlm)
                      ? null
                      : () async {
                          final uri = await FilePicker.pickDirectory();
                          if (uri != null && uri.scheme == 'file') {
                            await c.updateSettings(
                              s.copyWith(customModelsRoot: uri.toFilePath()),
                            );
                          } else if (uri != null && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'This OS folder uses a virtual URI. Use "Clear All Models" or choose a lighter model (Moonshine Base 106 MB).',
                                ),
                              ),
                            );
                          }
                        },
                  child: const Text('Change'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: (c.isDownloadingModel || c.isDownloadingLlm)
                          ? null
                          : () async {
                              final msg = await c.clearModelCacheAndStorage(
                                removeAll: false,
                              );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(msg)),
                                );
                              }
                            },
                      icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                      label: const Text('Clear Temp Downloads'),
                    ),
                    OutlinedButton.icon(
                      onPressed: (c.isDownloadingModel || c.isDownloadingLlm)
                          ? null
                          : () async {
                              final msg = await c.clearModelCacheAndStorage(
                                removeAll: true,
                              );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(msg)),
                                );
                              }
                            },
                      icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                      label: const Text('Clear All Models (Free Space)'),
                    ),
                    if (s.customModelsRoot.isNotEmpty)
                      TextButton(
                        onPressed: (c.isDownloadingModel || c.isDownloadingLlm)
                            ? null
                            : () => c.updateSettings(
                                  s.copyWith(customModelsRoot: ''),
                                ),
                        child: const Text('Reset Models Folder'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '6. Security, Privacy & Encrypted Vault',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'API keys are isolated in OS hardware-backed secure storage '
                  '(Android KeyStore AES-256-GCM / Apple Keychain). '
                  'All remote downloads and AI APIs enforce HTTPS-only TLS, '
                  'trusted host allowlists, and archive path-traversal guards.',
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    _nvidiaKeyCtrl.clear();
                    _geminiKeyCtrl.clear();
                    _groqKeyCtrl.clear();
                    await c.wipeSavedApiKeys();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'All saved API keys wiped from encrypted vault.',
                          ),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.lock_reset_outlined),
                  label: const Text('Wipe Saved API Keys'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
