import 'dart:math';
import 'package:flutter/material.dart';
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
      // Strip Exception( wrapper for cleaner display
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
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            Text(
              '${widget.profile.username}@${widget.profile.host}:${widget.profile.port}',
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ],
        ),
        actions: [
          if (_phase == ConnPhase.failed)
            IconButton(
              icon: const Icon(LucideIcons.refreshCw, size: 20),
              tooltip: 'Retry',
              onPressed: _doConnect,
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
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.danger.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.danger.withValues(alpha: 0.3), width: 1.5),
                  ),
                  child: const Icon(LucideIcons.serverCrash, size: 36, color: AppColors.danger),
                ),
                const SizedBox(height: 24),
                const Text(
                  'Connection Failed',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    _statusMsg,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                      height: 1.6,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                FilledButton.icon(
                  onPressed: _doConnect,
                  icon: const Icon(LucideIcons.refreshCw, size: 18),
                  label: const Text('Retry Connection'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 52),
                  ),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('← Go back'),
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
        Container(
          color: AppColors.surface,
          child: TabBar(
            controller: _tabController,
            indicatorColor: AppColors.primary,
            indicatorSize: TabBarIndicatorSize.tab,
            labelColor: AppColors.textPrimary,
            unselectedLabelColor: AppColors.textSecondary,
            tabs: const [
              Tab(icon: Icon(LucideIcons.layoutDashboard, size: 18), text: 'Dashboard'),
              Tab(icon: Icon(LucideIcons.terminal, size: 18), text: 'Terminal'),
              Tab(icon: Icon(LucideIcons.monitor, size: 18), text: 'Desktop'),
              Tab(icon: Icon(LucideIcons.folderOpen, size: 18), text: 'Files'),
            ],
          ),
        ),
        Expanded(
          child: _KeepAliveTabBarView(
            controller: _tabController,
            children: [
              _VpsDashboard(
                profile: widget.profile,
                onOpenSetupWizard: _showSetupWizard,
              ),
              LiveTerminal(profile: widget.profile),
              VncDesktopTab(
                profile: widget.profile,
                onOpenSetupWizard: _showSetupWizard,
              ),
              FileManagerTab(profile: widget.profile),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────── Dashboard Tab ───────────────────────────
class _VpsDashboard extends ConsumerStatefulWidget {
  const _VpsDashboard({
    required this.profile,
    required this.onOpenSetupWizard,
  });
  final ServerProfile profile;
  final VoidCallback onOpenSetupWizard;

  @override
  ConsumerState<_VpsDashboard> createState() => _VpsDashboardState();
}

class _VpsDashboardState extends ConsumerState<_VpsDashboard> {
  ServerStats? _stats;
  WorkspaceStatus? _workspaceStatus;
  bool _loading = true;
  String? _error;
  DateTime? _lastUpdated;

  @override
  void initState() {
    super.initState();
    _fetchStats();
  }

  Future<void> _fetchStats() async {
    setState(() { _loading = true; _error = null; });
    try {
      final stats = await ref.read(sshServiceProvider).fetchStats(widget.profile);
      final workspace = await ref.read(sshServiceProvider).checkWorkspaceStatus(widget.profile);
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _workspaceStatus = workspace;
        _loading = false;
        _lastUpdated = DateTime.now();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _stats == null) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(color: AppColors.primary),
            SizedBox(height: 16),
            Text('Fetching system stats...', style: TextStyle(color: AppColors.textSecondary)),
          ],
        ),
      );
    }
    if (_error != null && _stats == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.alertTriangle, size: 40, color: AppColors.warning),
              const SizedBox(height: 16),
              Text(_error!, textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _fetchStats,
                icon: const Icon(LucideIcons.refreshCw, size: 16),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final s = _stats!;
    return RefreshIndicator(
      onRefresh: _fetchStats,
      color: AppColors.primary,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
        children: [
          // header
          Row(
            children: [
              const Icon(LucideIcons.activity, size: 16, color: AppColors.success),
              const SizedBox(width: 8),
              const Text('Live', style: TextStyle(color: AppColors.success, fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(width: 4),
              if (_lastUpdated != null)
                Text(
                  '• Updated ${_lastUpdated!.toLocal().toString().substring(11, 19)}',
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                ),
              const Spacer(),
              GestureDetector(
                onTap: _fetchStats,
                child: const Icon(LucideIcons.refreshCw, size: 16, color: AppColors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            s.uptime,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
          if (_workspaceStatus != null && !_workspaceStatus!.isFullyConfigured) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    AppColors.primary.withValues(alpha: 0.15),
                    const Color(0xFF6366F1).withValues(alpha: 0.08),
                  ],
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(LucideIcons.sparkles, size: 20, color: AppColors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Setup Cloud Desktop & Terminal',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Zero-drop terminal + Encrypted VNC desktop',
                          style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary.withValues(alpha: 0.85)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: widget.onOpenSetupWizard,
                    child: const Text('Setup', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),

          // Gauges row 1
          Row(
            children: [
              Expanded(child: _GaugeCard(label: 'CPU', value: s.cpuPercent, icon: LucideIcons.cpu, unit: '%')),
              const SizedBox(width: 12),
              Expanded(child: _GaugeCard(label: 'RAM', value: s.memPercent, icon: LucideIcons.memoryStick, unit: '%',
                  subtitle: '${s.memUsedMb} / ${s.memTotalMb} MB')),
            ],
          ),
          const SizedBox(height: 12),

          // Gauges row 2
          Row(
            children: [
              Expanded(child: _GaugeCard(label: 'Disk /', value: s.diskUsedPercent, icon: LucideIcons.hardDrive, unit: '%',
                  subtitle: '${s.diskUsed} / ${s.diskTotal}')),
              const SizedBox(width: 12),
              Expanded(child: _LoadCard(load1: s.load1, load5: s.load5, load15: s.load15)),
            ],
          ),
          const SizedBox(height: 24),

          // Info section
          _SectionHeader('Server Info'),
          const SizedBox(height: 10),
          _InfoTile(icon: LucideIcons.server, label: 'Host', value: widget.profile.host),
          _InfoTile(icon: LucideIcons.network, label: 'Port', value: widget.profile.port.toString()),
          _InfoTile(icon: LucideIcons.user, label: 'User', value: widget.profile.username),
          _InfoTile(icon: LucideIcons.keyRound, label: 'Auth', value: widget.profile.authType == AuthType.password ? 'Password' : 'Private Key'),
          _InfoTile(icon: LucideIcons.clock, label: 'Uptime', value: s.uptime),
          _InfoTile(icon: LucideIcons.barChart2, label: 'Load avg', value: '${s.load1.toStringAsFixed(2)} / ${s.load5.toStringAsFixed(2)} / ${s.load15.toStringAsFixed(2)}'),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(title,
        style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8));
  }
}

class _GaugeCard extends StatelessWidget {
  const _GaugeCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.unit,
    this.subtitle,
  });
  final String label;
  final double value;
  final IconData icon;
  final String unit;
  final String? subtitle;

  Color get _color => value > 85
      ? AppColors.danger
      : value > 65
          ? AppColors.warning
          : AppColors.success;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: AppColors.textSecondary),
              const SizedBox(width: 6),
              Text(label,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
              const Spacer(),
              Text(
                '${value.toStringAsFixed(0)}$unit',
                style: TextStyle(
                    color: _color, fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (value / 100).clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: AppColors.border,
              valueColor: AlwaysStoppedAnimation(_color),
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(subtitle!,
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 11)),
          ],
        ],
      ),
    );
  }
}

class _LoadCard extends StatelessWidget {
  const _LoadCard({required this.load1, required this.load5, required this.load15});
  final double load1;
  final double load5;
  final double load15;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(LucideIcons.trendingUp, size: 15, color: AppColors.textSecondary),
              SizedBox(width: 6),
              Text('Load avg', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _loadCol('1m', load1),
              _loadCol('5m', load5),
              _loadCol('15m', load15),
            ],
          ),
        ],
      ),
    );
  }

  Widget _loadCol(String label, double val) {
    final Color color = val > 2.0 ? AppColors.danger : val > 1.0 ? AppColors.warning : AppColors.success;
    return Column(
      children: [
        Text(val.toStringAsFixed(2),
            style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 15)),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(color: AppColors.textSecondary, fontSize: 11)),
      ],
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Icon(icon, size: 15, color: AppColors.textSecondary),
          const SizedBox(width: 10),
          Text(label,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                  color: AppColors.textPrimary, fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────── Terminal Tab ───────────────────────────

/// Keeps all tab children alive (terminals don't disconnect when user
/// switches to dashboard tab or back). Real TabBarView disposes off-screen
/// pages; this does not.
class _KeepAliveTabBarView extends StatelessWidget {
  const _KeepAliveTabBarView({required this.controller, required this.children});
  final TabController controller;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return IndexedStack(
          index: controller.index,
          children: children,
        );
      },
    );
  }
}

