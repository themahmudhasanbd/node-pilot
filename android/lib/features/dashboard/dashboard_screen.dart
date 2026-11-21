import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import '../../data/services/ssh_keygen_service.dart';
import '../../data/transport/net_probe.dart';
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
  String _generatedPrivateKey = '';
  bool _showPrivateKey = false;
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
      // IO resolves DNS first; web probes through the bridge directly (the
      // bridge host does the DNS).
      final resolved = await lookupHost(host.trim());
      if (resolved != null || kIsWeb) {
        try {
          final latency80 = await probeTcp(
              host.trim(), 80, const Duration(seconds: 3));
          final latency22 = latency80 ??
              await probeTcp(host.trim(), 22, const Duration(seconds: 3));
          final latency = latency80 ?? latency22;
          stopwatch.stop();
          if (latency != null) {
            if (mounted) {
              setState(() {
                _pingResult =
                    '⚡ Reachable${resolved != null ? ' ($resolved)' : ''}\nRoundtrip Latency: ${stopwatch.elapsedMilliseconds} ms';
                _isPinging = false;
              });
            }
            return;
          }
          if (mounted) {
            setState(() {
              _pingResult =
                  '🌐 Host resolved${resolved != null ? ' ($resolved)' : ''}\nDNS latency: ${stopwatch.elapsedMilliseconds} ms (Ports 80/22 filtered)';
              _isPinging = false;
            });
          }
          return;
        } catch (_) {
          stopwatch.stop();
          if (mounted) {
            setState(() {
              _pingResult =
                  '🌐 Host resolved${resolved != null ? ' ($resolved)' : ''}\nDNS latency: ${stopwatch.elapsedMilliseconds} ms (Ports 80/22 filtered)';
              _isPinging = false;
            });
          }
          return;
        }
      }
      if (mounted) {
        setState(() {
          _pingResult = '❌ Host resolution failed';
          _isPinging = false;
        });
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
      final latency = await probeTcp(host.trim(), p,
          const Duration(milliseconds: 2500));
      if (mounted) setState(() => _portScanResults[p] = latency != null);
    }

    if (mounted) {
      setState(() => _isScanningPorts = false);
    }
  }

  void _generateQuickSshKey() {
    HapticFeedback.mediumImpact();
    setState(() => _isGeneratingKey = true);
    try {
      // REAL Ed25519 keypair (OpenSSH wire format) — the old code fabricated
      // a fake public key from a timestamp that never worked when added to
      // authorized_keys.
      final kp = SshKeygenService.generateEd25519();
      if (mounted) {
        setState(() {
          _generatedPublicKey = kp.publicKey;
          _generatedPrivateKey = kp.privateKeyPem;
          _showPrivateKey = false;
          _isGeneratingKey = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isGeneratingKey = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Key generation failed: $e'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final serversAsync = ref.watch(serversProvider);
    final servers = serversAsync.asData?.value ?? [];

    return Scaffold(
      backgroundColor: AppColors.bgOf(context),
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
              ),
              child: const Icon(LucideIcons.wrench, color: AppColors.primary, size: 18),
            ),
            const SizedBox(width: 10),
            Text(
              'Sysadmin Tools',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 19,
                letterSpacing: -0.4,
                color: AppColors.textPrimaryOf(context),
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
                color: AppColors.surfaceOf(context),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.borderOf(context)),
              ),
              child: Icon(LucideIcons.refreshCw, size: 16, color: AppColors.textPrimaryOf(context)),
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
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          _buildFleetStats(servers),
          const SizedBox(height: 20),
          if (servers.isNotEmpty) ...[
            _buildSectionHeader('Live Server Fleet', LucideIcons.server),
            const SizedBox(height: 10),
            ...servers.map((p) => _buildServerQuickCard(p)),
            const SizedBox(height: 20),
          ],
          _buildSectionHeader('Network Diagnostics & Tools', LucideIcons.wrench),
          const SizedBox(height: 10),
          _buildNetworkToolsCard(servers),
          const SizedBox(height: 20),
          _buildSectionHeader('VPS Command Cheatsheet', LucideIcons.terminal),
          const SizedBox(height: 10),
          _buildCheatsheetCard(),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 15, color: AppColors.primary),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: AppColors.textPrimaryOf(context),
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
            LucideIcons.server,
            AppColors.primary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildStatTile(
            'VNC Enabled',
            '$vncCount',
            LucideIcons.monitor,
            AppColors.accent,
          ),
        ),
        const SizedBox(width: 10),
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
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppColors.shadowOf(context, elevation: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 10),
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimaryOf(context),
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              color: AppColors.textSecondaryOf(context),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildServerQuickCard(ServerProfile server) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppColors.shadowOf(context, elevation: 1.0),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor: AppColors.primary.withValues(alpha: 0.12),
                child: const Icon(LucideIcons.server, size: 15, color: AppColors.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      server.name,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: AppColors.textPrimaryOf(context),
                      ),
                    ),
                    Text(
                      '${server.username}@${server.host}:${server.port}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondaryOf(context),
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              if (server.vncEnabled)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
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
          const SizedBox(height: 12),
          Divider(height: 1, color: AppColors.borderOf(context)),
          const SizedBox(height: 10),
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
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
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
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppColors.shadowOf(context, elevation: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _toolHostController,
                  decoration: InputDecoration(
                    hintText: 'Enter host or IP (e.g. 192.168.1.1)',
                    hintStyle: TextStyle(
                        fontSize: 12.5, color: AppColors.textMutedOf(context)),
                    isDense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                ),
              ),
              if (servers.isNotEmpty) ...[
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  icon: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceOf(context),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.borderOf(context)),
                    ),
                    child: Icon(LucideIcons.listFilter, size: 18, color: AppColors.textPrimaryOf(context)),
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
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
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
                      style: TextStyle(fontSize: 12)),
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
                      style: TextStyle(fontSize: 12)),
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
                color: AppColors.surfaceOf(context),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.borderOf(context)),
              ),
              child: Text(
                _pingResult,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11.5,
                  color: AppColors.primary,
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

                Color badgeColor = AppColors.textMutedOf(context);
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
                  backgroundColor: badgeColor.withValues(alpha: 0.1),
                  side: BorderSide(color: badgeColor.withValues(alpha: 0.3)),
                  avatar: CircleAvatar(
                    radius: 3.5,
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
          const SizedBox(height: 14),
          Divider(height: 1, color: AppColors.borderOf(context)),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'SSH Keypair Generator',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: AppColors.textPrimaryOf(context),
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
                color: AppColors.surfaceOf(context),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.borderOf(context)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Public Key (ED25519)',
                          style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textSecondaryOf(context))),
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
                                size: 13, color: AppColors.primary),
                            SizedBox(width: 4),
                            Text('Copy',
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.primary,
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
                  const SizedBox(height: 10),
                  Divider(height: 1, color: AppColors.borderOf(context)),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Private Key (import into Node Pailot)',
                          style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textSecondaryOf(context))),
                      InkWell(
                        onTap: () {
                          Clipboard.setData(
                              ClipboardData(text: _generatedPrivateKey));
                          HapticFeedback.lightImpact();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Private key copied!'),
                              duration: Duration(seconds: 2),
                            ),
                          );
                        },
                        child: const Row(
                          children: [
                            Icon(LucideIcons.copy,
                                size: 13, color: AppColors.primary),
                            SizedBox(width: 4),
                            Text('Copy',
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.primary,
                                    fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _showPrivateKey
                        ? _generatedPrivateKey
                        : '••••••••••••••••••••••••••••••••',
                    style: const TextStyle(
                        fontFamily: 'monospace', fontSize: 10.5),
                    maxLines: _showPrivateKey ? 8 : 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () =>
                        setState(() => _showPrivateKey = !_showPrivateKey),
                    child: Text(
                      _showPrivateKey ? 'Hide private key' : 'Show private key',
                      style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.primary,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Add the public key to ~/.ssh/authorized_keys, then add a '
                    'server in Node Pailot with Private Key auth.',
                    style: TextStyle(
                        fontSize: 10.5,
                        color: AppColors.textMutedOf(context)),
                  ),
                ],
              ),
            ),
          ],
        ],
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

    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppColors.shadowOf(context, elevation: 1.0),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: commands.length,
        separatorBuilder: (_, _) => Divider(
          height: 1,
          color: AppColors.borderOf(context),
        ),
        itemBuilder: (context, index) {
          final item = commands[index];
          return ListTile(
            dense: true,
            title: Text(item['title']!,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: AppColors.textPrimaryOf(context))),
            subtitle: Text(item['cmd']!,
                style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: AppColors.primary)),
            trailing: IconButton(
              icon: Icon(LucideIcons.copy, size: 16, color: AppColors.textSecondaryOf(context)),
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
    );
  }
}
