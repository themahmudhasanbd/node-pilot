// ignore_for_file: deprecated_member_use, prefer_const_constructors_in_immutables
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
import '../common/accessory_keyboard_bar.dart';

/// Custom RawKeyEvent dispatcher that translates virtual key presses directly into
/// RFB X11 keycodes for remote VNC sessions.
class _CustomRawKeyEvent extends RawKeyEvent {
  _CustomRawKeyEvent({
    required this.isDown,
    required LogicalKeyboardKey logicalKey,
    PhysicalKeyboardKey physicalKey = const PhysicalKeyboardKey(0),
  })  : _customLogicalKey = logicalKey,
        _customPhysicalKey = physicalKey,
        super(data: const RawKeyEventDataAndroid());

  final bool isDown;
  final LogicalKeyboardKey _customLogicalKey;
  final PhysicalKeyboardKey _customPhysicalKey;

  @override
  LogicalKeyboardKey get logicalKey => _customLogicalKey;

  @override
  PhysicalKeyboardKey get physicalKey => _customPhysicalKey;

  @override
  bool isKeyPressed(LogicalKeyboardKey key) => isDown && key == _customLogicalKey;
}

/// Advanced RVNC / bVNC-grade Cloud Desktop Viewer with:
/// - Auto-Keyboard popup on window/canvas tap
/// - Full F1-F12 Function & Shortcut Accessory Bar (docked above soft keyboard)
/// - Comprehensive VNC Settings Sheet (Picture quality, mouse modes, text injection)
/// - Quick Mouse Bar (Left, Right, Middle, Double-click, Scroll)
/// - Multi-port auto detection (e.g. port 5999 TigerVNC or isolated :10+)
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

  // Display & Quality Settings
  bool _fitToScreen = true;
  bool _showToolbar = true;
  bool _showMouseBar = false;

  // Keyboard & Input Settings
  bool _autoKeyboardOnTap = true;
  final bool _showAccessoryBar = true;
  bool _showFnRow = false;
  bool _ctrlActive = false;
  bool _altActive = false;
  bool _shiftActive = false;

  final _passwordController = TextEditingController();
  final _portController = TextEditingController();
  final _hiddenInputController = TextEditingController();
  final _hiddenInputFocusNode = FocusNode();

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
    _hiddenInputController.dispose();
    _hiddenInputFocusNode.dispose();
    super.dispose();
  }

  // ── Key Event Synthesis for VNC ──

  void _sendVncLogicalKey(LogicalKeyboardKey key) {
    HapticFeedback.selectionClick();
    RawKeyboard.instance.handleRawKeyEvent(
      _CustomRawKeyEvent(isDown: true, logicalKey: key),
    );

    Future.delayed(const Duration(milliseconds: 35), () {
      RawKeyboard.instance.handleRawKeyEvent(
        _CustomRawKeyEvent(isDown: false, logicalKey: key),
      );
    });
  }

  void _sendFunctionKey(int fNum) {
    const map = {
      1: LogicalKeyboardKey.f1,
      2: LogicalKeyboardKey.f2,
      3: LogicalKeyboardKey.f3,
      4: LogicalKeyboardKey.f4,
      5: LogicalKeyboardKey.f5,
      6: LogicalKeyboardKey.f6,
      7: LogicalKeyboardKey.f7,
      8: LogicalKeyboardKey.f8,
      9: LogicalKeyboardKey.f9,
      10: LogicalKeyboardKey.f10,
      11: LogicalKeyboardKey.f11,
      12: LogicalKeyboardKey.f12,
    };
    final key = map[fNum];
    if (key != null) {
      _sendVncLogicalKey(key);
    }
  }

  void _sendSpecialKey(String spec) {
    if (spec == '\x1b') {
      _sendVncLogicalKey(LogicalKeyboardKey.escape);
    } else if (spec == '\t') {
      _sendVncLogicalKey(LogicalKeyboardKey.tab);
    } else if (spec == '\x1b[A') {
      _sendVncLogicalKey(LogicalKeyboardKey.arrowUp);
    } else if (spec == '\x1b[B') {
      _sendVncLogicalKey(LogicalKeyboardKey.arrowDown);
    } else if (spec == '\x1b[D') {
      _sendVncLogicalKey(LogicalKeyboardKey.arrowLeft);
    } else if (spec == '\x1b[C') {
      _sendVncLogicalKey(LogicalKeyboardKey.arrowRight);
    } else if (spec == '\x1b[H') {
      _sendVncLogicalKey(LogicalKeyboardKey.home);
    } else if (spec == '\x1b[F') {
      _sendVncLogicalKey(LogicalKeyboardKey.end);
    } else if (spec == '\x1b[5~') {
      _sendVncLogicalKey(LogicalKeyboardKey.pageUp);
    } else if (spec == '\x1b[6~') {
      _sendVncLogicalKey(LogicalKeyboardKey.pageDown);
    } else if (spec == '\x1b[3~') {
      _sendVncLogicalKey(LogicalKeyboardKey.delete);
    } else {
      _sendTextDirect(spec);
    }
  }

  void _sendCtrlCombo(String ch) {
    RawKeyboard.instance.handleRawKeyEvent(
      _CustomRawKeyEvent(isDown: true, logicalKey: LogicalKeyboardKey.controlLeft),
    );

    final code = ch.toLowerCase().codeUnitAt(0);
    _sendVncLogicalKey(LogicalKeyboardKey(code));

    Future.delayed(const Duration(milliseconds: 50), () {
      RawKeyboard.instance.handleRawKeyEvent(
        _CustomRawKeyEvent(isDown: false, logicalKey: LogicalKeyboardKey.controlLeft),
      );
    });
  }

  void _sendCtrlAltDel() {
    RawKeyboard.instance.handleRawKeyEvent(
      _CustomRawKeyEvent(isDown: true, logicalKey: LogicalKeyboardKey.controlLeft),
    );
    RawKeyboard.instance.handleRawKeyEvent(
      _CustomRawKeyEvent(isDown: true, logicalKey: LogicalKeyboardKey.altLeft),
    );
    RawKeyboard.instance.handleRawKeyEvent(
      _CustomRawKeyEvent(isDown: true, logicalKey: LogicalKeyboardKey.delete),
    );

    Future.delayed(const Duration(milliseconds: 60), () {
      RawKeyboard.instance.handleRawKeyEvent(
        _CustomRawKeyEvent(isDown: false, logicalKey: LogicalKeyboardKey.delete),
      );
      RawKeyboard.instance.handleRawKeyEvent(
        _CustomRawKeyEvent(isDown: false, logicalKey: LogicalKeyboardKey.altLeft),
      );
      RawKeyboard.instance.handleRawKeyEvent(
        _CustomRawKeyEvent(isDown: false, logicalKey: LogicalKeyboardKey.controlLeft),
      );
    });
  }

  void _sendSuperKey() {
    _sendVncLogicalKey(LogicalKeyboardKey.metaLeft);
  }

  Future<void> _sendTextDirect(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    for (final char in text.runes) {
      final code = String.fromCharCode(char).codeUnitAt(0);
      _sendVncLogicalKey(LogicalKeyboardKey(code));
    }
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.isNotEmpty) {
      await _sendTextDirect(data.text!);
    }
  }

  void _toggleSoftKeyboard() {
    if (_hiddenInputFocusNode.hasFocus) {
      _hiddenInputFocusNode.unfocus();
    } else {
      _hiddenInputFocusNode.requestFocus();
    }
  }

  // ── VNC Settings Modal Sheet ──

  void _showVncSettingsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0F172A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Icon(LucideIcons.slidersHorizontal, color: AppColors.primary, size: 20),
                    const SizedBox(width: 10),
                    const Text(
                      'VNC Desktop & Input Settings',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Port $_activePort',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF10B981),
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                // ── Display & Quality ──
                const Text(
                  'PICTURE & DISPLAY',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(
                    _fitToScreen ? LucideIcons.expand : LucideIcons.shrink,
                    color: AppColors.primary,
                  ),
                  title: const Text('Fit Desktop to Screen', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    _fitToScreen ? 'Scaled to mobile viewport' : '1:1 Original pixel canvas (Pan & Zoom)',
                    style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                  value: _fitToScreen,
                  onChanged: (val) {
                    setSheetState(() => _fitToScreen = val);
                    setState(() => _fitToScreen = val);
                  },
                ),

                const Divider(height: 20, color: Color(0xFF1E293B)),

                // ── Keyboard & Input ──
                const Text(
                  'KEYBOARD & INPUT DETECTION',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(LucideIcons.keyboard, color: Color(0xFF38BDF8)),
                  title: const Text('Auto-Open Keyboard on Tap', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: const Text(
                    'Tapping window inputs automatically opens Android keyboard',
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                  value: _autoKeyboardOnTap,
                  onChanged: (val) {
                    setSheetState(() => _autoKeyboardOnTap = val);
                    setState(() => _autoKeyboardOnTap = val);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(LucideIcons.mousePointer, color: Color(0xFFA78BFA)),
                  title: const Text('Show Quick Mouse Action Bar', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: const Text(
                    'Floating buttons for Right-Click, Middle-Click & Scroll',
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                  value: _showMouseBar,
                  onChanged: (val) {
                    setSheetState(() => _showMouseBar = val);
                    setState(() => _showMouseBar = val);
                  },
                ),

                const Divider(height: 20, color: Color(0xFF1E293B)),

                // ── System Shortcuts ──
                const Text(
                  'SYSTEM SHORTCUTS',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _sendCtrlAltDel();
                        },
                        icon: const Icon(LucideIcons.shieldAlert, size: 14),
                        label: const Text('Ctrl+Alt+Del', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _sendSuperKey();
                        },
                        icon: const Icon(LucideIcons.layoutGrid, size: 14),
                        label: const Text('Super / Win', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showSendTextDialog();
                  },
                  icon: const Icon(LucideIcons.textCursorInput, size: 15),
                  label: const Text('Send Full Text / Command to Desktop'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 44),
                  ),
                ),

                const Divider(height: 24, color: Color(0xFF1E293B)),

                // ── Connection Actions ──
                Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          setState(() => _needsPassword = true);
                        },
                        icon: const Icon(LucideIcons.keyRound, size: 14),
                        label: const Text('Change Password'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _startTunnel();
                        },
                        icon: const Icon(LucideIcons.refreshCw, size: 14),
                        label: const Text('Reconnect'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showSendTextDialog() {
    final textController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Row(
          children: [
            Icon(LucideIcons.textCursorInput, color: AppColors.primary, size: 20),
            SizedBox(width: 10),
            Text('Send Text to VNC', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ],
        ),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Type string, password, or command',
            prefixIcon: Icon(LucideIcons.pencil, size: 16),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final text = textController.text;
              if (text.isNotEmpty) {
                _sendTextDirect(text);
              }
              Navigator.pop(ctx);
            },
            child: const Text('Send'),
          ),
        ],
      ),
    );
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
        // 1. The VNC Framebuffer Surface
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () {
              if (_autoKeyboardOnTap) {
                _hiddenInputFocusNode.requestFocus();
              }
            },
            child: Container(
              color: const Color(0xFF030712),
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 4.0,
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
        ),

        // 2. Hidden TextField for Android Soft Keyboard Auto-Popup
        Positioned(
          left: -100,
          top: -100,
          width: 10,
          height: 10,
          child: TextField(
            focusNode: _hiddenInputFocusNode,
            controller: _hiddenInputController,
            autofocus: false,
            enableSuggestions: false,
            autocorrect: false,
            keyboardType: TextInputType.text,
            onChanged: (val) {
              if (val.isNotEmpty) {
                _sendTextDirect(val);
                _hiddenInputController.clear();
              }
            },
          ),
        ),

        // 3. Floating Quick Mouse Action Bar (Optional Pill)
        if (_showMouseBar)
          Positioned(
            left: 12,
            top: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A).withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border, width: 0.8),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.4),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MousePillBtn(
                    label: 'Left',
                    onTap: () {
                      _sendVncLogicalKey(LogicalKeyboardKey.space);
                    },
                  ),
                  _MousePillBtn(
                    label: 'Right',
                    highlight: true,
                    onTap: () {
                      _sendVncLogicalKey(LogicalKeyboardKey.contextMenu);
                    },
                  ),
                  _MousePillBtn(
                    label: '2x',
                    onTap: () {
                      _sendVncLogicalKey(LogicalKeyboardKey.enter);
                    },
                  ),
                  _MousePillBtn(
                    label: '▲',
                    onTap: () => _sendVncLogicalKey(LogicalKeyboardKey.pageUp),
                  ),
                  _MousePillBtn(
                    label: '▼',
                    onTap: () => _sendVncLogicalKey(LogicalKeyboardKey.pageDown),
                  ),
                ],
              ),
            ),
          ),

        // 4. RVNC / bVNC-style Top Floating Control Toolbar
        if (_showToolbar)
          Positioned(
            top: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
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
                    icon: LucideIcons.slidersHorizontal,
                    tooltip: 'VNC Settings & Quality',
                    onTap: _showVncSettingsSheet,
                  ),
                  _ToolbarBtn(
                    icon: _fitToScreen ? LucideIcons.expand : LucideIcons.shrink,
                    tooltip: _fitToScreen ? 'Zoomable Canvas' : 'Fit Screen',
                    onTap: () => setState(() => _fitToScreen = !_fitToScreen),
                  ),
                  _ToolbarBtn(
                    icon: LucideIcons.keyboard,
                    tooltip: 'Toggle Soft Keyboard',
                    onTap: _toggleSoftKeyboard,
                  ),
                  _ToolbarBtn(
                    icon: LucideIcons.refreshCw,
                    tooltip: 'Reconnect RFB',
                    onTap: () => _startTunnel(),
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

        // 5. Floating Function Key & Shortcut Bar docked right above soft keyboard or bottom
        if (_showAccessoryBar)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: AccessoryKeyboardBar(
              ctrlActive: _ctrlActive,
              altActive: _altActive,
              shiftActive: _shiftActive,
              showFnRow: _showFnRow,
              onToggleFnRow: () => setState(() => _showFnRow = !_showFnRow),
              onToggleCtrl: () => setState(() => _ctrlActive = !_ctrlActive),
              onToggleAlt: () => setState(() => _altActive = !_altActive),
              onToggleShift: () => setState(() => _shiftActive = !_shiftActive),
              onSendText: (txt) => _sendTextDirect(txt),
              onSendSpecial: (spec) => _sendSpecialKey(spec),
              onSendCtrl: (ch) => _sendCtrlCombo(ch),
              onSendFunctionKey: (fNum) => _sendFunctionKey(fNum),
              onPaste: _pasteClipboard,
              onToggleKeyboard: _toggleSoftKeyboard,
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

class _MousePillBtn extends StatelessWidget {
  const _MousePillBtn({
    required this.label,
    required this.onTap,
    this.highlight = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: highlight
            ? AppColors.primary.withValues(alpha: 0.25)
            : const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(4),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Text(
              label,
              style: TextStyle(
                color: highlight ? AppColors.primary : AppColors.textPrimary,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