// ────────────────────── Automated Provisioning Sheet ──────────────────────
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
  String _currentStep = 'Preparing automated setup...';
  final _scrollController = ScrollController();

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

  String _generatePassword() {
    const chars = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    return List.generate(10, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  Future<void> _startSetup() async {
    setState(() {
      _running = true;
      _logs.clear();
      _error = null;
      _success = false;
      _currentStep = 'Generating hardware-backed credentials...';
    });

    try {
      final vncPass = _generatePassword();
      await ref.read(credentialVaultProvider).setVncPassword(widget.profile.id, vncPass);

      final stream = ref.read(sshServiceProvider).runProvisioningScript(
            widget.profile,
            vncPassword: vncPass,
          );

      await for (final line in stream) {
        if (!mounted) return;
        setState(() {
          _logs.add(line);
          if (line.contains('[1/4]')) _currentStep = 'Updating package repository…';
          if (line.contains('[2/4]')) _currentStep = 'Installing tmux & terminal utilities…';
          if (line.contains('[3/4]')) _currentStep = 'Installing XFCE4 & TigerVNC…';
          if (line.contains('[4/4]')) _currentStep = 'Configuring localhost VNC & zero-drop session…';
          if (line.contains('PORT=')) {
            final match = RegExp(r'PORT=(\d+)').firstMatch(line);
            if (match != null) {
              final port = int.tryParse(match.group(1)!);
              if (port != null) {
                ref.read(credentialVaultProvider).setVncPort(widget.profile.id, port);
              }
            }
          }
          if (line.contains('SETUP_FINISHED_SUCCESSFULLY')) {
            _success = true;
            _currentStep = 'Setup Complete! Cloud Desktop is ready.';
          }
        });
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
        }
      }

      if (!_success && mounted) {
        setState(() {
          _success = true;
          _currentStep = 'Completed';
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
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(LucideIcons.sparkles, size: 20, color: AppColors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Automated Server Setup',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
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
                borderRadius: BorderRadius.circular(10),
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
                        color: isHighlight ? AppColors.primary : AppColors.textSecondary,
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
              label: const Text('Open Cloud Desktop Now'),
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
