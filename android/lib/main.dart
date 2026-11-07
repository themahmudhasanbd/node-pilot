import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'core/theme/app_theme.dart';
import 'data/models/server_profile.dart';
import 'data/providers.dart';
import 'features/servers/servers_screen.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'features/more/more_screen.dart';
import 'features/security/app_lock_screen.dart';
import 'data/services/notification_service.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  Hive.registerAdapter(ServerProfileAdapter());
  Hive.registerAdapter(AuthTypeAdapter());
  await Hive.openBox<ServerProfile>('servers');
  GoogleFonts.config.allowRuntimeFetching = false;
  await NotificationService.instance.init();
  runApp(const ProviderScope(child: RemoteVpsApp()));
}

class RemoteVpsApp extends StatelessWidget {
  const RemoteVpsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RemoteVPS Pro',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      home: const HomeShell(),
    );
  }
}

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  bool _isLocked = false;
  bool _checkedLock = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkInitialLock();
  }

  Future<void> _checkInitialLock() async {
    final sec = ref.read(securityServiceProvider);
    final isEnabled = await sec.isLockEnabled();
    if (mounted) {
      setState(() {
        _isLocked = isEnabled;
        _checkedLock = true;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(securityServiceProvider).isLockEnabled().then((enabled) {
        if (enabled && mounted && !_isLocked) {
          setState(() => _isLocked = true);
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_checkedLock) {
      return const Scaffold(
        backgroundColor: AppColors.bg,
        body: Center(child: CircularProgressIndicator(color: AppColors.primary)),
      );
    }

    if (_isLocked) {
      return AppLockScreen(
        onUnlocked: () => setState(() => _isLocked = false),
      );
    }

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
              icon: Icon(LucideIcons.settings), selectedIcon: Icon(LucideIcons.settings), label: 'Settings'),
        ],
      ),
    );
  }
}
