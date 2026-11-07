import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rfb/flutter_rfb.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import '../../data/providers.dart';
import '../../data/services/ssh_service.dart';

/// RVNC / bVNC-style Cloud Desktop Viewer.
/// Connects to TigerVNC through a 100% private, local SSH tunnel (zero public ports open).
class VncDesktopTab extends ConsumerStatefulWidget {
  const VncDesktopTab({
    super.key,
    required this.profile,
    required this.onOpenSetupWizard,
  });

  final ServerProfile profile;
  final VoidCallback onOpenSetupWizard;

  @override
  ConsumerState<VncDesktopTab> createState() => _VncDesktopTabState();
}

class _VncDesktopTabState extends ConsumerState<VncDesktopTab>
    with AutomaticKeepAliveClientMixin {
  VncTunnelSession? _tunnel;
  String? _vncPassword;
  bool _initializing = true;
  String? _error;
  bool _fitToScreen = true;
  bool _showToolbar = true;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _startTunnel();
  }

  Future<void> _startTunnel() async {
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _error = null;
    });

    try {
      final vault = ref.read(credentialVaultProvider);
      final pass = await vault.getVncPassword(widget.profile.id);

      // Check if VNC is actually running on server
      final status = await ref.read(sshServiceProvider).checkWorkspaceStatus(widget.profile);
      if (!status.vncRunning) {
        if (!mounted) return;
        setState(() {
          _initializing = false;
          _error = 'NOT_CONFIGURED';
        });
        return;
      }

      _vncPassword = pass ?? '';

      // Open SSH local port forwarding tunnel (phone 127.0.0.1:rnd -> VPS 127.0.0.1:5901)
      final tunnel = await ref.read(connectionManagerProvider).openVncTunnel(
            widget.profile,
            remotePort: status.vncPort,
          );

      if (!mounted) {
        tunnel.close();
        return;
      }

      setState(() {
        _tunnel = tunnel;
        _initializing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _initializing = false;
      });
    }
  }

  @override
  void dispose() {
    _tunnel?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (_initializing) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(color: AppColors.primary),
            const SizedBox(height: 18),
            const Text(
              'Establishing Encrypted SSH Tunnel…',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Direct pipe to 127.0.0.1:5901 (Zero public exposure)',
              style: TextStyle(
                color: AppColors.textSecondary.withValues(alpha: 0.8),
                fontSize: 12,
              ),
            ),
          ],
        ),
      );
    }

    if (_error == 'NOT_CONFIGURED') {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
                ),
                child: const Icon(LucideIcons.monitor, size: 42, color: AppColors.primary),
              ),
              const SizedBox(height: 20),
              const Text(
                'Cloud Desktop Not Setup',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Persistent Terminal and Secure VNC Desktop are not installed on this server yet. Setup takes about 60 seconds.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: widget.onOpenSetupWizard,
                icon: const Icon(LucideIcons.sparkles, size: 18),
                label: const Text('Setup Desktop & Terminal (1-Click)'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(260, 48),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.alertTriangle, size: 40, color: AppColors.warning),
              const SizedBox(height: 16),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _startTunnel,
                icon: const Icon(LucideIcons.refreshCw, size: 16),
                label: const Text('Retry Desktop Tunnel'),
              ),
            ],
          ),
        ),
      );
    }

    // ── Connected VNC View ──
    final localPort = _tunnel?.localPort ?? 5900;

    return Stack(
      children: [
        // The VNC Framebuffer Surface
        Positioned.fill(
          child: Container(
            color: const Color(0xFF030712),
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 3.5,
              constrained: _fitToScreen,
              child: Center(
                child: RemoteFrameBufferWidget(
                  hostName: '127.0.0.1',
                  port: localPort,
                  password: _vncPassword,
                  onError: (err) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('VNC error: $err'),
                          backgroundColor: AppColors.danger,
                        ),
                      );
                    }
                  },
                  connectingWidget: const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CircularProgressIndicator(color: AppColors.primary),
                        SizedBox(height: 14),
                        Text(
                          'Negotiating RFB Framebuffer handshake…',
                          style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),

        // RVNC / bVNC-style Floating Control Toolbar
        if (_showToolbar)
          Positioned(
            top: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A).withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ToolbarBtn(
                    icon: _fitToScreen ? LucideIcons.expand : LucideIcons.shrink,
                    tooltip: _fitToScreen ? 'Zoomable Canvas' : 'Fit Screen',
                    onTap: () => setState(() => _fitToScreen = !_fitToScreen),
                  ),
                  _ToolbarBtn(
                    icon: LucideIcons.refreshCw,
                    tooltip: 'Reconnect RFB',
                    onTap: _startTunnel,
                  ),
                  _ToolbarBtn(
                    icon: LucideIcons.keyboard,
                    tooltip: 'Soft Keyboard',
                    onTap: () {
                      SystemChannels.textInput.invokeMethod('TextInput.show');
                    },
                  ),
                  _ToolbarBtn(
                    icon: LucideIcons.eyeOff,
                    tooltip: 'Hide Toolbar',
                    onTap: () => setState(() => _showToolbar = false),
                  ),
                ],
              ),
            ),
          ),

        // Toggle back toolbar button if hidden
        if (!_showToolbar)
          Positioned(
            top: 12,
            right: 12,
            child: GestureDetector(
              onTap: () => setState(() => _showToolbar = true),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.8),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.border),
                ),
                child: const Icon(LucideIcons.menu, size: 16, color: AppColors.textPrimary),
              ),
            ),
          ),
      ],
    );
  }
}

class _ToolbarBtn extends StatelessWidget {
  const _ToolbarBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      icon: Icon(icon, size: 16, color: AppColors.textPrimary),
      tooltip: tooltip,
      onPressed: onTap,
    );
  }
}
