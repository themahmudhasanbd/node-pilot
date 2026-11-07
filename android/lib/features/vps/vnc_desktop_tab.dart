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
/// Supports both:
/// 1. Connecting to user's existing VNC (e.g. Port 5999, 5901, etc.)
/// 2. Setting up an isolated, dedicated RemoteVPS VNC display (:10+) with ZERO conflict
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
  int _activePort = 5901;
  List<int> _detectedPorts = [];
  bool _initializing = true;
  String? _error;
  bool _needsPassword = false;
  bool _fitToScreen = true;
  bool _showToolbar = true;

  final _passwordController = TextEditingController();
  final _portController = TextEditingController();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _startTunnel();
  }

  Future<void> _startTunnel({int? forcePort, String? forcePassword}) async {
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _error = null;
      _needsPassword = false;
    });

    try {
      final vault = ref.read(credentialVaultProvider);
      final savedPass = forcePassword ?? await vault.getVncPassword(widget.profile.id);
      final savedPort = forcePort ?? await vault.getVncPort(widget.profile.id);

      // Check workspace status and find running VNC servers
      final status = await ref.read(sshServiceProvider).checkWorkspaceStatus(widget.profile);
      _detectedPorts = status.detectedVncPorts;

      if (!status.vncRunning && savedPort == null) {
        if (!mounted) return;
        setState(() {
          _initializing = false;
          _error = 'NOT_CONFIGURED';
        });
        return;
      }

      // Determine target port (saved port -> detected port -> fallback 5901)
      final targetPort = savedPort ?? status.activeVncPort;
      _activePort = targetPort;
      _portController.text = targetPort.toString();

      // If password is not stored, prompt user to enter it
      if (savedPass == null || savedPass.isEmpty) {
        if (!mounted) return;
        setState(() {
          _initializing = false;
          _needsPassword = true;
        });
        return;
      }

      _vncPassword = savedPass;

      // Close previous tunnel if any
      await _tunnel?.close();
      _tunnel = null;

      // Open secure loopback SSH tunnel (phone 127.0.0.1:auto -> VPS 127.0.0.1:targetPort)
      final tunnel = await ref.read(connectionManagerProvider).openVncTunnel(
            widget.profile,
            remotePort: targetPort,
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

  Future<void> _saveAndConnect() async {
    final pass = _passwordController.text.trim();
    final port = int.tryParse(_portController.text.trim()) ?? _activePort;

    if (pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter your VNC password'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    final vault = ref.read(credentialVaultProvider);
    await vault.setVncPassword(widget.profile.id, pass);
    await vault.setVncPort(widget.profile.id, port);

    _startTunnel(forcePort: port, forcePassword: pass);
  }

  @override
  void dispose() {
    _tunnel?.close();
    _passwordController.dispose();
    _portController.dispose();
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
              'Forwarding to VPS 127.0.0.1:$_activePort (Zero Public Exposure)',
              style: TextStyle(
                color: AppColors.textSecondary.withValues(alpha: 0.8),
                fontSize: 12,
              ),
            ),
          ],
        ),
      );
    }

    // ── Prompt for VNC Password / Port (for existing or configured VNC) ──
    if (_needsPassword) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 420),
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(LucideIcons.monitorCheck, color: Color(0xFF10B981), size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'VNC Server Detected',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            _detectedPorts.isNotEmpty
                                ? 'Active port: ${_detectedPorts.join(', ')}'
                                : 'Enter port & password',
                            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const Text(
                  'Enter your VNC password to connect. It will be encrypted in your device Keystore.',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _portController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'VNC Port',
                    prefixIcon: Icon(LucideIcons.hash, size: 16),
                    helperText: 'Default 5901 or 5999',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'VNC Password',
                    prefixIcon: Icon(LucideIcons.lock, size: 16),
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _saveAndConnect,
                  icon: const Icon(LucideIcons.arrowRight, size: 16),
                  label: const Text('Connect to Cloud Desktop'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                  ),
                ),
                const SizedBox(height: 10),
                Center(
                  child: TextButton.icon(
                    onPressed: widget.onOpenSetupWizard,
                    icon: const Icon(LucideIcons.sparkles, size: 14),
                    label: const Text('Or Setup New Isolated VNC (:10+)', style: TextStyle(fontSize: 12)),
                  ),
                ),
              ],
            ),
          ),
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
                'Persistent Terminal and Secure VNC Desktop are not initialized on this server yet.\n(Setup uses isolated display :10+ to preserve any existing setups).',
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
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => setState(() => _needsPassword = true),
                child: const Text('I already have a VNC running (Connect manually)'),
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
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => _startTunnel(),
                    icon: const Icon(LucideIcons.refreshCw, size: 16),
                    label: const Text('Retry'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton(
                    onPressed: () => setState(() => _needsPassword = true),
                    child: const Text('Change Password / Port'),
                  ),
                ],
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
                          content: Text('VNC error: $err (wrong password?)'),
                          backgroundColor: AppColors.danger,
                          action: SnackBarAction(
                            label: 'Change Pass',
                            textColor: Colors.white,
                            onPressed: () => setState(() => _needsPassword = true),
                          ),
                        ),
                      );
                    }
                  },
                  connectingWidget: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const CircularProgressIndicator(color: AppColors.primary),
                        const SizedBox(height: 14),
                        Text(
                          'Negotiating RFB Framebuffer on Port $_activePort…',
                          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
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
                color: const Color(0xFF0F172A).withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(12),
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
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    margin: const EdgeInsets.only(right: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      ':$_activePort',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF10B981),
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  _ToolbarBtn(
                    icon: _fitToScreen ? LucideIcons.expand : LucideIcons.shrink,
                    tooltip: _fitToScreen ? 'Zoomable Canvas' : 'Fit Screen',
                    onTap: () => setState(() => _fitToScreen = !_fitToScreen),
                  ),
                  _ToolbarBtn(
                    icon: LucideIcons.keyRound,
                    tooltip: 'Change Password / Port',
                    onTap: () => setState(() => _needsPassword = true),
                  ),
                  _ToolbarBtn(
                    icon: LucideIcons.refreshCw,
                    tooltip: 'Reconnect RFB',
                    onTap: () => _startTunnel(),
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
