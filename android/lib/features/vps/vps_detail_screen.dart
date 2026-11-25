import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import '../../data/providers.dart';
import '../../data/services/ssh_service.dart';
import 'terminal_tab.dart';
import 'file_manager_tab.dart';
import 'vnc_desktop_tab.dart';

enum ConnPhase { connecting, success, failed }

// ─────────────────── VPS Detail Screen (connection gate) ───────────────────
class VpsDetailScreen extends ConsumerStatefulWidget {
  const VpsDetailScreen({super.key, required this.profile, this.initialIndex = 0});
  final ServerProfile profile;
  final int initialIndex;

  @override
  ConsumerState<VpsDetailScreen> createState() => _VpsDetailScreenState();
}

class _VpsDetailScreenState extends ConsumerState<VpsDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  ConnPhase _phase = ConnPhase.connecting;
  String _statusMsg = 'Connecting to server...';

  @override
  void initState() {
    super.initState();
    // The VNC Desktop tab needs a local listening socket for the SSH tunnel —
    // impossible in the browser, so the web build ships 3 tabs instead of 4.
    _tabController = TabController(
      length: kIsWeb ? 3 : 4,
      vsync: this,
      initialIndex: widget.initialIndex.clamp(0, kIsWeb ? 2 : 3),
    );
    _doConnect();
  }

  void _showSetupWizard() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ProvisioningSheet(
        profile: widget.profile,
        onComplete: () {
          Navigator.pop(ctx);
          if (!kIsWeb) _tabController.animateTo(2); // Switch to Desktop tab
        },
      ),
    );
  }

  Future<void> _doConnect() async {
    setState(() {
      _phase = ConnPhase.connecting;
      _statusMsg = 'Connecting to ${widget.profile.host}:${widget.profile.port}…';
    });
    try {
      // Gate on AUTHENTICATION ONLY, not on a stats exec: the stats tab
      // fetches its own data with error tolerance once we're in. Previously
      // a slow/hanging stats command on an otherwise reachable server kept
      // this screen stuck on "Connecting…" (or failed it outright) and the
      // terminal — the whole point of the app — never opened.
      await ref.read(sshServiceProvider).testConnection(widget.profile);
      if (!mounted) return;
      setState(() {
        _phase = ConnPhase.success;
        _statusMsg = 'Connected';
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      setState(() {
        _phase = ConnPhase.failed;
        _statusMsg = msg;
      });
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgOf(context),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.profile.name,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: AppColors.textPrimaryOf(context),
                )),
            Text(
              '${widget.profile.username}@${widget.profile.host}:${widget.profile.port}',
              style: TextStyle(
                fontSize: 11,
                color: AppColors.textSecondaryOf(context),
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
        actions: [
          if (_phase == ConnPhase.failed)
            IconButton(
              icon: const Icon(LucideIcons.refreshCw, size: 18),
              tooltip: 'Retry',
              onPressed: () {
                HapticFeedback.lightImpact();
                _doConnect();
              },
            ),
        ],
      ),
      body: _phase == ConnPhase.success
          ? _buildTabView()
          : _buildConnectingView(),
    );
  }

  Widget _buildConnectingView() {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_phase == ConnPhase.connecting) ...[
                const SizedBox(
                  width: 56,
                  height: 56,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  _statusMsg,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: AppColors.danger.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.danger.withValues(alpha: 0.35), width: 1.5),
                  ),
                  child: const Icon(LucideIcons.alertOctagon, size: 48, color: AppColors.danger),
                ),
                const SizedBox(height: 24),
                const Text(
                  'Connection Failed',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  _statusMsg,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 28),
                FilledButton.icon(
                  onPressed: _doConnect,
                  icon: const Icon(LucideIcons.refreshCw, size: 16),
                  label: const Text('Try Reconnecting'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTabView() {
    return Column(
      children: [
        // Grounded, ultra-clean segmented control with ambient shadow depth
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Container(
            height: 46,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surfaceOf(context),
              borderRadius: BorderRadius.circular(14),
              boxShadow: AppColors.shadowOf(context, elevation: 1.2),
            ),
            child: TabBar(
              controller: _tabController,
              dividerColor: Colors.transparent,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.35),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              labelColor: Colors.white,
              unselectedLabelColor: AppColors.textSecondaryOf(context),
              labelStyle: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
                fontFamily: 'PlusJakartaSans',
              ),
              unselectedLabelStyle: const TextStyle(
                fontWeight: FontWeight.w500,
                fontSize: 12.5,
                fontFamily: 'PlusJakartaSans',
              ),
              tabs: [
                const Tab(icon: Icon(LucideIcons.gauge, size: 15), text: 'Stats'),
                const Tab(icon: Icon(LucideIcons.terminal, size: 15), text: 'Terminal'),
                if (!kIsWeb)
                  const Tab(icon: Icon(LucideIcons.monitor, size: 15), text: 'Desktop'),
                const Tab(icon: Icon(LucideIcons.folder, size: 15), text: 'Files'),
              ],
            ),
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            physics: const NeverScrollableScrollPhysics(), // Don't fight with VNC / terminal swipes
            children: [
              _ServerStatsTab(profile: widget.profile, onOpenWizard: _showSetupWizard),
              LiveTerminal(profile: widget.profile),
              if (!kIsWeb)
                VncDesktopTab(profile: widget.profile, onOpenSetupWizard: _showSetupWizard),
              FileManagerTab(profile: widget.profile),
            ],
          ),
        ),
      ],
    );
  }
}

