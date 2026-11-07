import 'dart:ui';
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
    _tabController = TabController(length: 4, vsync: this, initialIndex: widget.initialIndex);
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
          _tabController.animateTo(2); // Switch to Desktop tab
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
      await ref.read(sshServiceProvider).fetchStats(widget.profile);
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
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.profile.name,
                style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
            Text(
              '${widget.profile.username}@${widget.profile.host}:${widget.profile.port}',
              style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary, fontFamily: 'monospace'),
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
        // iOS 26 Segmented frosted pill tab bar
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xB3111C35),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: TabBar(
                  controller: _tabController,
                  dividerColor: Colors.transparent,
                  indicatorSize: TabBarIndicatorSize.tab,
                  indicator: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.primary, Color(0xFF818CF8)],
                    ),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primary.withValues(alpha: 0.35),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  labelColor: Colors.white,
                  unselectedLabelColor: AppColors.textSecondary,
                  labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                  unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 12),
                  tabs: const [
                    Tab(icon: Icon(LucideIcons.gauge, size: 16), text: 'Stats'),
                    Tab(icon: Icon(LucideIcons.terminal, size: 16), text: 'Terminal'),
                    Tab(icon: Icon(LucideIcons.monitor, size: 16), text: 'Desktop'),
                    Tab(icon: Icon(LucideIcons.folder, size: 16), text: 'Files'),
                  ],
                ),
              ),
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
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await ref.read(sshServiceProvider).fetchStats(widget.profile);
      final ws = await ref.read(sshServiceProvider).checkWorkspaceStatus(widget.profile);
      if (mounted) {
        setState(() {
          _stats = s;
          _wsStatus = ws;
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
                onPressed: _refresh,
                icon: const Icon(LucideIcons.refreshCw, size: 16),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final stats = _stats;
    final ws = _wsStatus;

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
        children: [
          // Workspace Banner
          if (ws != null) ...[
            _buildWorkspaceStatusCard(ws),
            const SizedBox(height: 18),
          ],

          if (stats != null) ...[
            // Resource Gauges
            Row(
              children: [
                Expanded(
                  child: _GaugeCard(
                    title: 'CPU Load',
                    percentage: stats.cpuPercent,
                    color: _getColorForPercent(stats.cpuPercent),
                    subtitle: '1m: ${stats.load1.toStringAsFixed(2)}',
                    icon: LucideIcons.cpu,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _GaugeCard(
                    title: 'Memory',
                    percentage: stats.memPercent,
                    color: _getColorForPercent(stats.memPercent),
                    subtitle: '${stats.memUsedMb} / ${stats.memTotalMb} MB',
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
                    title: 'Disk Usage',
                    percentage: stats.diskUsedPercent,
                    color: _getColorForPercent(stats.diskUsedPercent),
                    subtitle: '${stats.diskUsed} / ${stats.diskTotal}',
                    icon: LucideIcons.hardDrive,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xB3111C35),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(LucideIcons.clock, size: 20, color: AppColors.accent),
                            const SizedBox(height: 12),
                            const Text(
                              'Uptime',
                              style: TextStyle(fontSize: 12, color: AppColors.textSecondary, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              stats.uptime,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Color _getColorForPercent(double p) {
    if (p > 85) return AppColors.danger;
    if (p > 65) return AppColors.warning;
    return AppColors.success;
  }

  Widget _buildWorkspaceStatusCard(WorkspaceStatus ws) {
    final fullySetup = ws.isFullyConfigured;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: fullySetup
                ? const Color(0xFF10B981).withValues(alpha: 0.1)
                : AppColors.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: fullySetup
                  ? const Color(0xFF10B981).withValues(alpha: 0.3)
                  : AppColors.primary.withValues(alpha: 0.3),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    fullySetup ? LucideIcons.checkCircle2 : LucideIcons.sparkles,
                    color: fullySetup ? const Color(0xFF34D399) : AppColors.accent,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    fullySetup ? 'Workspace Fully Active' : 'Setup Cloud Desktop & TMUX',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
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
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.4),
              ),
            ],
          ),
        ),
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
    required this.icon,
  });

  final String title;
  final double percentage;
  final Color color;
  final String subtitle;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xB3111C35),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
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
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                  minHeight: 5,
                ),
              ),
              const SizedBox(height: 10),
              Text(title, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary, fontWeight: FontWeight.w600)),
              Text(subtitle, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
            ],
          ),
        ),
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
      await for (final line in ref.read(sshServiceProvider).runProvisioningScript(
            widget.profile,
            vncPassword: genPassword,
          )) {
        if (!mounted) return;
        setState(() {
          _logs.add(line);
          if (line.startsWith('==> STEP:')) {
            _currentStep = line.replaceFirst('==> STEP:', '').trim();
          }
        });
        _scrollToBottom();
      }

      if (mounted) {
        setState(() {
          _success = true;
          _currentStep = 'Setup successfully completed';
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
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          height: MediaQuery.of(context).size.height * 0.78,
          decoration: BoxDecoration(
            color: const Color(0xF20B1222),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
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
        ),
      ),
    );
  }
}
