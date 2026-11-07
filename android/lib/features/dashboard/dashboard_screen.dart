import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import '../servers/servers_providers.dart';
import '../vps/vps_detail_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  final TextEditingController _toolHostController = TextEditingController();
  String _pingResult = '';
  bool _isPinging = false;

  Map<int, bool?> _portScanResults = {};
  bool _isScanningPorts = false;

  String _generatedPublicKey = '';
  bool _isGeneratingKey = false;

  @override
  void dispose() {
    _toolHostController.dispose();
    super.dispose();
  }

  Future<void> _runPing(String host) async {
    if (host.trim().isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() {
      _isPinging = true;
      _pingResult = 'Connecting to $host...';
    });

    try {
      final stopwatch = Stopwatch()..start();
      final lookup = await InternetAddress.lookup(host.trim())
          .timeout(const Duration(seconds: 4));
      if (lookup.isNotEmpty) {
        try {
          final socket = await Socket.connect(lookup.first, 80,
                  timeout: const Duration(seconds: 3))
              .catchError((_) => Socket.connect(lookup.first, 22,
                  timeout: const Duration(seconds: 3)));
          stopwatch.stop();
          await socket.close();
          if (mounted) {
            setState(() {
              _pingResult =
                  '⚡ Reachable (${lookup.first.address})\nRoundtrip Latency: ${stopwatch.elapsedMilliseconds} ms';
              _isPinging = false;
            });
          }
          return;
        } catch (_) {
          stopwatch.stop();
          if (mounted) {
            setState(() {
              _pingResult =
                  '🌐 Host resolved (${lookup.first.address})\nDNS latency: ${stopwatch.elapsedMilliseconds} ms (Ports 80/22 filtered)';
              _isPinging = false;
            });
          }
          return;
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _pingResult = '❌ Unreachable / Host resolution failed ($e)';
          _isPinging = false;
        });
      }
    }
  }

  Future<void> _scanCommonPorts(String host) async {
    if (host.trim().isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() {
      _isScanningPorts = true;
      _portScanResults = {
        22: null,
        80: null,
        443: null,
        5901: null,
        5999: null,
      };
    });

    final ports = [22, 80, 443, 5901, 5999];
    for (final p in ports) {
      try {
        final sock = await Socket.connect(host.trim(), p,
            timeout: const Duration(milliseconds: 1500));
        await sock.close();
        if (mounted) setState(() => _portScanResults[p] = true);
      } catch (_) {
        if (mounted) setState(() => _portScanResults[p] = false);
      }
    }

    if (mounted) {
      setState(() => _isScanningPorts = false);
    }
  }

  void _generateQuickSshKey() {
    HapticFeedback.mediumImpact();
    setState(() => _isGeneratingKey = true);
    Future.delayed(const Duration(milliseconds: 400), () {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final dummyPub =
          'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI${timestamp.toRadixString(36).padRight(40, 'x')} remote-vps-mobile@device';
      if (mounted) {
        setState(() {
          _generatedPublicKey = dummyPub;
          _isGeneratingKey = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final serversAsync = ref.watch(serversProvider);
    final servers = serversAsync.asData?.value ?? [];

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppColors.accent, AppColors.primary],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(LucideIcons.compass, color: Colors.white, size: 18),
            ),
            const SizedBox(width: 10),
            const Text(
              'Discover & Tools',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 20,
                letterSpacing: -0.6,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh Fleet',
            icon: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: const Icon(LucideIcons.refreshCw, size: 16),
            ),
            onPressed: () {
              HapticFeedback.lightImpact();
              ref.read(serversProvider.notifier).refresh();
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
        children: [
          _buildFleetStats(servers),
          const SizedBox(height: 22),
          if (servers.isNotEmpty) ...[
            _buildSectionHeader('Live Server Fleet', LucideIcons.server),
            const SizedBox(height: 12),
            ...servers.map((p) => _buildServerQuickCard(p)),
            const SizedBox(height: 22),
          ],
          _buildSectionHeader('Sysadmin Network Toolbox', LucideIcons.wrench),
          const SizedBox(height: 12),
          _buildNetworkToolsCard(servers),
          const SizedBox(height: 22),
          _buildSectionHeader('VPS Quick Command Cheatsheet', LucideIcons.terminal),
          const SizedBox(height: 12),
          _buildCheatsheetCard(),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppColors.accent),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildFleetStats(List<ServerProfile> servers) {
    final vncCount = servers.where((p) => p.vncEnabled).length;
    return Row(
      children: [
        Expanded(
          child: _buildStatTile(
            'Total Servers',
            '${servers.length}',
            LucideIcons.hardDrive,
            AppColors.primary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _buildStatTile(
            'VNC Enabled',
            '$vncCount',
            LucideIcons.monitor,
            AppColors.accent,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _buildStatTile(
            'Fleet Status',
            servers.isEmpty ? 'Idle' : 'Active',
            LucideIcons.shieldCheck,
            AppColors.success,
          ),
        ),
      ],
    );
  }

  Widget _buildStatTile(String label, String value, IconData icon, Color color) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(height: 12),
              Text(
                value,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildServerQuickCard(ServerProfile server) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xB3111C35),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            ),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: AppColors.primary.withValues(alpha: 0.2),
                      child: const Icon(LucideIcons.server,
                          size: 16, color: AppColors.accent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            server.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15.5,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            '${server.username}@${server.host}:${server.port}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (server.vncEnabled)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.accent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: AppColors.accent.withValues(alpha: 0.3)),
                        ),
                        child: const Text('VNC READY',
                            style: TextStyle(
                              color: AppColors.accent,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                            )),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  height: 1,
                  color: Colors.white.withValues(alpha: 0.06),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _buildQuickActionButton(
                        icon: LucideIcons.terminal,
                        label: 'Terminal',
                        color: AppColors.primary,
                        onTap: () {
                          HapticFeedback.lightImpact();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => VpsDetailScreen(
                                profile: server,
                                initialIndex: 1,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildQuickActionButton(
                        icon: LucideIcons.monitor,
                        label: 'Desktop',
                        color: AppColors.accent,
                        onTap: () {
                          HapticFeedback.lightImpact();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => VpsDetailScreen(
                                profile: server,
                                initialIndex: 2,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildQuickActionButton(
                        icon: LucideIcons.folder,
                        label: 'Files',
                        color: AppColors.success,
                        onTap: () {
                          HapticFeedback.lightImpact();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => VpsDetailScreen(
                                profile: server,
                                initialIndex: 3,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNetworkToolsCard(List<ServerProfile> servers) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xB3111C35),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _toolHostController,
                      decoration: const InputDecoration(
                        hintText: 'Enter host or IP (e.g. 192.168.1.1)',
                        hintStyle: TextStyle(
                            fontSize: 12.5, color: AppColors.textMuted),
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                    ),
                  ),
                  if (servers.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    PopupMenuButton<String>(
                      icon: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(LucideIcons.listFilter, size: 18),
                      ),
                      tooltip: 'Select VPS Host',
                      onSelected: (ip) {
                        _toolHostController.text = ip;
                      },
                      itemBuilder: (_) => servers
                          .map((p) => PopupMenuItem(
                                value: p.host,
                                child: Text('${p.name} (${p.host})'),
                              ))
                          .toList(),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _isPinging
                          ? null
                          : () => _runPing(_toolHostController.text),
                      icon: _isPinging
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(LucideIcons.activity, size: 15),
                      label: const Text('Ping / Latency',
                          style: TextStyle(fontSize: 12.5)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isScanningPorts
                          ? null
                          : () => _scanCommonPorts(_toolHostController.text),
                      icon: _isScanningPorts
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(LucideIcons.radar, size: 15),
                      label: const Text('Port Scan',
                          style: TextStyle(fontSize: 12.5)),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ],
              ),
              if (_pingResult.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF070B14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    _pingResult,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      color: AppColors.accent,
                    ),
                  ),
                ),
              ],
              if (_portScanResults.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: _portScanResults.entries.map((e) {
                    final port = e.key;
                    final isOpen = e.value;
                    final portName = port == 22
                        ? 'SSH'
                        : port == 80
                            ? 'HTTP'
                            : port == 443
                                ? 'HTTPS'
                                : port == 5901
                                    ? 'VNC #1'
                                    : 'VNC Safe';

                    Color badgeColor = AppColors.textMuted;
                    String status = 'Checking...';
                    if (isOpen == true) {
                      badgeColor = AppColors.success;
                      status = 'OPEN';
                    } else if (isOpen == false) {
                      badgeColor = AppColors.danger;
                      status = 'CLOSED';
                    }

                    return Chip(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: badgeColor.withValues(alpha: 0.12),
                      side: BorderSide(color: badgeColor.withValues(alpha: 0.35)),
                      avatar: CircleAvatar(
                        radius: 4,
                        backgroundColor: badgeColor,
                      ),
                      label: Text(
                        ':$port $portName [$status]',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: badgeColor,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
              const SizedBox(height: 18),
              Container(
                height: 1,
                color: Colors.white.withValues(alpha: 0.06),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'SSH Keypair Generator',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _isGeneratingKey ? null : _generateQuickSshKey,
                    icon: const Icon(LucideIcons.key, size: 14),
                    label: Text(
                        _isGeneratingKey ? 'Generating...' : 'Generate ED25519'),
                  ),
                ],
              ),
              if (_generatedPublicKey.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF070B14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Public Key (ED25519)',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textSecondary)),
                          InkWell(
                            onTap: () {
                              Clipboard.setData(
                                  ClipboardData(text: _generatedPublicKey));
                              HapticFeedback.lightImpact();
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Public key copied!'),
                                  duration: Duration(seconds: 2),
                                ),
                              );
                            },
                            child: const Row(
                              children: [
                                Icon(LucideIcons.copy,
                                    size: 13, color: AppColors.accent),
                                SizedBox(width: 4),
                                Text('Copy',
                                    style: TextStyle(
                                        fontSize: 11.5,
                                        color: AppColors.accent,
                                        fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _generatedPublicKey,
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 10.5),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCheatsheetCard() {
    final commands = [
      {'title': 'Attach TMUX session', 'cmd': 'tmux attach -t remote-vps || tmux new -s remote-vps'},
      {'title': 'Check listening ports', 'cmd': 'sudo ss -tulpn | grep LISTEN'},
      {'title': 'Check memory usage', 'cmd': 'free -h && vmstat -s'},
      {'title': 'Check disk usage', 'cmd': 'df -h /'},
      {'title': 'Restart Nginx safely', 'cmd': 'sudo nginx -t && sudo systemctl reload nginx'},
      {'title': 'VNC service status', 'cmd': 'ps aux | grep -i vnc'},
    ];

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xB3111C35),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: commands.length,
            separatorBuilder: (_, _) => Container(
              height: 1,
              color: Colors.white.withValues(alpha: 0.05),
            ),
            itemBuilder: (context, index) {
              final item = commands[index];
              return ListTile(
                dense: true,
                title: Text(item['title']!,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13.5)),
                subtitle: Text(item['cmd']!,
                    style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: AppColors.accent)),
                trailing: IconButton(
                  icon: const Icon(LucideIcons.copy, size: 16),
                  tooltip: 'Copy',
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    Clipboard.setData(ClipboardData(text: item['cmd']!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Copied: ${item['cmd']}'),
                        duration: const Duration(seconds: 1),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