// ──────────────────────── Stats Tab ────────────────────────
class _ServerStatsTab extends ConsumerStatefulWidget {
  const _ServerStatsTab({required this.profile, required this.onOpenWizard});
  final ServerProfile profile;
  final VoidCallback onOpenWizard;

  @override
  ConsumerState<_ServerStatsTab> createState() => _ServerStatsTabState();
}

class _ServerStatsTabState extends ConsumerState<_ServerStatsTab> {
  ServerStats? _stats;
  WorkspaceStatus? _wsStatus;
  List<Pm2Process> _pm2Processes = [];
  List<SystemdService> _systemdServices = [];

  bool _loading = false;
  bool _loadingPm2 = false;
  bool _loadingSystemd = false;
  String? _actionInProgress;
  String? _error;

  String _selectedSection = 'overview'; // 'overview', 'pm2', 'systemd', 'controls'
  String _serviceSearch = '';
  String _serviceFilter = 'core'; // 'core', 'all', 'running', 'failed'
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _refreshAll();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final sFuture = ref.read(sshServiceProvider).fetchStats(widget.profile);
      final wsFuture = ref.read(sshServiceProvider).checkWorkspaceStatus(widget.profile);
      final pm2Future = ref.read(sshServiceProvider).fetchPm2Processes(widget.profile);
      final sysFuture = ref.read(sshServiceProvider).fetchSystemdServices(widget.profile);

      final results = await Future.wait([
        sFuture.then((v) => v as dynamic).catchError((e) => null),
        wsFuture.then((v) => v as dynamic).catchError((e) => null),
        pm2Future.then((v) => v as dynamic).catchError((e) => <Pm2Process>[]),
        sysFuture.then((v) => v as dynamic).catchError((e) => <SystemdService>[]),
      ]);

