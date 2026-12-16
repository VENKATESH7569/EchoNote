import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'services/app_update.dart';

import 'package:material_ui/material_ui.dart';

import 'models/meeting_models.dart';
import 'services/asr_service.dart';
import 'services/llm_service.dart';
import 'services/meeting_coordinator.dart';
import 'services/meeting_storage_service.dart';
import 'services/model_manager_service.dart';
import 'ui/live_listener_tab.dart';
import 'ui/meetings_library_tab.dart';
import 'ui/models_settings_tab.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.length >= 2 && args[0] == '--summarize') {
    await _runCliSummarize(args[1], args.length >= 3 ? args[2] : '');
    exit(0);
  }
  if (args.length >= 4 && args[0] == '--asr-bench') {
    await _runCliAsrBench(
      wavPath: args[1],
      modelsRootPath: args[2],
      presetName: args[3],
      outReportPath: args.length >= 5 ? args[4] : '',
    );
    exit(0);
  }
  runApp(const EchoNoteApp());
}

class _BenchModelManager extends ModelManagerService {
  _BenchModelManager(this.root);
  final Directory root;

  @override
  Future<Directory> getModelsRoot() async => root;
}

Future<void> _runCliAsrBench({
  required String wavPath,
  required String modelsRootPath,
  required String presetName,
  required String outReportPath,
}) async {
  final root = Directory(modelsRootPath);
  await root.create(recursive: true);
  final mgr = _BenchModelManager(root);
  final preset = AsrModelPreset.values.firstWhere(
    (p) => p.name == presetName,
    orElse: () => AsrModelPreset.parakeetTdtV2,
  );
  if (!await mgr.isPresetReady(preset)) {
    await mgr.downloadPreset(preset, onProgress: (_, _) {});
  }
  final resolved = await mgr.resolveModelPaths(preset);
  if (resolved == null) {
    throw StateError('Failed to resolve model paths for $presetName');
  }
  final asr = AsrService();
  final swLoad = Stopwatch()..start();
  await asr.loadModels(resolved);
  swLoad.stop();

  final swTx = Stopwatch()..start();
  final segments = await asr.transcribeWavFile(wavPath);
  swTx.stop();
  asr.dispose();

  final buf = StringBuffer()
    ..writeln('PRESET=${preset.name}')
    ..writeln('LOAD_MS=${swLoad.elapsedMilliseconds}')
    ..writeln('TX_MS=${swTx.elapsedMilliseconds}')
    ..writeln('SEGMENTS=${segments.length}')
    ..writeln('TRANSCRIPT_START')
    ..writeln(segments.map((s) => s.text).join(' '))
    ..writeln('TRANSCRIPT_END');

  if (outReportPath.isNotEmpty) {
    await File(outReportPath).writeAsString(buf.toString());
  }
  stdout.write(buf.toString());
}

Future<void> _runCliSummarize(String inputPath, String outRoot) async {
  final raw = await File(inputPath).readAsString();
  final now = DateTime.now();
  final segments = raw
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .map((l) => TranscriptSegment(timestamp: now, source: 'file', text: l))
      .toList();

  final llm = LlmService();
  try {
    final analysis = await llm.analyzeMeeting(
      segments,
      EchoNoteSettings(llmBackend: LlmBackendMode.auto),
    );
    final storage = MeetingStorageService();
    final record = await storage.saveFinalMeeting(
      draftFolder: null,
      startedAt: now,
      endedAt: now.add(const Duration(minutes: 15)),
      segments: segments,
      analysis: analysis,
      customRoot: outRoot,
    );
    stderr.writeln('CLI_SUMMARIZE_OK: ${record.folderPath} | ${record.engineUsed}');
  } finally {
    await llm.dispose();
  }
}

class EchoNoteApp extends StatefulWidget {
  const EchoNoteApp({super.key});

  @override
  State<EchoNoteApp> createState() => _EchoNoteAppState();
}

