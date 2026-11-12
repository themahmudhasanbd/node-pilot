import 'package:flutter/services.dart';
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
  GoogleFonts.config.allowRuntimeFetching = true;
  await NotificationService.instance.init();
  runApp(const ProviderScope(child: RemoteVpsApp()));
}

class RemoteVpsApp extends ConsumerWidget {
  const RemoteVpsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      title: 'Node Pailot',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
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
  DateTime? _pausedAt;
  bool _sessionAuthenticated = false;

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
        _sessionAuthenticated = !isEnabled;
        _checkedLock = true;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _pausedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final pausedAt = _pausedAt;
      _pausedAt = null;

      if (pausedAt != null && _sessionAuthenticated) {
        final backgroundDuration = DateTime.now().difference(pausedAt);
        if (backgroundDuration.inSeconds >= 60) {
          ref.read(securityServiceProvider).isLockEnabled().then((enabled) {
            if (enabled && mounted && !_isLocked) {
              setState(() {
                _isLocked = true;
                _sessionAuthenticated = false;
              });
            }
          });
        }
      }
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
      return Scaffold(
        backgroundColor: AppColors.bgOf(context),
        body: const Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }

    if (_isLocked) {
      return Scaffold(
        backgroundColor: AppColors.bgOf(context),
        body: AppLockScreen(onUnlocked: () {
          setState(() {
            _isLocked = false;
            _sessionAuthenticated = true;
          });
        }),
      );
    }

    final screens = [
      const ServersScreen(),
      const DashboardScreen(),
      const MoreScreen(),
    ];

    final surface = AppColors.surfaceOf(context);
    final border = AppColors.borderOf(context);

    return Scaffold(
      backgroundColor: AppColors.bgOf(context),
      body: IndexedStack(index: _index, children: screens),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: surface,
          border: Border(
            top: BorderSide(color: border, width: 1),
          ),
        ),
        child: SafeArea(
          child: SizedBox(
            height: 56,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildNavItem(0, LucideIcons.server, 'Fleet'),
                _buildNavItem(1, LucideIcons.wrench, 'Tools'),
                _buildNavItem(2, LucideIcons.settings, 'Settings'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(int index, IconData icon, String label) {
    final isSelected = _index == index;
    final primary = Theme.of(context).colorScheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Expanded(
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          setState(() => _index = index);
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(
                color: isSelected
                    ? primary.withValues(alpha: isDark ? 0.2 : 0.12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                size: 20,
                color: isSelected
                    ? primary
                    : AppColors.textMutedOf(context),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? primary
                    : AppColors.textMutedOf(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