      if (mounted) {
        setState(() {
          if (results[0] != null) _stats = results[0] as ServerStats;
          if (results[1] != null) _wsStatus = results[1] as WorkspaceStatus;
          if (results[2] != null) _pm2Processes = results[2] as List<Pm2Process>;
          if (results[3] != null) _systemdServices = results[3] as List<SystemdService>;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  Future<void> _refreshPm2() async {
    if (_loadingPm2) return;
    setState(() => _loadingPm2 = true);
    try {
      final list = await ref.read(sshServiceProvider).fetchPm2Processes(widget.profile);
      if (mounted) {
        setState(() {
          _pm2Processes = list;
          _loadingPm2 = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingPm2 = false);
    }
  }

  Future<void> _refreshSystemd() async {
    if (_loadingSystemd) return;
    setState(() => _loadingSystemd = true);
    try {
      final list = await ref.read(sshServiceProvider).fetchSystemdServices(widget.profile);
      if (mounted) {
        setState(() {
          _systemdServices = list;
          _loadingSystemd = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingSystemd = false);
    }
  }

  // ── PM2 Actions ──
  Future<void> _triggerPm2Action(String action, dynamic target, String name) async {
    setState(() => _actionInProgress = '$action $name…');
    try {
      final res = await ref.read(sshServiceProvider).pm2Action(widget.profile, action, '$target');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.ok ? '✓ PM2: $name ${action}ed' : 'PM2 $action failed: ${res.stderr}'),
            backgroundColor: res.ok ? AppColors.success : AppColors.danger,
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      await _refreshPm2();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _actionInProgress = null);
    }
  }

  void _showPm2Logs(Pm2Process proc) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _TerminalLogsSheet(
        title: 'PM2 Logs: ${proc.name} (#${proc.pmId})',
        fetcher: () => ref.read(sshServiceProvider).fetchPm2Logs(widget.profile, '${proc.pmId}', lines: 60),
      ),
    );
  }

  // ── Systemd Actions ──
  Future<void> _triggerSystemdAction(SystemdService s, String action) async {
    setState(() => _actionInProgress = '$action ${s.cleanName}…');
    try {
      final res = await ref.read(sshServiceProvider).systemdAction(widget.profile, action, s.unit);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.ok ? '✓ ${s.cleanName} ${action}ed' : 'Action failed: ${res.stderr}'),
            backgroundColor: res.ok ? AppColors.success : AppColors.danger,
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      await _refreshSystemd();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _actionInProgress = null);
    }
  }

  void _showSystemdStatus(SystemdService s) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _TerminalLogsSheet(
        title: 'Systemd: ${s.cleanName}',
        fetcher: () => ref.read(sshServiceProvider).fetchSystemdStatus(widget.profile, s.unit),
      ),
    );
  }

  // ── Quick Controls Actions ──
  Future<void> _executeQuickAction(String title, Future<SshResult> Function() action) async {
    setState(() => _actionInProgress = '$title…');
    try {
      final res = await action();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.ok ? '✓ $title succeeded' : '$title failed: ${res.stderr}'),
            backgroundColor: res.ok ? AppColors.success : AppColors.danger,
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      await _refreshAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Action error: $e'), backgroundColor: AppColors.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _actionInProgress = null);
    }
  }

  void _confirmReboot() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceOf(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(LucideIcons.alertTriangle, color: AppColors.danger, size: 22),
            SizedBox(width: 10),
            Text('Reboot Server?'),
          ],
        ),
        content: Text(
          'Are you sure you want to reboot "${widget.profile.name}" (${widget.profile.host})? All active connections will disconnect.',
          style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () {
              Navigator.pop(ctx);
              _executeQuickAction('Reboot Server', () => ref.read(sshServiceProvider).rebootServer(widget.profile));
            },
            child: const Text('Reboot Now'),
          ),
        ],
      ),
    );
  }

  Color _getColorForPercent(double p) {
    if (p > 85) return AppColors.danger;
    if (p > 65) return AppColors.warning;
    return AppColors.success;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _stats == null) {
      return const Center(child: CircularProgressIndicator(color: AppColors.primary));
    }

    if (_error != null && _stats == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.alertTriangle, size: 40, color: AppColors.warning),
              const SizedBox(height: 14),
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _refreshAll,
                icon: const Icon(LucideIcons.refreshCw, size: 16),
                label: const Text('Retry Connection'),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        // Top Action In Progress Banner
        if (_actionInProgress != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: AppColors.primary.withValues(alpha: 0.15),
            child: Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
                ),
                const SizedBox(width: 10),
                Text(
                  _actionInProgress!,
                  style: const TextStyle(color: AppColors.primary, fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),

        // Section Selector Bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: _buildSectionSelector(),
        ),

        // Content Area
        Expanded(
          child: RefreshIndicator(
            color: AppColors.primary,
            onRefresh: _refreshAll,
            child: _buildActiveSection(),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionSelector() {
    final onlinePm2Count = _pm2Processes.where((p) => p.isOnline).length;
    final runningSysCount = _systemdServices.where((s) => s.isRunning).length;

    final items = [
      {'id': 'overview', 'label': 'Overview', 'icon': LucideIcons.gauge, 'badge': null},
      {
        'id': 'pm2',
        'label': 'PM2 Apps',
        'icon': LucideIcons.zap,
        'badge': _pm2Processes.isNotEmpty ? '$onlinePm2Count/${_pm2Processes.length}' : null,
      },
      {
        'id': 'systemd',
        'label': 'Services',
        'icon': LucideIcons.server,
        'badge': _systemdServices.isNotEmpty ? '$runningSysCount' : null,
      },
      {'id': 'controls', 'label': 'Quick Controls', 'icon': LucideIcons.sliders, 'badge': null},
    ];

    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = items[index];
          final id = item['id'] as String;
          final isSelected = _selectedSection == id;
          final badge = item['badge'] as String?;

          return Material(
            color: isSelected ? AppColors.primary : AppColors.cardOf(context),
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _selectedSection = id);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isSelected ? AppColors.primary : AppColors.borderOf(context),
                    width: isSelected ? 1.2 : 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      item['icon'] as IconData,
                      size: 14,
                      color: isSelected ? Colors.white : AppColors.textSecondaryOf(context),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      item['label'] as String,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                        color: isSelected ? Colors.white : AppColors.textPrimaryOf(context),
                      ),
                    ),
                    if (badge != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: isSelected ? Colors.white.withValues(alpha: 0.25) : AppColors.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          badge,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: isSelected ? Colors.white : AppColors.primary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildActiveSection() {
    switch (_selectedSection) {
      case 'pm2':
        return _buildPm2Section();
      case 'systemd':
        return _buildSystemdSection();
      case 'controls':
        return _buildQuickControlsSection();
      case 'overview':
      default:
        return _buildOverviewSection();
    }
  }

  // ════════════════════════ OVERVIEW SECTION ════════════════════════
  Widget _buildOverviewSection() {
    final stats = _stats;
    final ws = _wsStatus;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        // ── 1. Host Info Bar ──
        if (stats != null) ...[
          _buildHostBanner(stats),
          const SizedBox(height: 12),
        ],

        // ── 2. System Load Average Card ──
        if (stats != null) ...[
          _buildSystemLoadCard(stats),
          const SizedBox(height: 12),
        ],

        // ── 3. Resource Gauges ──
        if (stats != null) ...[
          Row(
            children: [
              Expanded(
                child: _GaugeCard(
                  title: 'CPU Usage',
                  percentage: stats.cpuPercent,
                  color: _getColorForPercent(stats.cpuPercent),
                  subtitle: '${stats.cpuCores} Cores Active',
                  icon: LucideIcons.cpu,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _GaugeCard(
                  title: 'Memory Usage',
                  percentage: stats.memPercent,
                  color: _getColorForPercent(stats.memPercent),
                  subtitle: '${stats.memUsedMb} / ${stats.memTotalMb} MB',
                  extraSubtitle: stats.swapTotalMb > 0 ? 'Swap: ${stats.swapUsedMb} MB' : null,
                  icon: LucideIcons.memoryStick,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _GaugeCard(
                  title: 'Disk Storage',
                  percentage: stats.diskUsedPercent,
                  color: _getColorForPercent(stats.diskUsedPercent),
                  subtitle: '${stats.diskUsed} / ${stats.diskTotal}',
                  icon: LucideIcons.hardDrive,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _GaugeCard(
                  title: 'Active Tasks',
                  percentage: stats.processCount > 0 ? ((stats.processCount / 500) * 100).clamp(0, 100) : 15,
                  color: const Color(0xFF6366F1),
                  subtitle: '${stats.processCount} Running Tasks',
                  extraSubtitle: 'Uptime: ${stats.uptime}',
                  icon: LucideIcons.layers,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],

        // ── 4. Quick Server Actions Strip ──
        _buildQuickActionsDeck(),
        const SizedBox(height: 16),

        // ── 5. PM2 Apps Summary Strip ──
        if (_pm2Processes.isNotEmpty) ...[
          _buildPm2SummaryCard(),
          const SizedBox(height: 16),
        ],

        // ── 6. Core Services Summary Strip ──
        if (_systemdServices.isNotEmpty) ...[
          _buildCoreServicesSummaryCard(),
          const SizedBox(height: 16),
        ],

        // ── 7. Workspace Setup Banner ──
        if (ws != null) ...[
          _buildWorkspaceStatusCard(ws),
        ],
      ],
    );
  }

  Widget _buildHostBanner(ServerStats stats) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderOf(context), width: 0.8),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(LucideIcons.terminal, size: 16, color: AppColors.primary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  stats.osName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimaryOf(context),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  stats.kernel.isNotEmpty ? stats.kernel : 'Uptime: ${stats.uptime}',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textMutedOf(context),
                    fontFamily: 'monospace',
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.circle, size: 6, color: Color(0xFF10B981)),
                const SizedBox(width: 4),
                Text(
                  '${stats.cpuCores} Cores',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF10B981),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSystemLoadCard(ServerStats stats) {
    Color statusColor;
    switch (stats.loadStatus) {
      case 'Critical':
        statusColor = AppColors.danger;
        break;
      case 'High':
        statusColor = Colors.orange;
        break;
      case 'Moderate':
        statusColor = Colors.amber;
        break;
      case 'Normal':
      default:
        statusColor = const Color(0xFF10B981);
        break;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderOf(context), width: 0.8),
        boxShadow: AppColors.shadowOf(context, elevation: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.activity, size: 16, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Text(
                    'Load Average',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimaryOf(context),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      stats.loadStatus,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: statusColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '• ${stats.loadTrend}',
                    style: TextStyle(fontSize: 11, color: AppColors.textSecondaryOf(context)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _buildLoadColumn('1 min', stats.load1, stats.cpuCores),
              _buildLoadColumn('5 min', stats.load5, stats.cpuCores),
              _buildLoadColumn('15 min', stats.load15, stats.cpuCores),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLoadColumn(String label, double val, int cores) {
    final ratio = cores > 0 ? (val / cores) : (val / 1.0);
    final color = ratio > 1.2 ? AppColors.danger : ratio > 0.8 ? Colors.amber : const Color(0xFF10B981);

    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? Colors.white.withValues(alpha: 0.04)
              : Colors.black.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 11, color: AppColors.textSecondaryOf(context), fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 4),
            Text(
              val.toStringAsFixed(2),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: color, fontFamily: 'monospace'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickActionsDeck() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Quick System Actions',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimaryOf(context),
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _selectedSection = 'controls'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
              child: const Text('View All', style: TextStyle(fontSize: 12, color: AppColors.primary)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _QuickActionTile(
                icon: LucideIcons.trash2,
                title: 'Drop RAM Cache',
                color: const Color(0xFF0EA5E9),
                onTap: () => _executeQuickAction('Drop RAM Cache', () => ref.read(sshServiceProvider).dropCaches(widget.profile)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _QuickActionTile(
                icon: LucideIcons.globe,
                title: 'Reload Nginx',
                color: const Color(0xFF10B981),
                onTap: () => _executeQuickAction('Reload Nginx', () => ref.read(sshServiceProvider).nginxTestAndReload(widget.profile)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _QuickActionTile(
                icon: LucideIcons.rotateCw,
                title: 'Restart PM2 All',
                color: const Color(0xFFF59E0B),
                onTap: () => _executeQuickAction('Restart All PM2', () => ref.read(sshServiceProvider).restartAllPm2(widget.profile)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _QuickActionTile(
                icon: LucideIcons.power,
                title: 'Reboot Server',
                color: AppColors.danger,
                onTap: _confirmReboot,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPm2SummaryCard() {
    final online = _pm2Processes.where((p) => p.isOnline).length;
    final stopped = _pm2Processes.where((p) => p.isStopped).length;
    final errored = _pm2Processes.where((p) => p.isErrored).length;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderOf(context), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.zap, size: 16, color: Color(0xFFF59E0B)),
                  const SizedBox(width: 8),
                  Text(
                    'PM2 Ecosystem (${_pm2Processes.length} Apps)',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimaryOf(context),
                    ),
                  ),
                ],
              ),
              InkWell(
                onTap: () => setState(() => _selectedSection = 'pm2'),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Manage', style: TextStyle(fontSize: 12, color: AppColors.primary, fontWeight: FontWeight.w600)),
                    Icon(LucideIcons.chevronRight, size: 14, color: AppColors.primary),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _buildMiniCounter('Online', online, const Color(0xFF10B981)),
              const SizedBox(width: 8),
              _buildMiniCounter('Stopped', stopped, const Color(0xFF94A3B8)),
              const SizedBox(width: 8),
              _buildMiniCounter('Errored', errored, AppColors.danger),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCoreServicesSummaryCard() {
    final coreServices = _systemdServices.where((s) => s.isCoreService).take(4).toList();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderOf(context), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.server, size: 16, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Text(
                    'Core Systemd Services',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimaryOf(context),
                    ),
                  ),
                ],
              ),
              InkWell(
                onTap: () => setState(() => _selectedSection = 'systemd'),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('All Services', style: TextStyle(fontSize: 12, color: AppColors.primary, fontWeight: FontWeight.w600)),
                    Icon(LucideIcons.chevronRight, size: 14, color: AppColors.primary),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: coreServices.map((s) {
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: s.isRunning
                      ? const Color(0xFF10B981).withValues(alpha: 0.12)
                      : s.isFailed
                          ? AppColors.danger.withValues(alpha: 0.12)
                          : const Color(0xFF94A3B8).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.circle,
                      size: 6,
                      color: s.isRunning ? const Color(0xFF10B981) : s.isFailed ? AppColors.danger : const Color(0xFF94A3B8),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      s.cleanName,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimaryOf(context),
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniCounter(String label, int count, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.circle, size: 6, color: color),
            const SizedBox(width: 6),
            Text(
              '$label: ',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondaryOf(context)),
            ),
            Text(
              '$count',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color),
            ),
          ],
        ),
      ),
    );
  }

  // ════════════════════════ PM2 SECTION ════════════════════════
  Widget _buildPm2Section() {
    if (_pm2Processes.isEmpty && !_loadingPm2) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.zapOff, size: 44, color: AppColors.textMuted),
              const SizedBox(height: 14),
              Text(
                'No PM2 Processes Detected',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimaryOf(context)),
              ),
              const SizedBox(height: 6),
              Text(
                'PM2 is either not running or no microservices are currently registered.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: AppColors.textSecondaryOf(context)),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _refreshPm2,
                icon: const Icon(LucideIcons.refreshCw, size: 16),
                label: const Text('Refresh PM2'),
              ),
            ],
          ),
        ),
      );
    }

    final online = _pm2Processes.where((p) => p.isOnline).length;
    final errored = _pm2Processes.where((p) => p.isErrored).length;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        // Controls Header
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.cardOf(context),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.borderOf(context), width: 0.8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_pm2Processes.length} Apps Active',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.textPrimaryOf(context)),
                  ),
                  Text(
                    '$online online • $errored errored',
                    style: TextStyle(fontSize: 11, color: AppColors.textSecondaryOf(context)),
                  ),
                ],
              ),
              Row(
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                    onPressed: () => _triggerPm2Action('restart', 'all', 'All Apps'),
                    icon: const Icon(LucideIcons.rotateCw, size: 13),
                    label: const Text('Restart All', style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _refreshPm2,
                    icon: const Icon(LucideIcons.refreshCw, size: 16, color: AppColors.primary),
                    tooltip: 'Refresh PM2 List',
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Process Cards
        ..._pm2Processes.map((proc) => _buildPm2ProcessCard(proc)),
      ],
    );
  }

  Widget _buildPm2ProcessCard(Pm2Process proc) {
    Color statusColor;
    if (proc.isOnline) {
      statusColor = const Color(0xFF10B981);
    } else if (proc.isErrored) {
      statusColor = AppColors.danger;
    } else {
      statusColor = const Color(0xFF94A3B8);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderOf(context), width: 0.8),
        boxShadow: AppColors.shadowOf(context, elevation: 0.6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Row 1: Name, ID, Status Badge
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '#${proc.pmId}',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, fontFamily: 'monospace'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  proc.name,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimaryOf(context),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 6, color: statusColor),
                    const SizedBox(width: 5),
                    Text(
                      proc.status.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Row 2: Metrics (CPU, Memory, Uptime, Restarts)
          Row(
            children: [
              _buildMetricChip(LucideIcons.cpu, '${proc.cpu.toStringAsFixed(1)}%'),
              const SizedBox(width: 8),
              _buildMetricChip(LucideIcons.memoryStick, '${proc.memoryMb} MB'),
              const SizedBox(width: 8),
              _buildMetricChip(LucideIcons.clock, proc.formattedUptime),
              if (proc.restarts > 0) ...[
                const SizedBox(width: 8),
                _buildMetricChip(LucideIcons.rotateCcw, '${proc.restarts}↺', color: Colors.orange),
              ],
            ],
          ),
          const SizedBox(height: 10),

          // Row 3: Action Buttons (Restart, Stop/Start, Logs)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              // Logs Button
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                ),
                onPressed: () => _showPm2Logs(proc),
                icon: const Icon(LucideIcons.fileText, size: 13),
                label: const Text('Logs', style: TextStyle(fontSize: 11.5)),
              ),
              const SizedBox(width: 6),

              // Stop or Start
              if (proc.isOnline)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: Colors.orange,
                    side: const BorderSide(color: Colors.orange, width: 0.8),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  onPressed: () => _triggerPm2Action('stop', proc.pmId, proc.name),
                  icon: const Icon(LucideIcons.square, size: 12),
                  label: const Text('Stop', style: TextStyle(fontSize: 11.5)),
                )
              else
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  onPressed: () => _triggerPm2Action('start', proc.pmId, proc.name),
                  icon: const Icon(LucideIcons.play, size: 12),
                  label: const Text('Start', style: TextStyle(fontSize: 11.5)),
                ),
              const SizedBox(width: 6),

              // Restart
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                ),
                onPressed: () => _triggerPm2Action('restart', proc.pmId, proc.name),
                icon: const Icon(LucideIcons.rotateCw, size: 12),
                label: const Text('Restart', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetricChip(IconData icon, String label, {Color? color}) {
    final effectiveColor = color ?? AppColors.textSecondaryOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.black.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: effectiveColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: effectiveColor,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }

  // ════════════════════════ SYSTEMD SECTION ════════════════════════
  Widget _buildSystemdSection() {
    // Filter and search
    final query = _serviceSearch.trim().toLowerCase();
    final filtered = _systemdServices.where((s) {
      if (query.isNotEmpty) {
        final matchesName = s.cleanName.toLowerCase().contains(query);
        final matchesDesc = s.description.toLowerCase().contains(query);
        if (!matchesName && !matchesDesc) return false;
      }

      switch (_serviceFilter) {
        case 'core':
          return s.isCoreService;
        case 'running':
          return s.isRunning;
        case 'failed':
          return s.isFailed;
        case 'all':
        default:
          return true;
      }
    }).toList();

    return Column(
      children: [
        // Search & Filter Header
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              // Search Field
              Container(
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.cardOf(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderOf(context), width: 0.8),
                ),
                child: TextField(
                  controller: _searchController,
                  onChanged: (val) => setState(() => _serviceSearch = val),
                  style: TextStyle(fontSize: 13, color: AppColors.textPrimaryOf(context)),
                  decoration: InputDecoration(
                    hintText: 'Search service (e.g. nginx, docker, redis)…',
                    hintStyle: TextStyle(fontSize: 12.5, color: AppColors.textMutedOf(context)),
                    prefixIcon: const Icon(LucideIcons.search, size: 16, color: AppColors.textMuted),
                    suffixIcon: _serviceSearch.isNotEmpty
                        ? IconButton(
                            icon: const Icon(LucideIcons.x, size: 14),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _serviceSearch = '');
                            },
                          )
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(height: 8),

              // Filter Chips
              Row(
                children: [
                  _buildServiceFilterChip('core', 'Core Stack'),
                  const SizedBox(width: 6),
                  _buildServiceFilterChip('running', 'Running'),
                  const SizedBox(width: 6),
                  _buildServiceFilterChip('failed', 'Failed'),
                  const SizedBox(width: 6),
                  _buildServiceFilterChip('all', 'All (${_systemdServices.length})'),
                  const Spacer(),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    onPressed: _refreshSystemd,
                    icon: const Icon(LucideIcons.refreshCw, size: 15, color: AppColors.primary),
                    tooltip: 'Refresh Services',
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Services List
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No services matching your filter',
                      style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 13),
                    ),
                  ),
                )
              : ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) => _buildSystemdCard(filtered[index]),
                ),
        ),
      ],
    );
  }

  Widget _buildServiceFilterChip(String filterId, String label) {
    final active = _serviceFilter == filterId;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => setState(() => _serviceFilter = filterId),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? AppColors.primary : AppColors.cardOf(context),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? AppColors.primary : AppColors.borderOf(context),
            width: active ? 1.0 : 0.6,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.bold : FontWeight.w500,
            color: active ? Colors.white : AppColors.textPrimaryOf(context),
          ),
        ),
      ),
    );
  }

  Widget _buildSystemdCard(SystemdService s) {
    Color stateColor;
    if (s.isRunning) {
      stateColor = const Color(0xFF10B981);
    } else if (s.isFailed) {
      stateColor = AppColors.danger;
    } else {
      stateColor = const Color(0xFF94A3B8);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderOf(context), width: 0.8),
      ),
      child: Row(
        children: [
          // Status indicator dot
          Icon(Icons.circle, size: 8, color: stateColor),
          const SizedBox(width: 10),

          // Name and description
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      s.cleanName,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimaryOf(context),
                        fontFamily: 'monospace',
                      ),
                    ),
                    if (s.isCoreService) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'CORE',
                          style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: AppColors.primary),
                        ),
                      ),
                    ],
                  ],
                ),
                if (s.description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    s.description,
                    style: TextStyle(fontSize: 11, color: AppColors.textSecondaryOf(context)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),

          // Actions: Restart, Status, Start/Stop
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(LucideIcons.fileText, size: 14),
            tooltip: 'Status & Journal',
            onPressed: () => _showSystemdStatus(s),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(LucideIcons.rotateCw, size: 14, color: AppColors.primary),
            tooltip: 'Restart Service',
            onPressed: () => _triggerSystemdAction(s, 'restart'),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(
              s.isRunning ? LucideIcons.square : LucideIcons.play,
              size: 14,
              color: s.isRunning ? Colors.orange : const Color(0xFF10B981),
            ),
            tooltip: s.isRunning ? 'Stop Service' : 'Start Service',
            onPressed: () => _triggerSystemdAction(s, s.isRunning ? 'stop' : 'start'),
          ),
        ],
      ),
    );
  }

  // ════════════════════════ QUICK CONTROLS SECTION ════════════════════════
  Widget _buildQuickControlsSection() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Text(
          'Sysadmin Quick Operations',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimaryOf(context),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Execute routine server maintenance, memory flushes, and process management with 1-click.',
          style: TextStyle(fontSize: 12, color: AppColors.textSecondaryOf(context)),
        ),
        const SizedBox(height: 14),

        _buildControlRow(
          icon: LucideIcons.trash2,
          iconColor: const Color(0xFF0EA5E9),
          title: 'Drop RAM Cache',
          description: 'Flushes inactive pagecache, dentries and inodes from system memory without affecting running processes.',
          buttonLabel: 'Drop Caches',
          onTap: () => _executeQuickAction('Drop RAM Cache', () => ref.read(sshServiceProvider).dropCaches(widget.profile)),
        ),
        _buildControlRow(
          icon: LucideIcons.globe,
          iconColor: const Color(0xFF10B981),
          title: 'Nginx Config Test & Reload',
          description: 'Validates Nginx syntax with "nginx -t" and performs zero-downtime graceful config reload.',
          buttonLabel: 'Reload Nginx',
          onTap: () => _executeQuickAction('Reload Nginx', () => ref.read(sshServiceProvider).nginxTestAndReload(widget.profile)),
        ),
        _buildControlRow(
          icon: LucideIcons.hardDrive,
          iconColor: const Color(0xFF8B5CF6),
          title: 'Vacuum Disk & Apt Cache',
          description: 'Shrinks systemd journal logs to max 100MB and clears apt package cache to recover disk space.',
          buttonLabel: 'Clean Disk',
          onTap: () => _executeQuickAction('Clean Disk & Logs', () => ref.read(sshServiceProvider).cleanAptAndLogs(widget.profile)),
        ),
        _buildControlRow(
          icon: LucideIcons.rotateCw,
          iconColor: const Color(0xFFF59E0B),
          title: 'Restart All PM2 Apps',
          description: 'Restarts all running microservices and web apps registered in PM2 process manager.',
          buttonLabel: 'Restart All PM2',
          onTap: () => _executeQuickAction('Restart All PM2', () => ref.read(sshServiceProvider).restartAllPm2(widget.profile)),
        ),
        _buildControlRow(
          icon: LucideIcons.power,
          iconColor: AppColors.danger,
          title: 'Reboot Remote Server',
          description: 'Safely issues a reboot signal to the VPS operating system with double-confirmation prompt.',
          buttonLabel: 'Reboot VPS',
          isDestructive: true,
          onTap: _confirmReboot,
        ),
      ],
    );
  }

  Widget _buildControlRow({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String description,
    required String buttonLabel,
    required VoidCallback onTap,
    bool isDestructive = false,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderOf(context), width: 0.8),
        boxShadow: AppColors.shadowOf(context, elevation: 0.6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 16, color: iconColor),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimaryOf(context),
                  ),
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: isDestructive ? AppColors.danger : AppColors.primary,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                ),
                onPressed: onTap,
                child: Text(buttonLabel, style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: TextStyle(fontSize: 12, color: AppColors.textSecondaryOf(context), height: 1.35),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkspaceStatusCard(WorkspaceStatus ws) {
    final fullySetup = ws.isFullyConfigured;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: fullySetup
            ? const Color(0xFF10B981).withValues(alpha: 0.1)
            : AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppColors.shadowOf(context, elevation: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                fullySetup ? LucideIcons.checkCircle2 : LucideIcons.sparkles,
                color: fullySetup ? const Color(0xFF10B981) : AppColors.primary,
                size: 20,
              ),
              const SizedBox(width: 10),
              Text(
                fullySetup ? 'Workspace Fully Active' : 'Setup Cloud Desktop & TMUX',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: AppColors.textPrimaryOf(context),
                ),
              ),
              const Spacer(),
              if (!fullySetup)
                FilledButton.tonal(
                  onPressed: widget.onOpenWizard,
                  child: const Text('Setup Now', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            fullySetup
                ? 'Persistent TMUX shells and encrypted VNC are ready. Your terminal sessions stay alive in the background.'
                : '1-click automated setup deploys an isolated X11 desktop and tmux persistence without touching existing configs.',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondaryOf(context), height: 1.4),
          ),
        ],
      ),
    );
  }
}

