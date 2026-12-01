import 'package:material_ui/material_ui.dart';

import 'services/meeting_coordinator.dart';
import 'ui/live_listener_tab.dart';
import 'ui/meetings_library_tab.dart';
import 'ui/models_settings_tab.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const EchoNoteApp());
}

class EchoNoteApp extends StatefulWidget {
  const EchoNoteApp({super.key});

  @override
  State<EchoNoteApp> createState() => _EchoNoteAppState();
}

class _EchoNoteAppState extends State<EchoNoteApp> {
  final MeetingCoordinator _coordinator = MeetingCoordinator();
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _coordinator.initialize();
  }

  @override
  void dispose() {
    _coordinator.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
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
            ModelsSettingsTab(coordinator: _coordinator),
          ];

          return Scaffold(
            appBar: AppBar(
              title: const Row(
                children: [
                  Icon(Icons.graphic_eq_rounded),
                  SizedBox(width: 10),
                  Text('EchoNote'),
                ],
              ),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: Chip(
                    avatar: Icon(
                      _coordinator.isAsrLoaded
                          ? Icons.offline_bolt
                          : Icons.cloud_off,
                      size: 16,
                    ),
                    label: Text(
                      _coordinator.isAsrLoaded
                          ? 'Offline AI Ready'
                          : 'Setup Model',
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
