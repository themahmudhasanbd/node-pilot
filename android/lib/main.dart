import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'core/theme/app_theme.dart';
import 'data/models/server_profile.dart';
import 'features/servers/servers_screen.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'features/more/more_screen.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  Hive.registerAdapter(ServerProfileAdapter());
  Hive.registerAdapter(AuthTypeAdapter());
  await Hive.openBox<ServerProfile>('servers');
  GoogleFonts.config.allowRuntimeFetching = false;
  runApp(const ProviderScope(child: RemoteVpsApp()));
}

class RemoteVpsApp extends StatelessWidget {
  const RemoteVpsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RemoteVPS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final screens = [
      const ServersScreen(),
      const DashboardScreen(),
      const MoreScreen(),
    ];
    return Scaffold(
      body: IndexedStack(index: _index, children: screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
              icon: Icon(LucideIcons.server), selectedIcon: Icon(LucideIcons.server), label: 'Servers'),
          NavigationDestination(
              icon: Icon(LucideIcons.gauge), selectedIcon: Icon(LucideIcons.gauge), label: 'Overview'),
          NavigationDestination(
              icon: Icon(LucideIcons.settings), selectedIcon: Icon(LucideIcons.settings), label: 'More'),
        ],
      ),
    );
  }
}