// ──────────────────── Quick Action Tile ────────────────────
class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    required this.icon,
    required this.title,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.cardOf(context),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          HapticFeedback.mediumImpact();
          onTap();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.borderOf(context), width: 0.8),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 14, color: color),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimaryOf(context),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ──────────────────── Terminal Logs Sheet ────────────────────
class _TerminalLogsSheet extends StatefulWidget {
  const _TerminalLogsSheet({required this.title, required this.fetcher});
  final String title;
  final Future<String> Function() fetcher;

  @override
  State<_TerminalLogsSheet> createState() => _TerminalLogsSheetState();
}

class _TerminalLogsSheetState extends State<_TerminalLogsSheet> {
  String _output = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    final out = await widget.fetcher();
    if (mounted) {
      setState(() {
        _output = out;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF090D16),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(color: const Color(0xFF1E293B), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              const Icon(LucideIcons.fileText, size: 16, color: AppColors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    fontFamily: 'monospace',
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(LucideIcons.copy, size: 16, color: Color(0xFF94A3B8)),
                tooltip: 'Copy Logs',
                onPressed: () {
                  if (_output.isNotEmpty) {
                    Clipboard.setData(ClipboardData(text: _output));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('✓ Logs copied to clipboard'), duration: Duration(seconds: 1)),
                    );
                  }
                },
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(LucideIcons.refreshCw, size: 16, color: Color(0xFF94A3B8)),
                tooltip: 'Refresh',
                onPressed: _fetch,
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(LucideIcons.x, size: 18, color: Color(0xFF94A3B8)),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: Color(0xFF1E293B)),
          const SizedBox(height: 10),

          // Output View
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                : SingleChildScrollView(
                    child: SelectableText(
                      _output.isEmpty ? 'No logs or output returned.' : _output,
                      style: const TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontSize: 11.5,
                        color: Color(0xFFF1F5F9),
                        height: 1.4,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _GaugeCard extends StatelessWidget {
  const _GaugeCard({
    required this.title,
    required this.percentage,
    required this.color,
    required this.subtitle,
    this.extraSubtitle,
    required this.icon,
  });

  final String title;
  final double percentage;
  final Color color;
  final String subtitle;
  final String? extraSubtitle;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderOf(context), width: 0.8),
        boxShadow: AppColors.shadowOf(context, elevation: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(icon, size: 18, color: color),
              Text(
                '${percentage.toInt()}%',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: color),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (percentage / 100).clamp(0.0, 1.0),
              backgroundColor: Theme.of(context).brightness == Brightness.dark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.06),
              valueColor: AlwaysStoppedAnimation<Color>(color),
              minHeight: 5,
            ),
          ),
          const SizedBox(height: 10),
          Text(title, style: TextStyle(fontSize: 12, color: AppColors.textSecondaryOf(context), fontWeight: FontWeight.w600)),
          Text(subtitle, style: TextStyle(fontSize: 11, color: AppColors.textMutedOf(context))),
          if (extraSubtitle != null) ...[
            const SizedBox(height: 1),
            Text(extraSubtitle!, style: TextStyle(fontSize: 10.5, color: AppColors.textMutedOf(context))),
          ],
        ],
      ),
    );
  }
}