class _EchoNoteAppState extends State<EchoNoteApp> {
  final MeetingCoordinator _coordinator = MeetingCoordinator();
  int _selectedIndex = 0;
  Timer? _updateTimer;
  bool _checkingUpdate = false;
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _coordinator.initialize();
    if (kReleaseMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkForUpdates());
    }
  }

  Future<void> _checkForUpdates({bool manual = false}) async {
    if (!mounted || _checkingUpdate) return;
    _checkingUpdate = true;
    _updateTimer?.cancel();
    try {
      await checkForAppUpdate(_navigator, () =>
        ![ListenerStatus.idle, ListenerStatus.standbyAutoDetect].contains(_coordinator.status) ||
        (_coordinator.documentPercent >= 0 && _coordinator.documentPercent < 100), manual: manual);
    } finally {
      _checkingUpdate = false;
      if (mounted && kReleaseMode) {
        _updateTimer = Timer(const Duration(hours: 6), () => _checkForUpdates());
      }
    }
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    _coordinator.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigator,
      title: 'EchoNote',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF4F46E5),
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF6366F1),
        brightness: Brightness.dark,
      ),
      home: AnimatedBuilder(
        animation: _coordinator,
        builder: (context, _) {
          final isWide = MediaQuery.of(context).size.width >= 760;
          final pages = [
            LiveListenerTab(
              coordinator: _coordinator,
              onNavigateToModels: () => setState(() => _selectedIndex = 2),
            ),
            MeetingsLibraryTab(coordinator: _coordinator),
            ModelsSettingsTab(coordinator: _coordinator, onCheckUpdate: () => _checkForUpdates(manual: true)),
          ];

          return Scaffold(
            appBar: AppBar(
              title: const Row(
                children: [
                  Icon(Icons.graphic_eq_rounded),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'EchoNote v1.0.3',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              actions: [
                if (_coordinator.status == ListenerStatus.listening ||
                    _coordinator.status == ListenerStatus.paused ||
                    _coordinator.status == ListenerStatus.standbyAutoDetect)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: _coordinator.togglePause,
                      icon: Icon(
                        _coordinator.status == ListenerStatus.paused
                            ? Icons.play_arrow_rounded
                            : Icons.pause_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _coordinator.status == ListenerStatus.paused
                            ? 'Resume'
                            : 'Pause',
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      _coordinator.isAsrLoaded
                          ? Icons.offline_bolt
                          : Icons.cloud_off,
                      size: 15,
                    ),
                    label: Text(
                      _coordinator.isAsrLoaded
                          ? (isWide ? 'Offline AI Ready' : 'Ready')
                          : (isWide ? 'Setup Model' : 'Setup'),
                    ),
                  ),
                ),
              ],
            ),
            body: isWide
                ? Row(
                    children: [
                      NavigationRail(
                        selectedIndex: _selectedIndex,
                        onDestinationSelected: (i) =>
                            setState(() => _selectedIndex = i),
                        labelType: NavigationRailLabelType.all,
                        destinations: const [
                          NavigationRailDestination(
                            icon: Icon(Icons.mic_none_rounded),
                            selectedIcon: Icon(Icons.mic_rounded),
                            label: Text('Listener'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.folder_copy_outlined),
                            selectedIcon: Icon(Icons.folder_copy_rounded),
                            label: Text('Meetings'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.tune_outlined),
                            selectedIcon: Icon(Icons.tune_rounded),
                            label: Text('AI & Models'),
                          ),
                        ],
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(child: pages[_selectedIndex]),
                    ],
                  )
                : pages[_selectedIndex],
            bottomNavigationBar: isWide
                ? null
                : NavigationBar(
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: (i) =>
                        setState(() => _selectedIndex = i),
                    destinations: const [
                      NavigationDestination(
                        icon: Icon(Icons.mic_none_rounded),
                        selectedIcon: Icon(Icons.mic_rounded),
                        label: 'Listener',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.folder_copy_outlined),
                        selectedIcon: Icon(Icons.folder_copy_rounded),
                        label: 'Meetings',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.tune_outlined),
                        selectedIcon: Icon(Icons.tune_rounded),
                        label: 'AI & Models',
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }
}