// ──────────────────── Automated Provisioning Wizard Sheet ────────────────────
class _ProvisioningSheet extends ConsumerStatefulWidget {
  const _ProvisioningSheet({required this.profile, required this.onComplete});
  final ServerProfile profile;
  final VoidCallback onComplete;

  @override
  ConsumerState<_ProvisioningSheet> createState() => _ProvisioningSheetState();
}

class _ProvisioningSheetState extends ConsumerState<_ProvisioningSheet> {
  final List<String> _logs = [];
  bool _running = false;
  bool _success = false;
  String? _error;
  String _currentStep = 'Preparing setup environment…';
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _startSetup();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _startSetup() async {
    setState(() {
      _running = true;
      _success = false;
      _error = null;
      _logs.clear();
      _currentStep = 'Connecting to server…';
    });

    try {
      final genPassword = 'vnc_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
      // Success is ONLY real when the provisioning script reaches its end
      // and emits the SETUP_FINISHED_SUCCESSFULLY marker (it verifies the
      // package install and that VNC is actually listening first). The
      // stream ending by itself proves nothing — previously ANY outcome,
      // including apt failing for a non-root user, was reported to the user
      // as "Setup successfully completed".
      var sawSuccessMarker = false;
      String? setupFailure;
      await for (final line in ref.read(sshServiceProvider).runProvisioningScript(
            widget.profile,
            vncPassword: genPassword,
          )) {
        if (!mounted) return;
        if (line.contains('SETUP_FINISHED_SUCCESSFULLY')) {
          sawSuccessMarker = true;
        }
        if (line.contains('SETUP_FAILED:')) {
          setupFailure = line.split('SETUP_FAILED:').last.trim();
        }
        setState(() {
          _logs.add(line);
          if (line.startsWith('==> STEP:')) {
            _currentStep = line.replaceFirst('==> STEP:', '').trim();
          } else if (line.startsWith('==> [')) {
            // Older script format: "==> [2/4] Installing…"
            _currentStep = line.replaceFirst('==>', '').trim();
          }
        });
        _scrollToBottom();
      }

      if (mounted) {
        setState(() {
          if (sawSuccessMarker) {
            _success = true;
            _currentStep = 'Setup successfully completed';
          } else {
            _error = setupFailure ??
                'Setup did not finish — the server never confirmed success. Check the log above, fix the cause, then retry.';
            _currentStep = 'Setup failed';
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.78,
      decoration: BoxDecoration(
        color: AppColors.surfaceOf(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(color: AppColors.borderOf(context), width: 1),
      ),
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [AppColors.primary, AppColors.accent]),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(LucideIcons.sparkles, size: 20, color: Colors.white),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Automated Workspace Setup',
                          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          _currentStep,
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_running)
                const LinearProgressIndicator(color: AppColors.primary)
              else if (_success)
                const LinearProgressIndicator(value: 1.0, color: AppColors.success)
              else if (_error != null)
                const LinearProgressIndicator(value: 1.0, color: AppColors.danger),
              const SizedBox(height: 16),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF070B14),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: ListView.builder(
                    controller: _scrollController,
                    itemCount: _logs.length,
                    itemBuilder: (context, index) {
                      final log = _logs[index];
                      final isHighlight = log.startsWith('==>') || log.startsWith('===');
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          log,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            color: isHighlight ? AppColors.accent : AppColors.textSecondary,
                            fontWeight: isHighlight ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_success) ...[
                FilledButton.icon(
                  onPressed: widget.onComplete,
                  icon: const Icon(LucideIcons.monitor, size: 18),
                  label: const Text('Launch Cloud Desktop Now'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.success,
                    minimumSize: const Size(double.infinity, 48),
                  ),
                ),
              ] else if (_error != null) ...[
                FilledButton.icon(
                  onPressed: _startSetup,
                  icon: const Icon(LucideIcons.refreshCw, size: 18),
                  label: const Text('Retry Setup'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    minimumSize: const Size(double.infinity, 48),
                  ),
                ),
              ] else ...[
                OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 44),
                  ),
                  child: const Text('Running in background… Close'),
                ),
              ],
            ],
          ),
        );
  }
}
